import AppKit
import Foundation

struct RuntimePermissionSnapshot: Equatable, Sendable {
    let inputMonitoringGranted: Bool
    let accessibilityTrusted: Bool

    var hidInputAvailable: Bool {
        inputMonitoringGranted && accessibilityTrusted
    }
}

struct RuntimePermissionPollBackoffPolicy: Equatable, Sendable {
    let intervalsMilliseconds: [UInt64]
    let stablePollsPerStep: Int

    static let fixed = RuntimePermissionPollBackoffPolicy(
        intervalsMilliseconds: [HIDRemoteTiming.permissionPollMilliseconds],
        stablePollsPerStep: Int.max
    )

    /// Production adaptive ladder:
    /// - 1s while missing, changing, newly subscribed, or right after app activation
    /// - 5s after 3 consecutive unchanged all-granted polls
    /// - 10s after 6 consecutive unchanged all-granted polls
    static let adaptive = RuntimePermissionPollBackoffPolicy(
        intervalsMilliseconds: [
            HIDRemoteTiming.permissionPollMilliseconds,
            5_000,
            10_000,
        ],
        stablePollsPerStep: 3
    )

    init(intervalsMilliseconds: [UInt64], stablePollsPerStep: Int = 3) {
        let sanitized = intervalsMilliseconds.filter { $0 > 0 }
        self.intervalsMilliseconds = sanitized.isEmpty
            ? [HIDRemoteTiming.permissionPollMilliseconds]
            : sanitized
        self.stablePollsPerStep = max(1, stablePollsPerStep)
    }

    var baseIntervalMilliseconds: UInt64 {
        intervalsMilliseconds[0]
    }

    var isAdaptive: Bool {
        intervalsMilliseconds.count > 1
    }

    func intervalMilliseconds(forStableGrantedPolls stableGrantedPolls: Int) -> UInt64 {
        guard isAdaptive else { return baseIntervalMilliseconds }
        let step = min(max(0, stableGrantedPolls) / stablePollsPerStep, intervalsMilliseconds.count - 1)
        return intervalsMilliseconds[step]
    }
}

/// Synchronous system queries run off the main thread; delivery returns to main.
final class RuntimePermissionReader {
    static let shared = RuntimePermissionReader()
    private let queue = DispatchQueue(label: "RemoteMic.runtimePermissions", qos: .utility)
    private let inputMonitoring: () -> Bool
    private let accessibility: () -> Bool

    init(
        inputMonitoring: @escaping () -> Bool = { HIDRemoteMonitor.isInputMonitoringGranted },
        accessibility: @escaping () -> Bool = { KeyboardInjector.isAccessibilityTrusted }
    ) {
        self.inputMonitoring = inputMonitoring
        self.accessibility = accessibility
    }

