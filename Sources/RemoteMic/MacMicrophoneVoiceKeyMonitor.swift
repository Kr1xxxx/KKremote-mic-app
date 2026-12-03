import CoreGraphics
import Foundation

private func macMicrophoneVoiceKeyCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
    context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let context {
        Unmanaged<MacMicrophoneVoiceKeyMonitor>.fromOpaque(context)
            .takeUnretainedValue().observe(type: type, event: event)
    }
    // A listen-only tap never consumes or replaces the user's key.
    return Unmanaged.passUnretained(event)
}

/// Observes the configured physical voice modifier, including Fn, without registering it as a hotkey.
final class MacMicrophoneVoiceKeyMonitor {
    private enum TapLevel: String {
        case hid = "hid_head"
        case session = "session_head"

        var location: CGEventTapLocation {
            self == .hid ? .cghidEventTap : .cgSessionEventTap
        }
    }

    var onEdge: (Bool, TimeInterval) -> Void = { _, _ in }
    private let lock = NSLock()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapLevel: TapLevel?
    private var tapOwner: Unmanaged<MacMicrophoneVoiceKeyMonitor>?
    private var generation: UInt64 = 0
    private var mode: VoiceKeyMode = .function

    @discardableResult
    func start(mode: VoiceKeyMode) -> Bool {
        lock.lock()
        let alreadyListening = port != nil && self.mode == mode
        lock.unlock()
        if alreadyListening { return true }
        stop()
        guard CGPreflightListenEventAccess() else {
            AppLogger.shared.write("MAC MICROPHONE KEY_MONITOR phase=failed reason=input_monitoring_permission")
            return false
        }
        lock.lock()
        self.mode = mode
        lock.unlock()

        // A voice tool such as Doubao may consume Fn in an earlier session tap.
        // Try the HID-level listen-only tap first so the physical edge remains
        // observable; fall back to the session-level head tap when unavailable.
        if installAndActivateTap(level: .hid, mode: mode) {
            return true
        }
        AppLogger.shared.write(
            "MAC MICROPHONE KEY_MONITOR phase=fallback result=session_head reason=hid_unavailable"
        )
        if installAndActivateTap(level: .session, mode: mode) {
            return true
        }
        AppLogger.shared.write("MAC MICROPHONE KEY_MONITOR phase=failed reason=tap_unavailable")
        return false
    }

    private func installAndActivateTap(
        level: TapLevel,
        mode: VoiceKeyMode
    ) -> Bool {
        let owner = Unmanaged.passRetained(self)
        guard let port = CGEvent.tapCreate(
            tap: level.location,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << CGEventType.flagsChanged.rawValue),
            callback: macMicrophoneVoiceKeyCallback,
            userInfo: owner.toOpaque()
        ) else {
            owner.release()
            AppLogger.shared.write(
                "MAC MICROPHONE KEY_MONITOR phase=failed reason=tap_create_failed tap=\(level.rawValue)"
            )
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            let drained = EventTapPort.release(port: port, source: nil)
            if drained { owner.release() }
            AppLogger.shared.write(
                "MAC MICROPHONE KEY_MONITOR phase=failed reason=run_loop_source_failed tap=\(level.rawValue)"
            )
            return false
        }
        lock.lock()
        self.port = port
        self.source = source
        self.tapLevel = level
        self.tapOwner = owner
        lock.unlock()
        guard EventTapPort.activate(port: port, source: source) else {
            lock.lock()
            let claimedOwnership: Bool
            if let currentPort = self.port, CFEqual(currentPort, port) {
                self.port = nil
                self.source = nil
                self.tapLevel = nil
                self.tapOwner = nil
                claimedOwnership = true
            } else {
                claimedOwnership = false
            }
            lock.unlock()
            if claimedOwnership {
                let drained = EventTapPort.release(port: port, source: source)
                if drained { owner.release() }
            }
            AppLogger.shared.write(
                "MAC MICROPHONE KEY_MONITOR phase=failed reason=tap_activation_failed tap=\(level.rawValue)"
            )
            return false
        }
        AppLogger.shared.write(
            "MAC MICROPHONE KEY_MONITOR phase=started result=listening " +
                "voice_key=\(mode.rawValue) event_passthrough=true tap=\(level.rawValue)"
        )
        return true
    }

    func stop() {
        lock.lock()
        let port = self.port
        let source = self.source
        let owner = self.tapOwner
        let tapLevel = self.tapLevel?.rawValue ?? "unknown"
        self.port = nil
        self.source = nil
        self.tapLevel = nil
        self.tapOwner = nil
        generation &+= 1
        lock.unlock()
        if port != nil || source != nil {
            let drained = EventTapPort.release(port: port, source: source)
            if drained {
                owner?.release()
            } else if owner != nil {
                AppLogger.shared.write(
                    "MAC MICROPHONE KEY_MONITOR phase=stop_deferred result=owner_retained reason=tap_thread_unresponsive tap=\(tapLevel)"
                )
            }
        } else {
            owner?.release()
        }
        if port != nil {
            AppLogger.shared.write("MAC MICROPHONE KEY_MONITOR phase=completed result=stopped tap=\(tapLevel)")
        }
    }

    private func currentGeneration() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func observe(type: CGEventType, event: CGEvent) {
        lock.lock()
        let port = self.port
        let generation = self.generation
        let mode = self.mode
        let tapLevel = self.tapLevel?.rawValue ?? "unknown"
        lock.unlock()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        if let observation = FnKeyDiagnostics.eventObservation(
            source: "hid_tap",
            tap: tapLevel,
            type: type,
            event: event
        ) {
            AppLogger.shared.write(observation)
        }
        if let observation = FnKeyDiagnostics.combinationObservation(
            source: "hid_tap",
            tap: tapLevel,
            type: type,
            event: event
        ) {
            AppLogger.shared.write(observation)
        }
        guard port != nil, let pressed = Self.physicalEdge(type: type, event: event, mode: mode) else { return }
        let observedAt = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            guard let self, self.currentGeneration() == generation else { return }
            self.onEdge(pressed, observedAt)
        }
    }

    static func physicalEdge(type: CGEventType, event: CGEvent, mode: VoiceKeyMode) -> Bool? {
        guard type == .flagsChanged,
              event.getIntegerValueField(.keyboardEventKeycode) == Int64(mode.keyCode),
              event.getIntegerValueField(.eventSourceUserData) != KeyboardInjector.syntheticEventMarker else { return nil }
        return event.flags.contains(mode.eventFlags)
    }

    deinit { stop() }
}
