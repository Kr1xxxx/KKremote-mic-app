import Foundation

enum RemoteConnectionRecoveryStatus: String, Equatable {
    case waiting, recovering, ready, paused, cancelled
    case notFound = "not_found"

    var message: LocalizedMessage {
        LocalizedMessage("connection.history.status.\(rawValue)")
    }
}

/// Why a bounded recovery episode started.
///
/// Only `.automatic` is a connection-failure retry and spends the rolling
/// failure budget. `.systemWake`, `.voiceKey`, and `.hidConnected` are
/// lifecycle/user/hardware-presence intents: they may start one bounded
/// episode even after an automatic failure budget is exhausted, but they
/// never create a background retry loop.
enum RemoteConnectionRecoveryTrigger: String, Equatable {
    case automatic
    case systemWake = "system_wake"
    case voiceKey = "voice_key"
    case hidConnected = "hid_connected"
    case manual

    var countsAgainstFailureBudget: Bool { self == .automatic }

    /// Preserves the strongest deferred trigger while system suspension defers
    /// a connection cycle (e.g. `.hidConnected` arriving milliseconds before screen wake
    /// must not be downgraded to `.automatic` on resume).
    static func mergedDeferred(
        existing: RemoteConnectionRecoveryTrigger?,
        incoming: RemoteConnectionRecoveryTrigger
    ) -> RemoteConnectionRecoveryTrigger {
        guard let existing else { return incoming }
        return incoming.deferredPriority >= existing.deferredPriority ? incoming : existing
    }

    private var deferredPriority: Int {
        switch self {
        case .automatic: return 0
        case .systemWake: return 1
        case .hidConnected: return 2
        case .voiceKey: return 3
        case .manual: return 4
        }
    }
}

enum RemoteConnectionRecoveryAdmission: Equatable {
    case started
    case alreadyActive
    case ready
    case paused
    case cooldown
    case notWaiting

    var logName: String {
        switch self {
        case .started: return "started"
        case .alreadyActive: return "already_active"
        case .ready: return "ready"
        case .paused: return "budget_paused"
        case .cooldown: return "cooldown"
        case .notWaiting: return "not_waiting"
        }
    }
}

/// The model retains one budget per device, independently of transport bridge replacement.
final class RemoteConnectionRecovery {
    static let automaticWindow: TimeInterval = 60
    static let manualWindow: TimeInterval = 30
    static let stableConnection: TimeInterval = 30
    static let manualCooldown: TimeInterval = 5
    static let discoveryWindow: TimeInterval = 20

    private(set) var status: RemoteConnectionRecoveryStatus = .waiting
    private(set) var deadline: TimeInterval?
    private(set) var attemptCount = 0
    private(set) var generation: UInt64 = 0
    private(set) var isManual = false
    private(set) var activeTrigger: RemoteConnectionRecoveryTrigger?
    private(set) var lastTerminalTrigger: RemoteConnectionRecoveryTrigger?
    private var automaticAttempts: [TimeInterval] = []
    private var lastVoiceKeyAttemptAt: TimeInterval?
    private var lastHIDConnectedAttemptAt: TimeInterval?
    private var readyAt: TimeInterval?
    private var lastManualCompletion: TimeInterval?
    private(set) var needsResume = false

    var isActive: Bool { status == .recovering }
    var presentationStatus: RemoteConnectionRecoveryStatus { needsResume ? .waiting : status }
    var manualAvailableAt: TimeInterval? { lastManualCompletion.map { $0 + Self.manualCooldown } }

    func begin(
        trigger: RemoteConnectionRecoveryTrigger,
        at now: TimeInterval
    ) -> RemoteConnectionRecoveryAdmission {
        guard !isActive else { return .alreadyActive }
        guard status != .ready else { return .ready }
        let effectiveTrigger: RemoteConnectionRecoveryTrigger
        switch trigger {
        case .automatic:
            // Background recovery only starts from an idle budget. Once the
            // rolling failure budget is exhausted it stays paused until an
            // explicit user/system intent or a new device observation.
            guard status == .waiting else {
                return status == .paused ? .paused : .notWaiting
            }
            effectiveTrigger = .automatic
        case .manual:
            guard lastManualCompletion.map({ now - $0 >= Self.manualCooldown }) ?? true else {
                return .cooldown
            }
            effectiveTrigger = .manual
        case .voiceKey:
            guard lastVoiceKeyAttemptAt.map({ now - $0 >= Self.manualCooldown }) ?? true else {
                return .cooldown
            }
            lastVoiceKeyAttemptAt = now
            effectiveTrigger = .voiceKey
        case .hidConnected:
            if status == .waiting {
                // A fresh/idle budget keeps its normal 60s / 3-attempt automatic startup window;
                // one-shot assisted recovery is only needed to wake a paused/exhausted budget.
                effectiveTrigger = .automatic
            } else {
                guard lastHIDConnectedAttemptAt.map({ now - $0 >= Self.manualCooldown }) ?? true else {
                    return .cooldown
                }
                lastHIDConnectedAttemptAt = now
                effectiveTrigger = .hidConnected
            }
        case .systemWake:
            // Eligibility is decided by the bridge from "was Ready before
            // suspension" and "this wake already attempted". The failure
            // budget itself must not block a real system wake.
            effectiveTrigger = .systemWake
        }
        activeTrigger = effectiveTrigger
        lastTerminalTrigger = nil
        isManual = effectiveTrigger == .manual
        attemptCount = 0
        generation &+= 1
        deadline = now + (effectiveTrigger.countsAgainstFailureBudget ? Self.automaticWindow : Self.manualWindow)
        status = .recovering
        return .started
    }