    func query(needsAccessibility: Bool, completion: @escaping (RuntimePermissionSnapshot) -> Void) {
        queue.async {
            let snapshot = RuntimePermissionSnapshot(
                inputMonitoringGranted: self.inputMonitoring(),
                accessibilityTrusted: needsAccessibility ? self.accessibility() : false
            )
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
}

/// One timer and one in-flight query serve all runtime permission consumers.
final class RuntimePermissionPoll: @unchecked Sendable {
    final class Subscription {
        private let lock = NSLock()
        private var owner: RuntimePermissionPoll?
        private var token: UUID?

        fileprivate init(owner: RuntimePermissionPoll, token: UUID) {
            self.owner = owner
            self.token = token
        }

        func cancel() {
            lock.lock()
            let cancellation = owner.flatMap { owner in token.map { (owner, $0) } }
            owner = nil
            token = nil
            lock.unlock()
            if let (owner, token) = cancellation { owner.unsubscribe(token) }
        }

        deinit { cancel() }
    }

    static let shared = RuntimePermissionPoll(backoffPolicy: .adaptive, observeAppActivation: true)
    private enum TaskState {
        case idle
        case starting
        case running(HIDRemoteScheduledTask)
    }
    private struct Subscriber {
        let needsAccessibility: Bool
        let handler: (Bool) -> Void
        var lastValue: Bool?
    }

    let backoffPolicy: RuntimePermissionPollBackoffPolicy
    private let scheduler: HIDRemoteScheduling
    private let permissionQuery: (Bool, @escaping (RuntimePermissionSnapshot) -> Void) -> Void
    private let logger: (String) -> Void
    private let notificationCenter: NotificationCenter
    private var appActivationObserver: NSObjectProtocol?
    private let lock = NSLock()
    private var subscribers: [UUID: Subscriber] = [:]
    private var taskState: TaskState = .idle
    private var generation: UInt64 = 0
    private var timerEpoch: UInt64 = 0
    private var backoffEpoch: UInt64 = 0
    private var stableGrantedPollCount = 0
    private var currentIntervalMilliseconds: UInt64
    // Kept across stop/start: a slow old query must not permit overlapping queries.
    private var queryInFlight = false
    private var pendingImmediatePoll = false

    var currentPollIntervalMilliseconds: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return currentIntervalMilliseconds
    }

    init(
        scheduler: HIDRemoteScheduling = DispatchHIDRemoteScheduler(),
        permissionQuery: @escaping (Bool, @escaping (RuntimePermissionSnapshot) -> Void) -> Void = {
            RuntimePermissionReader.shared.query(needsAccessibility: $0, completion: $1)
        },
        logger: @escaping (String) -> Void = AppLogger.shared.write,
        backoffPolicy: RuntimePermissionPollBackoffPolicy = .fixed,
        observeAppActivation: Bool = false,
        notificationCenter: NotificationCenter = .default
    ) {
        self.scheduler = scheduler
        self.permissionQuery = permissionQuery
        self.logger = logger
        self.backoffPolicy = backoffPolicy
        self.notificationCenter = notificationCenter
        self.currentIntervalMilliseconds = backoffPolicy.baseIntervalMilliseconds
        if observeAppActivation {
            appActivationObserver = notificationCenter.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.resetBackoff(triggerImmediatePoll: true)
            }
        }
    }

    convenience init(
        scheduler: HIDRemoteScheduling = DispatchHIDRemoteScheduler(),
        permissionEvaluator: @escaping () -> Bool,
        logger: @escaping (String) -> Void = AppLogger.shared.write,
        backoffPolicy: RuntimePermissionPollBackoffPolicy = .fixed,
        observeAppActivation: Bool = false,
        notificationCenter: NotificationCenter = .default
    ) {
        self.init(
            scheduler: scheduler,
            permissionQuery: { _, completion in
                let granted = permissionEvaluator()
                completion(
                    RuntimePermissionSnapshot(
                        inputMonitoringGranted: granted,
                        accessibilityTrusted: granted
                    )
                )
            },
            logger: logger,
            backoffPolicy: backoffPolicy,
            observeAppActivation: observeAppActivation,
            notificationCenter: notificationCenter
        )
    }

    deinit {
        if let observer = appActivationObserver {
            notificationCenter.removeObserver(observer)
        }
        lock.lock()
        let taskToCancel: HIDRemoteScheduledTask?
        if case .running(let task) = taskState {
            taskToCancel = task
        } else {
            taskToCancel = nil
        }
        taskState = .idle
        timerEpoch &+= 1
        lock.unlock()
        taskToCancel?.cancel()
    }

    @discardableResult
    func subscribe(_ handler: @escaping (Bool) -> Void) -> Subscription {
        subscribe(needsAccessibility: true, handler)
    }

    @discardableResult
    func subscribeInputMonitoring(_ handler: @escaping (Bool) -> Void) -> Subscription {
        subscribe(needsAccessibility: false, handler)
    }

    func refreshNow() {
        resetBackoff(triggerImmediatePoll: true)
    }

    func resetBackoff(triggerImmediatePoll: Bool = false) {
        lock.lock()
        guard !subscribers.isEmpty else {
            lock.unlock()
            return
        }
        let currentGeneration = generation
        stableGrantedPollCount = 0
        backoffEpoch &+= 1
        var taskToCancel: HIDRemoteScheduledTask?
        var scheduleSpec: (generation: UInt64, timerEpoch: UInt64, intervalMilliseconds: UInt64)?
        if backoffPolicy.isAdaptive && currentIntervalMilliseconds != backoffPolicy.baseIntervalMilliseconds {
            if case .running(let task) = taskState {
                taskToCancel = task
            }
            currentIntervalMilliseconds = backoffPolicy.baseIntervalMilliseconds
            timerEpoch &+= 1
            taskState = .starting
            scheduleSpec = (currentGeneration, timerEpoch, currentIntervalMilliseconds)
        }
        var shouldPollImmediately = false
        if triggerImmediatePoll {
            if queryInFlight {
                pendingImmediatePoll = true
            } else {
                shouldPollImmediately = true
            }
        }
        lock.unlock()

        taskToCancel?.cancel()
        if let scheduleSpec {
            scheduleTimer(
                generation: scheduleSpec.generation,
                timerEpoch: scheduleSpec.timerEpoch,
                intervalMilliseconds: scheduleSpec.intervalMilliseconds
            )
            logger(
                "RUNTIME PERMISSION POLL phase=interval_updated result=active " +
                    "interval_ms=\(scheduleSpec.intervalMilliseconds) stable_polls=0"
            )
        }
        if shouldPollImmediately {
            poll(generation: currentGeneration)
        }
    }

