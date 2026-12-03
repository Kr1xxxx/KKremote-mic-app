import AppKit
import ApplicationServices
import Foundation

struct TranscriptCaptureSnapshot: Equatable {
    let focusIdentity: String
    let applicationName: String
    let bundleIdentifier: String
    let text: String
    let selection: NSRange
    let isSafeEditableDestination: Bool

    static func system() -> TranscriptCaptureSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        guard !AXSelfTargetPolicy.isOwnFrontmostApplication() else { return nil }
        let systemWideElement = AXUIElementCreateSystemWide()
        guard let focusedElement = axElement(
            systemWideElement,
            attribute: kAXFocusedUIElementAttribute as CFString
        ) else { return nil }

        var processIdentifier: pid_t = 0
        guard AXUIElementGetPid(focusedElement, &processIdentifier) == .success,
              !AXSelfTargetPolicy.isOwnProcess(processIdentifier),
              let application = NSRunningApplication(processIdentifier: processIdentifier),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier,
              let text = axString(focusedElement, attribute: kAXValueAttribute as CFString),
              let selection = axRange(
                focusedElement,
                attribute: kAXSelectedTextRangeAttribute as CFString
              ),
              selection.location >= 0,
              NSMaxRange(selection) <= (text as NSString).length
        else { return nil }

        let role = axString(focusedElement, attribute: kAXRoleAttribute as CFString) ?? ""
        let subrole = axString(focusedElement, attribute: kAXSubroleAttribute as CFString) ?? ""
        let roleIsEditable = role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox"
        let enabled = axBool(focusedElement, attribute: kAXEnabledAttribute as CFString) ?? true
        let editable = axBool(focusedElement, attribute: "AXEditable" as CFString) ?? roleIsEditable
        let protectedContent = axBool(
            focusedElement,
            attribute: "AXProtectedContent" as CFString
        ) ?? false
        let semanticText = [
            axString(focusedElement, attribute: kAXIdentifierAttribute as CFString),
            axString(focusedElement, attribute: kAXTitleAttribute as CFString),
            axString(focusedElement, attribute: kAXDescriptionAttribute as CFString),
            axString(focusedElement, attribute: kAXHelpAttribute as CFString),
            axString(focusedElement, attribute: kAXPlaceholderValueAttribute as CFString),
        ].compactMap { $0 }.joined(separator: " ")

        return TranscriptCaptureSnapshot(
            focusIdentity: "\(processIdentifier):\(CFHash(focusedElement))",
            applicationName: application.localizedName ?? "",
            bundleIdentifier: application.bundleIdentifier ?? "",
            text: text,
            selection: selection,
            isSafeEditableDestination: isSafeEditable(
                role: role,
                subrole: subrole,
                enabled: enabled,
                editable: editable,
                protectedContent: protectedContent,
                semanticText: semanticText
            )
        )
    }

    private static func isSafeEditable(
        role: String,
        subrole: String,
        enabled: Bool,
        editable: Bool,
        protectedContent: Bool,
        semanticText: String
    ) -> Bool {
        guard enabled, editable, !protectedContent else { return false }
        guard role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox" else {
            return false
        }
        guard role != "AXSecureTextField", subrole != "AXSecureTextField" else { return false }
        let normalized = semanticText.lowercased()
        let sensitiveTerms = [
            "password", "passcode", "secret", "api key", "apikey", "token",
            "credit card", "search", "find", "filter", "address bar", "settings",
            "preferences", "command palette", "密码", "口令", "密钥", "令牌",
            "信用卡", "搜索", "查找", "筛选", "设置", "偏好",
        ]
        return !sensitiveTerms.contains(where: normalized.contains)
    }

    private static func axElement(_ element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func axString(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func axBool(_ element: AXUIElement, attribute: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? Bool
    }

    private static func axRange(_ element: AXUIElement, attribute: CFString) -> NSRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }
}

enum VoiceTargetActivityInterruption: String, Equatable {
    case targetChanged = "target_changed"
    case selectedTextDeleted = "selected_text_deleted"
}

final class VoiceTargetActivityMonitor {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> VoiceFnTapScheduledTask
    typealias SnapshotProvider = () -> TranscriptCaptureSnapshot?

    private let pollInterval: TimeInterval
    private let schedule: Scheduler
    private let snapshot: SnapshotProvider
    private let onInterruption: (VoiceTargetActivityInterruption) -> Void
    private let log: (String) -> Void
    private var task: VoiceFnTapScheduledTask?
    private var baseline: TranscriptCaptureSnapshot?
    private var previous: TranscriptCaptureSnapshot?
    private var isRunning = false

    init(
        pollInterval: TimeInterval = 0.15,
        schedule: @escaping Scheduler = VoiceFnTapScheduledTask.mainQueue,
        snapshot: @escaping SnapshotProvider = TranscriptCaptureSnapshot.system,
        onInterruption: @escaping (VoiceTargetActivityInterruption) -> Void,
        log: @escaping (String) -> Void = AppLogger.shared.write
    ) {
        self.pollInterval = pollInterval
        self.schedule = schedule
        self.snapshot = snapshot
        self.onInterruption = onInterruption
        self.log = log
    }

    func start() {
        stop()
        guard let initial = snapshot(), initial.isSafeEditableDestination else {
            log("VOICE TARGET MONITOR skipped reason=initial_target_unavailable")
            return
        }
        baseline = initial
        previous = initial
        isRunning = true
        log("VOICE TARGET MONITOR started")
        schedulePoll()
    }

    func stop() {
        guard isRunning || task != nil else { return }
        task?.cancel()
        task = nil
        baseline = nil
        previous = nil
        isRunning = false
        log("VOICE TARGET MONITOR stopped")
    }

    private func schedulePoll() {
        task = schedule(pollInterval) { [weak self] in
            self?.poll()
        }
    }

    private func poll() {
        guard isRunning,
              let baseline,
              let previous,
              let current = snapshot()
        else {
            guard isRunning else { return }
            schedulePoll()
            return
        }

        if current.focusIdentity != baseline.focusIdentity ||
            current.bundleIdentifier != baseline.bundleIdentifier ||
            !current.isSafeEditableDestination {
            interrupt(.targetChanged)
            return
        }

        if Self.isSelectedTextDeletion(from: previous, to: current) {
            interrupt(.selectedTextDeleted)
            return
        }

        self.previous = current
        schedulePoll()
    }

    private func interrupt(_ reason: VoiceTargetActivityInterruption) {
        guard isRunning else { return }
        stop()
        log("VOICE TARGET MONITOR interrupted reason=\(reason.rawValue)")
        onInterruption(reason)
    }

    static func isSelectedTextDeletion(
        from previous: TranscriptCaptureSnapshot,
        to current: TranscriptCaptureSnapshot
    ) -> Bool {
        guard previous.focusIdentity == current.focusIdentity,
              previous.bundleIdentifier == current.bundleIdentifier,
              previous.selection.length > 0,
              current.selection.length == 0,
              current.selection.location == previous.selection.location
        else { return false }

        let original = previous.text as NSString
        guard previous.selection.location >= 0,
              NSMaxRange(previous.selection) <= original.length
        else { return false }
        let expected = original.replacingCharacters(in: previous.selection, with: "")
        return current.text == expected
    }
}
