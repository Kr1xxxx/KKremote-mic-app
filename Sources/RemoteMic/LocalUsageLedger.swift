import Foundation

/// Numeric local summaries. Legacy settings remain readable by earlier versions.
struct LocalUsageCounters: Codable, Equatable {
    var button_count: UInt64 = 0
    var voice_duration_ms: UInt64 = 0
    var voice_session_count: UInt64 = 0
    var longest_voice_ms: UInt64 = 0
}

struct LocalUsageArchive: Codable {
    var schema_version = 1
    var first_day: String
    var last_observed_day: String
    var incomplete_days: Set<String>
    var open_session_day: String?
    var days: [String: LocalUsageCounters]
    var lifetime: LocalUsageCounters
}

final class LocalUsageLedger: @unchecked Sendable {
    static let storageKey = "usage.localSummary.v1"
    static let defaultPersistenceDebounceInterval: TimeInterval = 1.0

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private struct DayBounds {
        let start: Date
        let end: Date
        let key: String
    }

    private static let dayBoundsLock = NSLock()
    private static var cachedDayBounds: DayBounds?

    private static func dayBounds(for date: Date) -> DayBounds {
        dayBoundsLock.lock()
        if let cached = cachedDayBounds, cached.start <= date && date < cached.end {
            dayBoundsLock.unlock()
            return cached
        }
        dayBoundsLock.unlock()

        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        let key = formatDay(year: parts.year!, month: parts.month!, day: parts.day!)
        let bounds = DayBounds(start: start, end: end, key: key)

        dayBoundsLock.lock()
        cachedDayBounds = bounds
        dayBoundsLock.unlock()
        return bounds
    }