    private func subscribe(needsAccessibility: Bool, _ handler: @escaping (Bool) -> Void) -> Subscription {
        let token = UUID()
        lock.lock()
        subscribers[token] = Subscriber(needsAccessibility: needsAccessibility, handler: handler)
        let subscriberCount = subscribers.count
        let shouldStart: Bool
        var shouldReschedule = false
        var taskToCancel: HIDRemoteScheduledTask?
        if case .idle = taskState {
            generation &+= 1
            timerEpoch &+= 1
            backoffEpoch &+= 1
            stableGrantedPollCount = 0
            pendingImmediatePoll = false
            currentIntervalMilliseconds = backoffPolicy.baseIntervalMilliseconds
            taskState = .starting
            shouldStart = true
        } else {
            shouldStart = false
            if backoffPolicy.isAdaptive {
                stableGrantedPollCount = 0
                backoffEpoch &+= 1
                if currentIntervalMilliseconds != backoffPolicy.baseIntervalMilliseconds {
                    if case .running(let task) = taskState {
                        taskToCancel = task
                    }
                    timerEpoch &+= 1
                    currentIntervalMilliseconds = backoffPolicy.baseIntervalMilliseconds
                    taskState = .starting
                    shouldReschedule = true
                }
            }
        }
        let currentGeneration = generation
        let currentEpoch = timerEpoch
        let intervalMilliseconds = currentIntervalMilliseconds
        lock.unlock()

        taskToCancel?.cancel()
        if shouldStart || shouldReschedule {
            scheduleTimer(
                generation: currentGeneration,
                timerEpoch: currentEpoch,
                intervalMilliseconds: intervalMilliseconds
            )
        }
        logger("RUNTIME PERMISSION POLL phase=subscribed result=active " +
               "subscriber_count=\(subscriberCount) timer_started=\(shouldStart)")
        return Subscription(owner: self, token: token)
    }

    private func unsubscribe(_ token: UUID) {
        lock.lock()
        guard subscribers.removeValue(forKey: token) != nil else { lock.unlock(); return }
        let subscriberCount = subscribers.count
        var taskToCancel: HIDRemoteScheduledTask?
        if subscribers.isEmpty {
            if case .running(let task) = taskState { taskToCancel = task }
            taskState = .idle
            timerEpoch &+= 1
            backoffEpoch &+= 1
            stableGrantedPollCount = 0
            pendingImmediatePoll = false
            currentIntervalMilliseconds = backoffPolicy.baseIntervalMilliseconds
        }
        lock.unlock()
        taskToCancel?.cancel()
        logger("RUNTIME PERMISSION POLL phase=unsubscribed " +
               "result=\(subscriberCount == 0 ? "stopped" : "active") " +
               "subscriber_count=\(subscriberCount) timer_stopped=\(taskToCancel != nil)")
    }