    @discardableResult
    func begin(manual: Bool, at now: TimeInterval) -> Bool {
        begin(trigger: manual ? .manual : .automatic, at: now) == .started
    }

    func claimAttempt(at now: TimeInterval) -> Bool {
        guard isActive, let trigger = activeTrigger else { return false }
        guard let deadline, now < deadline else {
            finish(at: now)
            return false
        }
        switch trigger {
        case .automatic:
            automaticAttempts.removeAll { now - $0 >= 600 }
            guard attemptCount < 3, automaticAttempts.count < 6 else {
                finish(at: now)
                return false
            }
            attemptCount += 1
            automaticAttempts.append(now)
            return true
        case .manual, .systemWake, .voiceKey, .hidConnected:
            // Assisted episodes are one shot. If the one attempt fails, the
            // device stays paused until the next explicit trigger.
            guard attemptCount < 1 else {
                finish(at: now)
                return false
            }
            attemptCount += 1
            return true
        }
    }

    func retryDelay(at now: TimeInterval) -> TimeInterval? {
        guard isActive else { return nil }
        guard activeTrigger == .automatic else {
            finish(at: now)
            return nil
        }
        let delay: TimeInterval = attemptCount == 1 ? 3 : 10
        guard !isManual, attemptCount < 3, automaticAttempts.count < 6,
              let deadline, now + delay < deadline
        else {
            finish(at: now)
            return nil
        }
        return delay
    }

    @discardableResult
    func connected(at now: TimeInterval) -> Bool {
        guard isActive, let deadline, now < deadline else {
            finish(at: now)
            return false
        }
        if isManual { lastManualCompletion = now }
        readyAt = now
        needsResume = false
        status = .ready
        return true
    }

    /// Brief Ready must continue the original episode, rather than mint a fresh budget.
    func disconnected(
        at now: TimeInterval,
        trigger: RemoteConnectionRecoveryTrigger = .automatic
    ) {
        guard status == .ready else { return }
        needsResume = false
        if let readyAt, now - readyAt >= Self.stableConnection {
            status = .waiting
            _ = begin(trigger: trigger, at: now)
        } else if trigger == .automatic, activeTrigger != .automatic {
            // An assisted connection (.voiceKey / .systemWake / .manual / .hidConnected)
            // actually reached Ready, proving the remote is present. A subsequent
            // unexpected drop transitions into a bounded automatic recovery (still
            // governed by the rolling 6-per-600s failure budget) instead of dying
            // immediately with zero retries.
            status = .waiting
            _ = begin(trigger: .automatic, at: now)
        } else {
            status = .recovering
            // A brief Ready keeps the existing episode. Automatic flaps stay
            // charged to the rolling failure budget.
            if trigger != .automatic {
                activeTrigger = trigger
            }
        }
        readyAt = nil
    }

    func interrupted(suspended: Bool, at now: TimeInterval) {
        guard status == .ready else { return }
        if suspended { needsResume = true }
        else { disconnected(at: now) }
    }

    func resume(at now: TimeInterval) {
        guard needsResume else { return }
        needsResume = false
        disconnected(at: now)
    }

    /// Resume after a real system sleep. The wake is a lifecycle event, not a
    /// failed handshake, so it starts an assisted one-shot episode even if the
    /// previous automatic failure budget was exhausted.
    func resume(trigger: RemoteConnectionRecoveryTrigger, at now: TimeInterval) {
        guard needsResume else { return }
        needsResume = false
        readyAt = nil
        status = .waiting
        _ = begin(trigger: trigger, at: now)
    }

    /// A wake can arrive while the bridge is still marked Ready. Start a fresh
    /// assisted episode instead of applying the brief-Ready flap rule, which
    /// would otherwise leave no deadline or attempt for the wake.
    func forceAssistedEpisode(
        trigger: RemoteConnectionRecoveryTrigger,
        at now: TimeInterval
    ) {
        guard trigger != .automatic else { return }
        readyAt = nil
        needsResume = false
        status = .waiting
        _ = begin(trigger: trigger, at: now)
    }

    func finish(at now: TimeInterval, cancelled: Bool = false) {
        guard isActive else { return }
        if isManual { lastManualCompletion = now }
        lastTerminalTrigger = activeTrigger
        status = cancelled ? .cancelled : isManual ? .notFound : .paused
        activeTrigger = nil
    }
}

/// Tracks HID transport presence independently of UI button readiness so that:
/// - `connected_system_actions_may_remain` is still recognized as connected HID transport,
/// - transient `waiting_for_device` emissions during `startHIDMonitors()` rebuilds do not
///   masquerade as a fresh physical arrival, and
/// - only an actual non-connected -> connected arrival earns a `.hidConnected` trigger.
enum HIDPresenceTransitionPolicy {
    static func isConnectedStatusKey(_ key: String) -> Bool {
        key.hasPrefix("button_mapping.status.connected")
    }

    static func isExplicitDisconnectStatusKey(_ key: String) -> Bool {
        key == "button_mapping.status.disconnected"
            || key.hasPrefix("button_mapping.error.")
            || key.hasPrefix("button_mapping.permission.")
    }

    static func recoveryTrigger(
        forStatusKey statusKey: String,
        profileID: UUID,
        connectedProfiles: inout Set<UUID>
    ) -> RemoteConnectionRecoveryTrigger? {
        if isConnectedStatusKey(statusKey) {
            let isFreshArrival = connectedProfiles.insert(profileID).inserted
            return isFreshArrival ? .hidConnected : .automatic
        }
        if isExplicitDisconnectStatusKey(statusKey) {
            connectedProfiles.remove(profileID)
        }
        return nil
    }
}