    private static func formatDay(year: Int, month: Int, day: Int) -> String {
        guard (0...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else {
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
        let zero: UInt8 = 48
        let dash: UInt8 = 45
        let bytes: [UInt8] = [
            zero + UInt8((year / 1000) % 10),
            zero + UInt8((year / 100) % 10),
            zero + UInt8((year / 10) % 10),
            zero + UInt8(year % 10),
            dash,
            zero + UInt8(month / 10),
            zero + UInt8(month % 10),
            dash,
            zero + UInt8(day / 10),
            zero + UInt8(day % 10),
        ]
        return String(decoding: bytes, as: UTF8.self)
    }

    static func day(_ date: Date) -> String {
        dayBounds(for: date).key
    }

    private let defaults: UserDefaults
    private let persistenceDebounceInterval: TimeInterval
    private let persistenceQueue: DispatchQueue?
    private let notificationCenter: NotificationCenter
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var _archive: LocalUsageArchive?
    private var sessionStart: Date?
    private var sessionSamples: UInt64 = 0
    private var sessionSegments: [String: UInt64] = [:]
    private var pendingPersistDate: Date?
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var pendingPersistToken: UInt64 = 0
    private var willTerminateObserver: NSObjectProtocol?
    private var cachedCutoffSourceDay: String?
    private var cachedCutoffDay: String?

    var archive: LocalUsageArchive? {
        lock.lock()
        defer { lock.unlock() }
        return _archive
    }

    init(
        defaults: UserDefaults,
        buttonCount: UInt64,
        voiceDuration: TimeInterval,
        longestVoice: TimeInterval,
        now: Date = Date(),
        persistenceDebounceInterval: TimeInterval = LocalUsageLedger.defaultPersistenceDebounceInterval,
        notificationCenter: NotificationCenter = .default
    ) {
        self.defaults = defaults
        let resolvedDebounce = max(0, persistenceDebounceInterval)
        self.persistenceDebounceInterval = resolvedDebounce
        self.persistenceQueue = resolvedDebounce > 0
            ? DispatchQueue(label: "RemoteMic.localUsageLedger.persist", qos: .utility)
            : nil
        self.notificationCenter = notificationCenter
        let today = Self.day(now)
        let baseline = LocalUsageCounters(
            button_count: buttonCount,
            voice_duration_ms: Self.milliseconds(voiceDuration),
            longest_voice_ms: Self.milliseconds(longestVoice)
        )
        if let data = defaults.data(forKey: Self.storageKey) {
            guard var stored = try? decoder.decode(LocalUsageArchive.self, from: data),
                  stored.schema_version == 1 else { return }
            // An interrupted session or an older app can leave an unmeasured interval.
            let hasLegacyGap = baseline.button_count > stored.lifetime.button_count ||
                baseline.voice_duration_ms > stored.lifetime.voice_duration_ms
            if stored.open_session_day != nil || hasLegacyGap {
                let start = stored.open_session_day ?? stored.last_observed_day
                var date = Self.calendar.date(byAdding: .day, value: -14, to: now)!
                while date <= now {
                    let day = Self.day(date)
                    if day >= start { stored.incomplete_days.insert(day) }
                    date = Self.calendar.date(byAdding: .day, value: 1, to: date)!
                }
            }
            stored.open_session_day = nil
            stored.lifetime.button_count = max(stored.lifetime.button_count, baseline.button_count)
            stored.lifetime.voice_duration_ms = max(stored.lifetime.voice_duration_ms, baseline.voice_duration_ms)
            stored.lifetime.longest_voice_ms = max(stored.lifetime.longest_voice_ms, baseline.longest_voice_ms)
            stored.last_observed_day = today
            _archive = stored
        } else {
            _archive = LocalUsageArchive(
                first_day: today,
                last_observed_day: today,
                incomplete_days: [today],
                days: [:],
                lifetime: baseline
            )
        }
        persistNowLocked(at: now)
        if resolvedDebounce > 0 {
            willTerminateObserver = notificationCenter.addObserver(
                forName: NSNotification.Name("NSApplicationWillTerminateNotification"),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.flush()
            }
        }
    }

    deinit {
        if let observer = willTerminateObserver {
            notificationCenter.removeObserver(observer)
        }
        flush()
    }

    func recordButton(at date: Date) {
        lock.lock()
        defer { lock.unlock() }
        guard var state = _archive else { return }
        let bounds = Self.dayBounds(for: date)
        let day = bounds.key
        var counters = state.days[day] ?? LocalUsageCounters()
        counters.button_count = Self.add(counters.button_count, 1)
        state.days[day] = counters
        state.lifetime.button_count = Self.add(state.lifetime.button_count, 1)
        let cutoff = cutoffDayLocked(for: bounds)
        state.days = state.days.filter { $0.key >= cutoff }
        state.incomplete_days = state.incomplete_days.filter { $0 >= cutoff }
        state.last_observed_day = day
        _archive = state
        if persistenceDebounceInterval <= 0 || persistenceQueue == nil {
            persistNowLocked(at: date)
        } else {
            pendingPersistDate = date
            scheduleDebouncedPersistLocked()
        }
    }

    func beginVoice(at date: Date) {
        lock.lock()
        defer { lock.unlock() }
        guard sessionStart == nil, _archive != nil else { return }
        sessionStart = date
        sessionSamples = 0
        sessionSegments = [:]
        _archive?.open_session_day = Self.day(date)
        cancelPendingPersistLocked()
        pendingPersistDate = nil
        persistNowLocked(at: date)
    }

    /// The shared receive boundary calls this once per accepted 16 kHz PCM batch.
    /// Counting samples excludes waiting, pauses, wall-clock jumps and output fan-out.
    func recordSamples(_ count: Int, endingAt date: Date) {
        lock.lock()
        defer { lock.unlock() }
        recordSamplesLocked(count, endingAt: date)
    }

    private func recordSamplesLocked(_ count: Int, endingAt date: Date) {
        guard count > 0, sessionStart != nil, _archive != nil else { return }
        let samples = UInt64(count)
        sessionSamples = Self.add(sessionSamples, samples)
        var remaining = samples
        var end = date
        while remaining > 0 {
            let bounds = Self.dayBounds(for: end)
            let capacity = UInt64(max(0, end.timeIntervalSince(bounds.start) * 16_000).rounded())
            if capacity == 0 {
                end = end.addingTimeInterval(-1.0 / 16_000)
                continue
            }
            let part = min(remaining, capacity)
            sessionSegments[bounds.key, default: 0] = Self.add(sessionSegments[bounds.key, default: 0], part)
            remaining -= part
            end = end.addingTimeInterval(-Double(part) / 16_000)
        }
    }

    /// A caller without an active receive session can supply an already measured duration.
    @discardableResult
    func finishVoice(fallbackDuration: TimeInterval, startedAt: Date?, endedAt: Date) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard var state = _archive else { return fallbackDuration }
        let hadSession = sessionStart != nil
        let start = sessionStart ?? startedAt ?? endedAt.addingTimeInterval(-max(0, fallbackDuration))
        let duration = hadSession ? Double(sessionSamples) / 16_000 : fallbackDuration
        let totalMS = Self.milliseconds(duration)
        var segments = sessionSegments
        if !hadSession, totalMS > 0 {
            sessionStart = start
            recordSamplesLocked(Int(min(Double(Int.max), duration * 16_000)), endingAt: endedAt)
            segments = sessionSegments
        }
        if totalMS > 0 {
            var allocated: UInt64 = 0
            let days = segments.keys.sorted()
            for (index, day) in days.enumerated() {
                let ms = index == days.count - 1 ? totalMS - min(totalMS, allocated) : min(totalMS - min(totalMS, allocated), segments[day]! / 16)
                var counters = state.days[day] ?? LocalUsageCounters()
                counters.voice_duration_ms = Self.add(counters.voice_duration_ms, ms)
                state.days[day] = counters
                allocated += ms
            }
            let startDay = Self.day(start)
            var counters = state.days[startDay] ?? LocalUsageCounters()
            counters.voice_session_count = Self.add(counters.voice_session_count, 1)
            counters.longest_voice_ms = max(counters.longest_voice_ms, totalMS)
            state.days[startDay] = counters
            state.lifetime.voice_session_count = Self.add(state.lifetime.voice_session_count, 1)
            state.lifetime.voice_duration_ms = Self.add(state.lifetime.voice_duration_ms, totalMS)
            state.lifetime.longest_voice_ms = max(state.lifetime.longest_voice_ms, totalMS)
        }
        state.open_session_day = nil
        _archive = state
        sessionStart = nil
        sessionSamples = 0
        sessionSegments = [:]
        cancelPendingPersistLocked()
        pendingPersistDate = nil
        persistNowLocked(at: endedAt)
        return Double(totalMS) / 1000
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        cancelPendingPersistLocked()
        guard let date = pendingPersistDate else { return }
        pendingPersistDate = nil
        persistNowLocked(at: date)
    }

    private func cancelPendingPersistLocked() {
        pendingPersistToken &+= 1
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
    }

    private func scheduleDebouncedPersistLocked() {
        cancelPendingPersistLocked()
        let token = pendingPersistToken
        let workItem = DispatchWorkItem { [weak self] in
            self?.flushDebounced(token: token)
        }
        pendingPersistWorkItem = workItem
        persistenceQueue?.asyncAfter(deadline: .now() + persistenceDebounceInterval, execute: workItem)
    }

    private func flushDebounced(token: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard token == pendingPersistToken else { return }
        pendingPersistWorkItem = nil
        guard let date = pendingPersistDate else { return }
        pendingPersistDate = nil
        persistNowLocked(at: date)
    }

    private func persistNowLocked(at date: Date) {
        guard var state = _archive else { return }
        let bounds = Self.dayBounds(for: date)
        let cutoff = cutoffDayLocked(for: bounds)
        state.days = state.days.filter { $0.key >= cutoff }
        state.incomplete_days = state.incomplete_days.filter { $0 >= cutoff }
        state.last_observed_day = bounds.key
        _archive = state
        guard let data = try? encoder.encode(state) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private func cutoffDayLocked(for bounds: DayBounds) -> String {
        if cachedCutoffSourceDay == bounds.key, let cachedCutoffDay {
            return cachedCutoffDay
        }
        let cutoffDate = Self.calendar.date(byAdding: .day, value: -14, to: bounds.start)!
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: cutoffDate)
        let cutoff = Self.formatDay(year: parts.year!, month: parts.month!, day: parts.day!)
        cachedCutoffSourceDay = bounds.key
        cachedCutoffDay = cutoff
        return cutoff
    }

    private static func add(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let (result, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : result
    }

    private static func milliseconds(_ duration: TimeInterval) -> UInt64 {
        guard duration.isFinite, duration > 0 else { return 0 }
        let value = duration * 1000
        if value >= Double(UInt64.max) { return .max }
        return UInt64(value.rounded(.down))
    }
}