    private func scheduleTimer(
        generation: UInt64,
        timerEpoch: UInt64,
        intervalMilliseconds: UInt64
    ) {
        let task = scheduler.schedule(
            afterMilliseconds: intervalMilliseconds,
            repeatingEveryMilliseconds: intervalMilliseconds
        ) { [weak self] in self?.poll(generation: generation) }
        lock.lock()
        let shouldCancel = subscribers.isEmpty ||
            self.generation != generation ||
            self.timerEpoch != timerEpoch
        if !shouldCancel {
            taskState = .running(task)
        }
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    private func poll(generation: UInt64) {
        lock.lock()
        guard self.generation == generation, !subscribers.isEmpty, !queryInFlight else {
            lock.unlock()
            return
        }
        queryInFlight = true
        pendingImmediatePoll = false
        let pollBackoffEpoch = backoffEpoch
        let tokens = Set(subscribers.keys)
        let needsAccessibility = subscribers.values.contains { $0.needsAccessibility }
        lock.unlock()
        permissionQuery(needsAccessibility) { [weak self] snapshot in
            self?.deliver(
                snapshot,
                tokens: tokens,
                generation: generation,
                backoffEpoch: pollBackoffEpoch
            )
        }
    }

    private func deliver(
        _ snapshot: RuntimePermissionSnapshot,
        tokens: Set<UUID>,
        generation: UInt64,
        backoffEpoch pollBackoffEpoch: UInt64
    ) {
        lock.lock()
        queryInFlight = false
        let isCurrent = self.generation == generation
        lock.unlock()
        guard isCurrent else {
            logger("RUNTIME PERMISSION POLL phase=ignored reason=stale_generation generation=\(generation)")
            dispatchPendingImmediatePollIfNeeded()
            return
        }
        var anySubscriberChanged = false
        for token in tokens {
            lock.lock()
            guard self.generation == generation, var subscriber = subscribers[token] else {
                lock.unlock()
                continue
            }
            let value = subscriber.needsAccessibility ? snapshot.hidInputAvailable : snapshot.inputMonitoringGranted
            guard subscriber.lastValue != value else { lock.unlock(); continue }
            subscriber.lastValue = value
            subscribers[token] = subscriber
            lock.unlock()
            anySubscriberChanged = true
            subscriber.handler(value)
        }
        if backoffPolicy.isAdaptive {
            updateAdaptiveBackoff(
                generation: generation,
                pollBackoffEpoch: pollBackoffEpoch,
                anySubscriberChanged: anySubscriberChanged
            )
        }
        dispatchPendingImmediatePollIfNeeded(expectedGeneration: generation)
    }

    private func dispatchPendingImmediatePollIfNeeded(expectedGeneration: UInt64? = nil) {
        lock.lock()
        let generationMatches = expectedGeneration.map { self.generation == $0 } ?? true
        guard generationMatches, !subscribers.isEmpty, pendingImmediatePoll, !queryInFlight else {
            lock.unlock()
            return
        }
        pendingImmediatePoll = false
        let nextGeneration = self.generation
        lock.unlock()
        poll(generation: nextGeneration)
    }

    private func updateAdaptiveBackoff(
        generation: UInt64,
        pollBackoffEpoch: UInt64,
        anySubscriberChanged: Bool
    ) {
        lock.lock()
        guard self.generation == generation, !subscribers.isEmpty else {
            lock.unlock()
            return
        }
        let allGranted = subscribers.values.allSatisfy { $0.lastValue == true }
        if !allGranted || anySubscriberChanged {
            if stableGrantedPollCount != 0 {
                stableGrantedPollCount = 0
                backoffEpoch &+= 1
            }
        } else if self.backoffEpoch == pollBackoffEpoch {
            stableGrantedPollCount += 1
        }
        let stablePolls = stableGrantedPollCount
        let desiredInterval = backoffPolicy.intervalMilliseconds(forStableGrantedPolls: stablePolls)
        var taskToCancel: HIDRemoteScheduledTask?
        var scheduleSpec: (generation: UInt64, timerEpoch: UInt64, intervalMilliseconds: UInt64)?
        if desiredInterval != currentIntervalMilliseconds {
            if case .running(let task) = taskState {
                taskToCancel = task
            }
            currentIntervalMilliseconds = desiredInterval
            timerEpoch &+= 1
            taskState = .starting
            scheduleSpec = (generation, timerEpoch, desiredInterval)
        }
        lock.unlock()

        taskToCancel?.cancel()
        if let scheduleSpec {
            scheduleTimer(
                generation: scheduleSpec.generation,
                timerEpoch: scheduleSpec.timerEpoch,
                intervalMilliseconds: scheduleSpec.intervalMilliseconds
            )
            logger(
                "RUNTIME PERMISSION POLL phase=interval_updated result=active " +
                    "interval_ms=\(scheduleSpec.intervalMilliseconds) stable_polls=\(stablePolls)"
            )
        }
    }
}

typealias HIDPermissionPoll = RuntimePermissionPoll
