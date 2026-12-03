import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

enum KeyboardInjector {
    typealias ApplicationOpener = (
        URL,
        PresetApplication,
        @escaping (pid_t?, Error?) -> Void
    ) -> Void
    typealias FrontmostApplicationProvider = () -> (bundleIdentifier: String, processIdentifier: pid_t)?
    typealias CustomApplicationOpener = (
        URL,
        CustomApplicationProfile,
        @escaping (pid_t?, Error?) -> Void
    ) -> Void
    typealias KeyPoster = (CGKeyCode, CGEventFlags) -> Void
    typealias KeyStatePoster = (CGKeyCode, Bool, CGEventFlags) -> Bool
    typealias ScrollPoster = (Int32) -> Void
    typealias MouseMovePoster = (MouseMoveDirection, Int) -> Bool
    typealias SystemKeyPoster = (Int32) -> Void

    /// Dock 进程当前拥有的窗口数量。
    ///
    /// 切换器打开时 Dock 会多出一个窗口，这是判断“切换器是否还开着”最稳的信号：
    /// 辅助功能里的切换器列表在部分系统上会一直存在（即使切换器没开），
    /// 也会在切换器开着时随机消失，不能用来判断。
    static func dockWindowCount() -> Int {
        guard let dock = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.dock"
        ).first else { return 0 }
        let windows = (
            CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]
        ) ?? []
        let dockIdentifier = Int(dock.processIdentifier)
        return windows.filter {
            (($0[kCGWindowOwnerPID as String] as? NSNumber)?.intValue ?? -1) == dockIdentifier
        }.count
    }

    struct ApplicationVisibilitySnapshot: Equatable {
        let bundleIdentifier: String
        let processActive: Bool?
        let processHidden: Bool?
        let processTerminated: Bool?
        let activationPolicy: String
        let ordinaryWindowCount: Int?
        let onscreenWindowCount: Int?

        var hasVisibleWindow: Bool? {
            onscreenWindowCount.map { $0 > 0 }
        }

        var isUserVisible: Bool? {
            guard let processActive,
                  let processHidden,
                  let processTerminated,
                  let onscreenWindowCount
            else { return nil }
            return processActive && !processHidden && !processTerminated && onscreenWindowCount > 0
        }
    }

    final class AppSwitcherSession {
        /// 返回值必须由调用方持有：DispatchSourceTimer 任务一旦释放，定时器就不会触发。
        typealias DelayScheduler = (UInt64, @escaping () -> Void) -> AnyObject?

        /// ⌥ 按下与 ⌘ 松开必须分两个事件周期送达：同一批送进 Dock 时，它处理 ⌘ 抬起
        /// 读到的已经是 ⌥ 松开的最终状态，最小化窗口不会回来。
        static let optionHoldMilliseconds: UInt64 = 60
        static let optionReleaseMilliseconds: UInt64 = 100
        static let windowPickerCommandReleaseMilliseconds: UInt64 = 80
        static let mainQueueScheduler: DelayScheduler = { milliseconds, action in
            let item = DispatchWorkItem(block: action)
            DispatchQueue.main.asyncAfter(
                deadline: .now() + .milliseconds(Int(milliseconds)),
                execute: item
            )
            return item
        }

        private let keyStatePoster: KeyStatePoster
        private let scheduler: DelayScheduler
        private var diagnosticLogger: ((String) -> Void)?
        private var optionHoldTask: AnyObject?
        private var optionReleaseTask: AnyObject?
        private var commandReleaseTask: AnyObject?
        private var modifierReleaseGeneration: UInt64 = 0
        private(set) var isWindowPickerActive = false
        /// 窗口层里是否已经用方向键选中过某个窗口（原生语义：选中后 Enter/Esc 才响应）。
        private(set) var pickerHasHighlight = false
        private var commandReleasePending = false
        private(set) var isActive = false
        /// 已经按下 ⌥/保持 ⌘、但还没走完释放流程；调度失败时由 watchdog 兜底。
        private(set) var hasPendingRelease = false

        /// 合成按键按下与抬起之间保持的时长（微秒）。
        /// 真实按键会按住几十毫秒；按下抬起同一瞬间送达的合成事件，
        /// 部分系统 UI（macOS 13 的 App 切换器）会直接忽略。
        static let syntheticKeyHoldMicroseconds: UInt32 = 25_000

        /// ⌘ 按下与 Tab 按下之间要留出的间隔。
        ///
        /// 合成事件的修饰键状态不一定在下一条事件到达前就登记完：
        /// 真机日志（macOS 14/15）里“⌘ 刚按下就紧跟 Tab”经常打不开切换器，
        /// 而稍后再按一次（⌘ 已经按住）就能打开。
        static let commandSettleMicroseconds: UInt32 = 80_000

        /// 方向键是否真的能在切换器里移动高亮：nil 表示还没验证过。
        /// macOS 14/15 上方向键无效、Tab 循环有效（真机验证），因此验证失败
        /// 后就改用 Tab 循环。
        private(set) var arrowNavigationSupported: Bool?

        init(
            keyStatePoster: @escaping KeyStatePoster = KeyboardInjector.postKeyState,
            scheduler: @escaping DelayScheduler = AppSwitcherSession.mainQueueScheduler
        ) {
            self.keyStatePoster = keyStatePoster
            self.scheduler = scheduler
        }

        /// 记录方向键导航是否可用（由监视器在验证高亮后回填）。
        func markArrowNavigation(supported: Bool) {
            arrowNavigationSupported = supported
        }

        func setDiagnosticLogger(_ logger: @escaping (String) -> Void) {
            diagnosticLogger = logger
        }

        private func post(
            _ keyCode: CGKeyCode,
            isDown: Bool,
            flags: CGEventFlags,
            role: String
        ) -> Bool {
            let result = keyStatePoster(keyCode, isDown, flags)
            diagnosticLogger?(
                "role=\(role) key_code=\(keyCode) edge=\(isDown ? "down" : "up") " +
                    "command=\(flags.contains(.maskCommand)) success=\(result)"
            )
            return result
        }

        @discardableResult
        func trigger() -> Bool {
            if isActive {
                // 已经在窗口选择层，再发 ⌘Tab 会重开切换器。
                if isWindowPickerActive { return true }
                return postTab()
            }

            guard post(leftCommandKeyCode, isDown: true, flags: .maskCommand, role: "command") else {
                return false
            }
            // 等修饰键状态登记完再发 Tab，否则部分系统（macOS 14/15）会打不开切换器。
            usleep(Self.commandSettleMicroseconds)
            guard postTab() else {
                _ = post(leftCommandKeyCode, isDown: false, flags: [], role: "command")
                return false
            }
            isActive = true
            return true
        }

        /// 取消切换器。
        ///
        /// `dismissSwitcher` 为 false 时只松开 ⌘，不补 Escape：系统已经自己关掉切换器
        /// （例如用户点了别处），此时补发的 Escape 会落在前台 App 上，关掉它的弹窗或窗口。
        @discardableResult
        func cancel(dismissSwitcher: Bool = true) -> Bool {
            if isWindowPickerActive {
                _ = releaseCommandForWindowPicker()
                let escapedDown = !dismissSwitcher
                    || post(53, isDown: true, flags: [], role: "escape")
                let escapedUp = !dismissSwitcher
                    || post(53, isDown: false, flags: [], role: "escape")
                isWindowPickerActive = false
                isActive = false
                return escapedDown && escapedUp
            }
            guard isActive else { return true }
            // 原生语义：切换器里松开 ⌘ 就等于确认高亮 App，只发 ⌘ 抬起会把「取消」变成切换。
            // 取消必须先在 ⌘ 仍按住时发 Escape，再松开 ⌘；Escape 失败也不能把 ⌘ 留在按下状态。
            let escaped = !dismissSwitcher
                || post(53, isDown: true, flags: .maskCommand, role: "escape")
            let escapedUp = !dismissSwitcher
                || post(53, isDown: false, flags: .maskCommand, role: "escape")
            let released = post(leftCommandKeyCode, isDown: false, flags: [], role: "command")
            isActive = false
            return escaped && escapedUp && released
        }

        /// 切换器里按 ↑/↓ 会进入目标 App 的窗口选择（App Exposé）：
        /// 第一次带 ⌘ 发送，让系统从切换器切到窗口层；之后 ⌘ 必须松开，
        /// 方向键和回车才能作用在窗口选择上，而不是变成 ⌘← / ⌘→ 之类的系统快捷键。
        @discardableResult
        func moveWindowSelection(up: Bool) -> Bool {
            guard isActive else { return false }
            if !isWindowPickerActive {
                // 原生只有 ⌘↓ 能进入窗口层；上键进入时同样发 ⌘↓，
                // 之后 ↑/↓ 只决定方向键的移动方向。
                let pressed = post(
                    125,
                    isDown: true,
                    flags: .maskCommand,
                    role: "window_picker"
                )
                usleep(Self.syntheticKeyHoldMicroseconds)
                let released = post(
                    125,
                    isDown: false,
                    flags: .maskCommand,
                    role: "window_picker"
                )
                isWindowPickerActive = true
                pickerHasHighlight = false
                commandReleasePending = true
                hasPendingRelease = true
                modifierReleaseGeneration &+= 1
                let generation = modifierReleaseGeneration
                commandReleaseTask = scheduler(Self.windowPickerCommandReleaseMilliseconds) {
                    [weak self] in
                    guard let self, self.modifierReleaseGeneration == generation else { return }
                    _ = self.releaseCommandForWindowPicker()
                }
                return pressed && released
            }
            let keyCode: CGKeyCode = up ? 126 : 125
            _ = releaseCommandForWindowPicker()
            let posted = post(keyCode, isDown: true, flags: [], role: "window_selection") &&
                post(keyCode, isDown: false, flags: [], role: "window_selection")
            if posted { pickerHasHighlight = true }
            return posted
        }

        @discardableResult
        private func releaseCommandForWindowPicker() -> Bool {
            guard commandReleasePending else { return true }
            commandReleasePending = false
            hasPendingRelease = false
            return post(leftCommandKeyCode, isDown: false, flags: [], role: "command")
        }

        /// 系统切换器只在「⌥ 已经按住、随后松开 ⌘」时才把目标 App 最小化的窗口带回前台。
        /// 先松开 ⌘ 再按 ⌥ 等价于普通 ⌘Tab，只会换成目标 App 的菜单栏，窗口仍留在程序坞。
        @discardableResult
        func confirm() -> Bool {
            guard isActive else { return true }
            if isWindowPickerActive {
                // 窗口选择层里 OK 等于回车：打开当前高亮的窗口。
                _ = releaseCommandForWindowPicker()
                let posted = postKeyWithHold(code: 36, flags: [], role: "return")
                isActive = false
                isWindowPickerActive = false
                return posted
            }
            isActive = false
            guard post(
                leftOptionKeyCode,
                isDown: true,
                flags: [.maskCommand, .maskAlternate],
                role: "option"
            ) else {
                return post(leftCommandKeyCode, isDown: false, flags: [], role: "command")
            }
            hasPendingRelease = true
            modifierReleaseGeneration &+= 1
            let generation = modifierReleaseGeneration
            optionHoldTask = scheduler(Self.optionHoldMilliseconds) { [weak self] in
                guard let self, self.modifierReleaseGeneration == generation else { return }
                _ = self.post(
                    KeyboardInjector.leftCommandKeyCode,
                    isDown: false,
                    flags: [.maskAlternate],
                    role: "command"
                )
                self.optionReleaseTask = self.scheduler(Self.optionReleaseMilliseconds) {
                    [weak self] in
                    guard let self, self.modifierReleaseGeneration == generation else { return }
                    _ = self.post(
                        KeyboardInjector.leftOptionKeyCode,
                        isDown: false,
                        flags: [],
                        role: "option"
                    )
                    self.hasPendingRelease = false
                }
            }
            return true
        }

        /// 会话已经结束但系统切换器/窗口层还开着时，用它补一个 Escape。
        @discardableResult
        func dismissWindowPicker() -> Bool {
            isActive = false
            isWindowPickerActive = false
            commandReleasePending = false
            hasPendingRelease = false
            return post(53, isDown: true, flags: [], role: "escape") &&
                post(53, isDown: false, flags: [], role: "escape")
        }

        /// 调度器没有按期执行时的兜底：必须把 ⌘/⌥ 放开，不能把修饰键留在按下状态。
        @discardableResult
        func forceReleaseModifiersIfNeeded() -> Bool {
            guard hasPendingRelease else { return true }
            modifierReleaseGeneration &+= 1
            let commandReleased = post(
                leftCommandKeyCode,
                isDown: false,
                flags: [],
                role: "command"
            )
            let optionReleased = post(
                leftOptionKeyCode,
                isDown: false,
                flags: [],
                role: "option"
            )
            hasPendingRelease = false
            isWindowPickerActive = false
            commandReleasePending = false
            optionHoldTask = nil
            optionReleaseTask = nil
            return commandReleased && optionReleased
        }

        @discardableResult
        func moveSelection(left: Bool) -> Bool {
            guard isActive else { return false }
            if isWindowPickerActive {
                // 窗口层里 ⌘ 已经松开，方向键直接作用在窗口高亮上。
                _ = releaseCommandForWindowPicker()
                let posted = postKeyWithHold(
                    code: left ? 123 : 124,
                    flags: [],
                    role: "selection"
                )
                if posted { pickerHasHighlight = true }
                return posted
            }
            // 已经确认方向键无效的系统（macOS 14/15 真机验证）直接用 Tab 循环；
            // 还没验证过的先发方向键，由监视器核对高亮是否真的移动了。
            if arrowNavigationSupported == false {
                return cycleSelection(backwards: left)
            }
            return postKeyWithHold(
                code: left ? 123 : 124,
                flags: .maskCommand,
                role: "selection"
            )
        }

        /// 用 Tab（⌘Tab / ⌘⇧Tab）在切换器里循环高亮。
        @discardableResult
        func cycleSelection(backwards: Bool) -> Bool {
            guard isActive else { return false }
            let flags: CGEventFlags = backwards ? [.maskCommand, .maskShift] : .maskCommand
            return postKeyWithHold(code: 48, flags: flags, role: "cycle")
        }

        /// 按下与抬起之间保持一小段时间，模拟真实按键。
        private func postKeyWithHold(
            code: CGKeyCode,
            flags: CGEventFlags,
            role: String
        ) -> Bool {
            let pressed = post(code, isDown: true, flags: flags, role: role)
            usleep(Self.syntheticKeyHoldMicroseconds)
            let released = post(code, isDown: false, flags: flags, role: role)
            return pressed && released
        }

        private func postTab() -> Bool {
            postKeyWithHold(code: 48, flags: .maskCommand, role: "tab")
        }
    }

    static let syntheticEventMarker: Int64 = 0x5849_414F
    static let contextualMenuKeyCode: CGKeyCode = 110
    static let functionKeyCode: CGKeyCode = 63
    static let leftCommandKeyCode: CGKeyCode = 55
    static let rightCommandKeyCode: CGKeyCode = 54
    static let leftOptionKeyCode: CGKeyCode = 58
    /// One scroll action moves the conversation by this many lines; the 100ms
    /// repeat interval turns a held D-pad key into a steady scroll.
    static let scrollLineCount: Int32 = 3

    /// Page up / down scroll the recorded or preset region of the frontmost app.
    /// Never falls back to the window centre (decision S6).
    static let defaultScrollEdgePoster: (ScrollEdge) -> ScrollPageOutcome = { edge in
        let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let learned = ScrollRegionTargetStore.shared.target(for: bundleIdentifier)
        return ScrollRegionInjector.scrollToEdge(edge, learnedTarget: learned).outcome
    }

    static let defaultScrollPagePoster: (ScrollPageDirection, ScrollPageStep) -> ScrollPageOutcome = { direction, step in
        let bundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let learned = ScrollRegionTargetStore.shared.target(for: bundleIdentifier)
        return ScrollRegionInjector.scrollPage(
            direction: direction,
            step: step,
            learnedTarget: learned
        ).outcome
    }

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    static func requestAccessibilityAccess() -> Bool {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    static func setFunctionKeyPressed(
        _ isPressed: Bool,
        accessibilityTrusted: () -> Bool = { isAccessibilityTrusted },
        keyStatePoster: KeyStatePoster = postKeyState
    ) -> Bool {
        setVoiceKeyPressed(
            .function,
            isPressed: isPressed,
            accessibilityTrusted: accessibilityTrusted,
            keyStatePoster: keyStatePoster
        )
    }

    @discardableResult
    static func setVoiceKeyPressed(
        _ mode: VoiceKeyMode,
        isPressed: Bool,
        accessibilityTrusted: () -> Bool = { isAccessibilityTrusted },
        keyStatePoster: KeyStatePoster = postKeyState,
        logger: (String) -> Void = AppLogger.shared.write
    ) -> Bool {
        let edge = isPressed ? "down" : "up"
        guard accessibilityTrusted() else {
            if mode == .function {
                logger(
                    "VOICE KEY fn_submit mode=fn edge=\(edge) result=rejected " +
                        "reason=accessibility_denied source=software synthetic=true " +
                        "target_response=unknown"
                )
            }
            return false
        }
        let flags = isPressed ? mode.eventFlags : []
        let submitted = keyStatePoster(
            mode.keyCode,
            isPressed,
            flags
        )
        if mode == .function {
            logger(
                "VOICE KEY fn_submit mode=fn edge=\(edge) " +
                    "result=\(submitted ? "submitted" : "failed") source=software " +
                    "synthetic=true event_flags=\(ShortcutEventSequence.diagnosticFlags(flags)) " +
                    "target_response=unknown"
            )
        }
        return submitted
    }

    static func recordedShortcut(
        keyCode: UInt16, modifiers: [String], deviceModifierFlags: UInt64
    ) -> CustomKeyboardShortcut? {
        guard keyCode <= 127, deviceModifierFlags & ~UInt64(0x207f) == 0 else { return nil }
        var flags = NSEvent.ModifierFlags(rawValue: UInt(deviceModifierFlags))
        for modifier in modifiers {
            switch modifier {
            case "command": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "option": flags.insert(.option)
            case "control": flags.insert(.control)
            case "function": flags.insert(.function)
            default: return nil
            }
        }
        return CustomKeyboardShortcut(keyCode: keyCode, modifierFlags: flags, keyLabel: "")
    }

    @discardableResult
    static func send(
        _ action: ButtonAction,
        shortcut: CustomKeyboardShortcut? = nil,
        mouseMoveDistance: Int? = nil,
        applicationProfile: CustomApplicationProfile? = nil,
        applicationURL: (String) -> URL? = {
            if $0 == PresetApplication.remoteMic.bundleIdentifier {
                return Bundle.main.bundleURL
            }
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        },
        applicationOpener: ApplicationOpener = openApplication,
        frontmostApplication: FrontmostApplicationProvider = {
            NSWorkspace.shared.frontmostApplication.map { ($0.bundleIdentifier ?? "", $0.processIdentifier) }
        },
        customApplicationURL: (CustomApplicationProfile) -> URL? = resolveCustomApplicationURL,
        customApplicationOpener: CustomApplicationOpener = openCustomApplication,
        accessibilityTrusted: () -> Bool = { isAccessibilityTrusted },
        keyPoster: KeyPoster = { postKey(code: $0, flags: $1) },
        keyStatePoster: KeyStatePoster = postKeyState,
        scrollPoster: ScrollPoster = { postScrollWheel(lines: $0) },
        mouseMovePoster: MouseMovePoster = { postMouseMove(direction: $0, distance: $1) },
        scrollPagePoster: (ScrollPageDirection, ScrollPageStep) -> ScrollPageOutcome = defaultScrollPagePoster,
        scrollEdgePoster: (ScrollEdge) -> ScrollPageOutcome = defaultScrollEdgePoster,
        systemKeyPoster: SystemKeyPoster = postSystemKey,
        shortcutEventPoster: (CGEvent) -> Bool = ShortcutEventSequence.post,
        shortcutHardwareFlags: () -> CGEventFlags = { CGEventSource.flagsState(.hidSystemState) },
        logger: (String) -> Void = { AppLogger.shared.write($0) },
        completion: ((Bool) -> Void)? = nil
    ) -> Bool {
        func finish(_ result: Bool) -> Bool {
            completion?(result)
            return result
        }
        guard action != .disabled else { return finish(true) }
        if action.isAppInternal {
            AppLogger.shared.write("INTERNAL ACTION ignored_by_keyboard action=\(action.rawValue)")
            return finish(true)
        }
        if let application = action.presetApplication {
            open(
                application,
                applicationURL: applicationURL,
                applicationOpener: applicationOpener,
                frontmostApplication: frontmostApplication,
                completion: completion
            )
            return true
        }
        if action == .openCustomApplication {
            guard let applicationProfile else {
                AppLogger.shared.write("APP ACTION custom unavailable reason=profile_missing")
                completion?(false)
                return true
            }
            open(
                applicationProfile,
                applicationURL: customApplicationURL,
                applicationOpener: customApplicationOpener,
                frontmostApplication: frontmostApplication,
                completion: completion
            )
            return true
        }
        if action == .customShortcut, shortcut == nil {
            AppLogger.shared.write("SHORTCUT ACTION ignored reason=not_configured")
            return finish(true)
        }
        if action == .customShortcut, let shortcut, let modifier = shortcut.standaloneModifier {
            let prefix = "SHORTCUT ACTION operation_id=\(UUID().uuidString)"
            let started = ProcessInfo.processInfo.systemUptime
            logger("\(prefix) phase=requested standalone=true")
            guard accessibilityTrusted() else {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                logger(
                    "\(prefix) phase=completed result=rejected reason=accessibility_denied " +
                        "standalone=true elapsed_ms=\(elapsed) user_visible_result=unknown"
                )
                return finish(false)
            }

            let eventFlags = shortcut.cgEventFlags.union(modifier.deviceFlag)
            let pressed = keyStatePoster(CGKeyCode(shortcut.keyCode), true, eventFlags)
            // Even a failed press may have reached the system; always attempt its release.
            let released = keyStatePoster(CGKeyCode(shortcut.keyCode), false, [])
            let submitted = pressed && released
            let result = submitted ? "submitted" : "failed"
            let reason = !pressed ? "press_not_submitted" : !released ? "release_not_submitted" : "none"
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            logger(
                "\(prefix) phase=completed result=\(result) reason=\(reason) standalone=true " +
                    "press_submitted=\(pressed) release_submitted=\(released) " +
                    "elapsed_ms=\(elapsed) user_visible_result=unknown"
            )
            return finish(submitted)
        }
        guard accessibilityTrusted() else { return finish(false) }

        switch action {
        case .disabled:
            return finish(true)
        case .escape:
            keyPoster(53, [])
        case .returnKey:
            keyPoster(36, [])
        case .commandReturn:
            keyPoster(36, .maskCommand)
        case .shiftReturn:
            keyPoster(36, .maskShift)
        case .commandCopy:
            keyPoster(8, .maskCommand)
        case .commandPaste:
            keyPoster(9, .maskCommand)
        case .commandClose:
            keyPoster(13, .maskCommand)
        case .commandQuit:
            keyPoster(12, .maskCommand)
        case .commandCut:
            keyPoster(7, .maskCommand)
        case .commandSelectAll:
            keyPoster(0, .maskCommand)
        case .commandUndo:
            keyPoster(6, .maskCommand)
        case .commandRedo:
            keyPoster(6, [.maskCommand, .maskShift])
        case .commandFind:
            keyPoster(3, .maskCommand)
        case .commandSave:
            keyPoster(1, .maskCommand)
        case .commandDelete:
            keyPoster(51, .maskCommand)
        case .commandMinimize:
            keyPoster(46, .maskCommand)
        case .toggleFullScreen:
            keyPoster(3, [.maskControl, .maskCommand])
        case .commandNewTab:
            keyPoster(17, .maskCommand)
        case .commandPreviousTab:
            keyPoster(33, [.maskShift, .maskCommand])
        case .commandNextTab:
            keyPoster(30, [.maskShift, .maskCommand])
        case .commandNextWindow:
            keyPoster(50, .maskCommand)
        case .commandHide:
            keyPoster(4, .maskCommand)
        case .commandNew:
            keyPoster(45, .maskCommand)
        case .arrowUp:
            keyPoster(126, [])
        case .arrowDown:
            keyPoster(125, [])
        case .arrowLeft:
            keyPoster(123, [])
        case .arrowRight:
            keyPoster(124, [])
        case .mouseMoveUp:
            return finish(mouseMovePoster(.up, mouseMoveDistance ?? ConfiguredButtonAction.defaultMouseMoveDistance))
        case .mouseMoveDown:
            return finish(mouseMovePoster(.down, mouseMoveDistance ?? ConfiguredButtonAction.defaultMouseMoveDistance))
        case .mouseMoveLeft:
            return finish(mouseMovePoster(.left, mouseMoveDistance ?? ConfiguredButtonAction.defaultMouseMoveDistance))
        case .mouseMoveRight:
            return finish(mouseMovePoster(.right, mouseMoveDistance ?? ConfiguredButtonAction.defaultMouseMoveDistance))
        case .scrollUp:
            scrollPoster(scrollLineCount)
        case .scrollDown:
            scrollPoster(-scrollLineCount)
        case .pageUp:
            return finish(scrollPagePoster(.up, .full).wasHandled)
        case .pageDown:
            return finish(scrollPagePoster(.down, .full).wasHandled)
        case .pageUpHalf:
            return finish(scrollPagePoster(.up, .half).wasHandled)
        case .pageDownHalf:
            return finish(scrollPagePoster(.down, .half).wasHandled)
        case .scrollToTop:
            return finish(scrollEdgePoster(.top).wasHandled)
        case .scrollToBottom:
            return finish(scrollEdgePoster(.bottom).wasHandled)
        case .deleteBackward:
            keyPoster(51, [])
        case .showDesktop:
            keyPoster(103, .maskSecondaryFn)
        case .contextMenu:
            keyPoster(contextualMenuKeyCode, [])
        case .appSwitcher:
            keyPoster(48, .maskCommand)
        case .missionControl:
            return finish(postSymbolicHotKey(
                126,
                modifiers: [controlModifier],
                keyFlags: [.maskSecondaryFn, .maskNumericPad],
                keyStatePoster: keyStatePoster
            ))
        case .applicationWindows:
            return finish(postSymbolicHotKey(
                125,
                modifiers: [controlModifier],
                keyFlags: [.maskSecondaryFn, .maskNumericPad],
                keyStatePoster: keyStatePoster
            ))
        case .spaceLeft:
            return finish(postSymbolicHotKey(
                123,
                modifiers: [controlModifier],
                keyFlags: [.maskSecondaryFn, .maskNumericPad],
                keyStatePoster: keyStatePoster
            ))
        case .spaceRight:
            return finish(postSymbolicHotKey(
                124,
                modifiers: [controlModifier],
                keyFlags: [.maskSecondaryFn, .maskNumericPad],
                keyStatePoster: keyStatePoster
            ))
        case .lockScreen:
            // ⌃⌘Q：真实按键顺序是先 Control 再 Command，收尾逆序抬起。
            return finish(postSymbolicHotKey(
                12,
                modifiers: [controlModifier, commandModifier],
                keyStatePoster: keyStatePoster
            ))
        case .screenshot:
            // ⌘⇧3：系统截屏快捷键，需要系统侧该项处于启用状态。
            return finish(postSymbolicHotKey(
                20,
                modifiers: [commandModifier, shiftModifier],
                keyStatePoster: keyStatePoster
            ))
        case .volumeUp:
            postSystemKey(type: 0)
        case .volumeDown:
            postSystemKey(type: 1)
        case .volumeMute:
            postSystemKey(type: 7)
        case .playPause:
            systemKeyPoster(16)
        case .previousCommandLeft:
            systemKeyPoster(18)
        case .nextCommandRight:
            systemKeyPoster(17)
        case .combinationAction:
            return finish(false) // The host action-library adapter owns execution.
        case .customShortcut:
            if let shortcut {
                let eventFlags = shortcut.cgEventFlags
                return finish(ShortcutEventSequence.send(
                    keyCode: CGKeyCode(shortcut.keyCode),
                    modifiers: eventFlags,
                    hardwareFlags: shortcutHardwareFlags,
                    eventPoster: shortcutEventPoster
                ))
            }
        case .openCustomApplication:
            break
        case .toggleLongRecording, .openCommonPhrases:
            break
        case .openRemoteMic, .openCodex, .openWorkBuddy, .openClaude, .openCmux, .openWeChat, .openCursor, .openXcode,
             .openSlack, .openWeCom, .openNeteaseMusic, .openChrome, .openSafari, .openZed, .openDimAgent:
            break
        }
        return finish(true)
    }

    private static func open(
        _ application: PresetApplication,
        applicationURL: (String) -> URL?,
        applicationOpener: ApplicationOpener,
        frontmostApplication: FrontmostApplicationProvider,
        completion: ((Bool) -> Void)? = nil
    ) {
        guard let url = applicationURL(application.bundleIdentifier) else {
            AppLogger.shared.write("APP ACTION unavailable bundle=\(application.bundleIdentifier)")
            completion?(false)
            return
        }
        // Reopening SayAll shows its settings window even when it already owns the menu bar.
        if application != .remoteMic,
           let frontmost = frontmostApplication(),
           frontmost.bundleIdentifier == application.bundleIdentifier {
            AppLogger.shared.write("APP ACTION skipped bundle=\(application.bundleIdentifier) reason=already_frontmost")
            completion?(true)
            return
        }

        applicationOpener(url, application) { _, error in
            if let error {
                AppLogger.shared.write(
                    "APP ACTION failed bundle=\(application.bundleIdentifier) " +
                        AppLogger.errorFields(error)
                )
                completion?(false)
            } else {
                AppLogger.shared.write("APP ACTION opened bundle=\(application.bundleIdentifier)")
                completion?(true)
            }
        }
    }

    private static func openApplication(
        at url: URL,
        application: PresetApplication,
        completion: @escaping (pid_t?, Error?) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
            completion(runningApplication?.processIdentifier, error)
        }
    }

    private static func open(
        _ application: CustomApplicationProfile,
        applicationURL: (CustomApplicationProfile) -> URL?,
        applicationOpener: CustomApplicationOpener,
        frontmostApplication: FrontmostApplicationProvider,
        completion: ((Bool) -> Void)? = nil
    ) {
        let resolvedURL = applicationURL(application)
        guard CustomApplicationLaunchPlan.resolve(profile: application, applicationURL: resolvedURL) == .open,
              let url = resolvedURL
        else {
            AppLogger.shared.write(
                "APP ACTION unavailable app_scope=custom custom=true"
            )
            completion?(false)
            return
        }
        if let frontmost = frontmostApplication(), frontmost.bundleIdentifier == application.bundleIdentifier {
            AppLogger.shared.write(
                "APP ACTION skipped app_scope=custom reason=already_frontmost custom=true"
            )
            completion?(true)
            return
        }

        applicationOpener(url, application) { _, error in
            if let error {
                AppLogger.shared.write(
                    "APP ACTION failed app_scope=custom custom=true " +
                        AppLogger.errorFields(error)
                )
                completion?(false)
                return
            }
            AppLogger.shared.write(
                "APP ACTION opened app_scope=custom custom=true"
            )
            completion?(true)
        }
    }

    private static func resolveCustomApplicationURL(
        _ application: CustomApplicationProfile
    ) -> URL? {
        let savedURL = URL(fileURLWithPath: application.applicationPath)
        if Bundle(url: savedURL)?.bundleIdentifier == application.bundleIdentifier {
            return savedURL
        }
        return NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: application.bundleIdentifier
        )
    }

    private static func openCustomApplication(
        at url: URL,
        application: CustomApplicationProfile,
        completion: @escaping (pid_t?, Error?) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { runningApplication, error in
            completion(runningApplication?.processIdentifier, error)
        }
    }

    static func prepareCommonPhraseUnavailableTarget(processIdentifier: pid_t) -> Bool {
        // 本回退是微信专用：其他 App 的 AX 校验仍然照常把守（敏感输入框、
        // 前台变化等拒绝语义不受影响）。
        guard NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier == "com.tencent.xinWeChat"
        else { return false }
        // 微信只有输入框聚焦后才通过 AX 暴露焦点元素（打字后可读，仅点击聚焦
        // 时不可读），所以这里的 noValue 不能作为“光标不在输入框”的判据。
        // 粘贴本身是安全的：⌘V 不导航、不破坏内容，聚焦时精确落在光标/选区，
        // 未聚焦时静默无操作。选区保护由私有包在插入前不再写 AX 焦点来保证。
        // 这里直接放行粘贴。
        return true
    }

    private static func axAttribute(_ element: AXUIElement, attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func axString(_ element: AXUIElement, attribute: String) -> String {
        axAttribute(element, attribute: attribute) as? String ?? ""
    }

    private static func axBool(_ element: AXUIElement, attribute: String) -> Bool? {
        axAttribute(element, attribute: attribute) as? Bool
    }

    private static func axElements(_ element: AXUIElement, attribute: String) -> [AXUIElement] {
        guard let values = axAttribute(element, attribute: attribute) as? [CFTypeRef] else { return [] }
        return values.compactMap { value in
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
    }

    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        guard let positionValue = axAttribute(element, attribute: kAXPositionAttribute),
              let sizeValue = axAttribute(element, attribute: kAXSizeAttribute),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }

        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    /// 参与符号快捷键的修饰键：键码 + 它对应的 CGEventFlags 位。
    private struct SymbolicModifier {
        let keyCode: CGKeyCode
        let flag: CGEventFlags
    }

    private static let controlModifier = SymbolicModifier(keyCode: 59, flag: .maskControl)
    private static let commandModifier = SymbolicModifier(keyCode: 55, flag: .maskCommand)
    private static let shiftModifier = SymbolicModifier(keyCode: 56, flag: .maskShift)

    /// 投递 WindowServer 符号快捷键（调度中心、切换桌面、锁屏、系统截屏等）。
    ///
    /// 这类快捷键匹配的是**真实按键流里的修饰键状态**，不是事件自带的 `flags`。
    /// 只发「目标键 down/up + flags」会被静默丢弃：动作执行了、事件也投递了，
    /// 系统毫无反应。macOS 27.0.1 (26A434) 实测确认。
    ///
    /// 因此这里按真实键入顺序先按下修饰键，再按目标键，最后逆序抬起；
    /// 两次 12ms 停顿让 WindowServer 的修饰键状态机落地，不加会偶发丢动作。
    ///
    /// - Parameter keyFlags: 目标键自身固有的标志位。方向键在真实键盘上恒带
    ///   `SecondaryFn | NumericPad`（见 `MACOS_FUNCTION_LAYER.md`），普通字母键不需要。
    private static func postSymbolicHotKey(
        _ key: CGKeyCode,
        modifiers: [SymbolicModifier],
        keyFlags: CGEventFlags = [],
        keyStatePoster: KeyStatePoster
    ) -> Bool {
        var active: CGEventFlags = []
        for modifier in modifiers {
            active.insert(modifier.flag)
            _ = keyStatePoster(modifier.keyCode, true, active)
        }
        usleep(12_000)
        let effective = active.union(keyFlags)
        _ = keyStatePoster(key, true, effective)
        _ = keyStatePoster(key, false, effective)
        usleep(12_000)
        for modifier in modifiers.reversed() {
            active.remove(modifier.flag)
            _ = keyStatePoster(modifier.keyCode, false, active)
        }
        return true
    }

    static func postMouseMoved(to point: CGPoint) -> Bool {
        guard isAccessibilityTrusted,
              let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(
                  mouseEventSource: source,
                  mouseType: .mouseMoved,
                  mouseCursorPosition: point,
                  mouseButton: .left
              )
        else { return false }
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
        return true
    }

    /// 在当前光标位置发送一次左键单击，不移动光标。
    static func postLeftClick() -> Bool {
        guard isAccessibilityTrusted,
              let source = CGEventSource(stateID: .hidSystemState),
              let point = CGEvent(source: nil)?.location,
              let down = CGEvent(
                  mouseEventSource: source,
                  mouseType: .leftMouseDown,
                  mouseCursorPosition: point,
                  mouseButton: .left
              ),
              let up = CGEvent(
                  mouseEventSource: source,
                  mouseType: .leftMouseUp,
                  mouseCursorPosition: point,
                  mouseButton: .left
              )
        else { return false }
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static func postMouseMove(direction: MouseMoveDirection, distance: Int) -> Bool {
        let started = ProcessInfo.processInfo.systemUptime
        guard let origin = CGEvent(source: nil)?.location else {
            AppLogger.shared.write(
                "MOUSE MOVE phase=completed result=failed reason=cursor_unavailable " +
                    "direction=\(direction.rawValue) target_result=unknown"
            )
            return false
        }
        let amount = min(
            max(distance, ConfiguredButtonAction.mouseMoveDistanceRange.lowerBound),
            ConfiguredButtonAction.mouseMoveDistanceRange.upperBound
        )
        let delta: CGPoint = switch direction {
        case .up: CGPoint(x: 0, y: -amount)
        case .down: CGPoint(x: 0, y: amount)
        case .left: CGPoint(x: -amount, y: 0)
        case .right: CGPoint(x: amount, y: 0)
        }
        let target = MousePointerMotionEngine.clamped(
            CGPoint(x: origin.x + delta.x, y: origin.y + delta.y),
            to: MousePointerMotionEngine.activeDisplayBounds()
        )
        let submitted = postMouseMoved(to: target)
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1_000)
        AppLogger.shared.write(
            "MOUSE MOVE phase=completed result=\(submitted ? "submitted" : "failed") " +
                "reason=\(submitted ? "none" : "event_create_failed") direction=\(direction.rawValue) " +
                "distance=\(amount) elapsed_ms=\(elapsed) target_result=unknown"
        )
        return submitted
    }

    private static func postKey(code: CGKeyCode, flags: CGEventFlags = []) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    static func postKeyState(
        code: CGKeyCode,
        isDown: Bool,
        flags: CGEventFlags
    ) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: isDown)
        else { return false }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
        return true
    }

    /// Scroll events are delivered to the window under the event location, not
    /// to the focused application, so a remote press must aim at the frontmost
    /// window instead of wherever the mouse happens to rest.
    static func scrollTargetLocation(
        windowFrame: CGRect?,
        mouseLocation: CGPoint
    ) -> CGPoint {
        guard let windowFrame,
              windowFrame.width > 0,
              windowFrame.height > 0
        else { return mouseLocation }
        return CGPoint(x: windowFrame.midX, y: windowFrame.midY)
    }

    /// Picks the largest ordinary window of the given process from a
    /// `CGWindowListCopyWindowInfo` snapshot.
    static func frontmostWindowFrame(
        windowInfo: [[String: Any]],
        processIdentifier: pid_t
    ) -> CGRect? {
        windowInfo
            .filter { entry in
                guard let owner = entry[kCGWindowOwnerPID as String] as? NSNumber,
                      owner.int32Value == processIdentifier,
                      let layer = entry[kCGWindowLayer as String] as? NSNumber,
                      layer.intValue == 0
                else { return false }
                return true
            }
            .compactMap { entry -> CGRect? in
                guard let bounds = entry[kCGWindowBounds as String] as? NSDictionary else {
                    return nil
                }
                return CGRect(dictionaryRepresentation: bounds as CFDictionary)
            }
            .filter { $0.width > 0 && $0.height > 0 }
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    /// 目标 App 的标准窗口数（含最小化窗口），按辅助功能 subrole 过滤。
    /// CGWindowList 会把菜单栏阴影、1×1 辅助窗口也算进来，不能用来数窗口。
    static func standardWindowCount(processIdentifier: pid_t) -> Int? {
        guard isAccessibilityTrusted else { return nil }
        let element = AXUIElementCreateApplication(processIdentifier)
        return axElements(element, attribute: kAXWindowsAttribute).filter {
            axString($0, attribute: kAXSubroleAttribute) == kAXStandardWindowSubrole as String
        }.count
    }

    static func ordinaryWindowCount(
        windowInfo: [[String: Any]],
        processIdentifier: pid_t
    ) -> Int {
        windowInfo.reduce(into: 0) { count, entry in
            guard let owner = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  owner.int32Value == processIdentifier,
                  let layer = entry[kCGWindowLayer as String] as? NSNumber,
                  layer.intValue == 0,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width > 0,
                  frame.height > 0
            else { return }
            count += 1
        }
    }

    enum MinimizedWindowRestoreResult: String, Equatable {
        case restored
        case skippedNotFrontmost
        case skippedVisibleWindow
        case noMinimizedWindow
        case restoreFailed
        case notTrusted
    }

    /// 系统 ⌘Tab 只切换 App：目标 App 的窗口全部最小化时，切过去只有菜单栏。
    /// 确认后如果前台已是目标 App 却没有可见窗口，就把它的一个最小化窗口拉起来。
    static func restoreMinimizedWindowIfNeeded(
        frontmostBundleIdentifier: String?,
        originBundleIdentifier: String?
    ) -> MinimizedWindowRestoreResult {
        guard let frontmostBundleIdentifier,
              frontmostBundleIdentifier != originBundleIdentifier
        else { return .skippedNotFrontmost }
        guard isAccessibilityTrusted else { return .notTrusted }
        let visibility = applicationVisibilitySnapshot(
            bundleIdentifier: frontmostBundleIdentifier
        )
        if visibility.onscreenWindowCount.map({ $0 > 0 }) == true {
            return .skippedVisibleWindow
        }
        guard let application = NSRunningApplication.runningApplications(
            withBundleIdentifier: frontmostBundleIdentifier
        ).first(where: { !$0.isTerminated }) else {
            return .noMinimizedWindow
        }
        let applicationElement = AXUIElementCreateApplication(application.processIdentifier)
        let windows = axElements(applicationElement, attribute: kAXWindowsAttribute)
        guard let target = windows.first(where: {
            axBool($0, attribute: kAXMinimizedAttribute) == true
        }) else { return .noMinimizedWindow }

        AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(target, kAXRaiseAction as CFString)
        application.activate(options: [])
        return axBool(target, attribute: kAXMinimizedAttribute) == false ? .restored : .restoreFailed
    }

    /// 切换器 HUD 的当前高亮项由 Dock 通过辅助功能暴露（`AXSelectedChildren`）。
    /// 一旦进入窗口选择层，这个列表就会消失，所以必须在进入前读取。
    struct AppSwitcherSelection {
        let processIdentifier: pid_t
        let bundleIdentifier: String?
    }

    /// 切换器里选中的 App。同名实例（两个 Chrome）时优先非活跃的那个：
    /// 用户在切换器里选的几乎总是“另一个”App，而不是当前活跃的实例。
    /// 切换器 HUD 的三种状态：可见 / 已消失 / 读不到。
    /// 读不到与“消失”必须区分开：辅助功能读取偶发失败时不能当成 HUD 关闭。
    enum AppSwitcherHudState: Equatable {
        case visible(selectedBundleIdentifier: String?)
        case absent
        case unreadable

        var logLabel: String {
            switch self {
            case .visible(let bundleIdentifier):
                return "visible:\(bundleIdentifier ?? "-")"
            case .absent:
                return "absent"
            case .unreadable:
                return "unreadable"
            }
        }
    }

    private static func appSwitcherHudSelection()
    -> (state: AppSwitcherHudState, application: NSRunningApplication?) {
        guard isAccessibilityTrusted,
              let dock = NSRunningApplication.runningApplications(
                  withBundleIdentifier: "com.apple.dock"
              ).first
        else { return (.unreadable, nil) }
        let dockElement = AXUIElementCreateApplication(dock.processIdentifier)
        guard let elements = axAttribute(
            dockElement,
            attribute: kAXChildrenAttribute
        ) as? [AXUIElement] else { return (.unreadable, nil) }
        guard let list = elements.first(where: {
            axString($0, attribute: kAXSubroleAttribute) == "AXProcessSwitcherList"
        }) else { return (.absent, nil) }
        guard let selected = axElements(
            list,
            attribute: kAXSelectedChildrenAttribute
        ).first else { return (.visible(selectedBundleIdentifier: nil), nil) }
        let title = axString(selected, attribute: kAXTitleAttribute)
        guard !title.isEmpty else { return (.visible(selectedBundleIdentifier: nil), nil) }
        let candidates = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy == .regular && $0.localizedName == title
        }
        // 同名多实例时优先非活跃的那个：切换器里选中的通常不是当前 App。
        let match = candidates.first(where: { !$0.isActive }) ?? candidates.first
        return (.visible(selectedBundleIdentifier: match?.bundleIdentifier), match)
    }

    /// 切换器里当前高亮的 App 标题（原始标题，不解析成进程）。
    /// 用来判断方向键是否真的移动了高亮。
    static func appSwitcherHighlightedTitle() -> String? {
        guard isAccessibilityTrusted,
              let dock = NSRunningApplication.runningApplications(
                  withBundleIdentifier: "com.apple.dock"
              ).first
        else { return nil }
        let dockElement = AXUIElementCreateApplication(dock.processIdentifier)
        guard let elements = axAttribute(
            dockElement,
            attribute: kAXChildrenAttribute
        ) as? [AXUIElement] else { return nil }
        guard let list = elements.first(where: {
            axString($0, attribute: kAXSubroleAttribute) == "AXProcessSwitcherList"
        }) else { return nil }
        guard let selected = axElements(
            list,
            attribute: kAXSelectedChildrenAttribute
        ).first else { return nil }
        let title = axString(selected, attribute: kAXTitleAttribute)
        return title.isEmpty ? nil : title
    }

    /// 切换器 HUD 是否还开着。用来判断会话是否还需要保持 ⌘ 按住。
    static func appSwitcherHudState() -> AppSwitcherHudState {
        appSwitcherHudSelection().state
    }

    static func appSwitcherSelectedApplication() -> AppSwitcherSelection? {
        let selection = appSwitcherHudSelection()
        guard let match = selection.application else { return nil }
        return AppSwitcherSelection(
            processIdentifier: match.processIdentifier,
            bundleIdentifier: match.bundleIdentifier
        )
    }

    /// 把目标 App 带到前台。窗口已经由 Return 打开时，只需要激活 App 本身，
    /// 不要 raise 具体窗口，避免换掉用户选中的窗口。
    static func activateApplication(processIdentifier: pid_t) -> Bool {
        guard let application = NSRunningApplication(processIdentifier: processIdentifier),
              !application.isTerminated
        else { return false }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier {
            return true
        }
        AXUIElementSetAttributeValue(
            AXUIElementCreateApplication(processIdentifier),
            kAXFrontmostAttribute as CFString,
            kCFBooleanTrue
        )
        _ = application.activate(options: [.activateAllWindows])
        // 双实例时 LaunchServices 会把“有可见窗口的那个实例”带上来，
        // 前台 bundle 已经一致时跳过。
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            != application.bundleIdentifier,
           let url = application.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        return true
    }

    /// 单窗口场景：窗口层里的高亮不稳定，直接恢复那个唯一窗口并置前。
    /// 按进程操作，双实例 App（两个 Chrome）也能落到正确的实例上。
    static func restoreSingleWindow(processIdentifier: pid_t) -> Bool {
        guard isAccessibilityTrusted,
              let application = NSRunningApplication(processIdentifier: processIdentifier),
              !application.isTerminated
        else { return false }
        let element = AXUIElementCreateApplication(application.processIdentifier)
        let windows = axElements(element, attribute: kAXWindowsAttribute)
        guard let window = windows.first else { return false }
        if axBool(window, attribute: kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(
                window,
                kAXMinimizedAttribute as CFString,
                kCFBooleanFalse
            )
        }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = application.activate(options: [.activateAllWindows])
        // LaunchServices 按 bundle 激活：同名双实例时会带上“有可见窗口的那个实例”，
        // 正好符合用户直觉；前台 bundle 已经一致时跳过，避免多一次激活。
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            != application.bundleIdentifier,
           let url = application.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        return true
    }

    static func applicationVisibilitySnapshot(
        bundleIdentifier: String
    ) -> ApplicationVisibilitySnapshot {
        let applications = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        )
        guard let application = applications.first(where: { $0.isActive && !$0.isTerminated })
            ?? applications.first(where: { !$0.isTerminated })
        else {
            return ApplicationVisibilitySnapshot(
                bundleIdentifier: bundleIdentifier,
                processActive: false,
                processHidden: false,
                processTerminated: true,
                activationPolicy: "unknown",
                ordinaryWindowCount: 0,
                onscreenWindowCount: 0
            )
        }

        let allWindows = CGWindowListCopyWindowInfo(
            [.optionAll, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]]
        let onscreenWindows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]]
        let activationPolicy: String = switch application.activationPolicy {
        case .regular: "regular"
        case .accessory: "accessory"
        case .prohibited: "prohibited"
        @unknown default: "unknown"
        }
        return ApplicationVisibilitySnapshot(
            bundleIdentifier: bundleIdentifier,
            processActive: application.isActive,
            processHidden: application.isHidden,
            processTerminated: application.isTerminated,
            activationPolicy: activationPolicy,
            ordinaryWindowCount: allWindows.map {
                ordinaryWindowCount(
                    windowInfo: $0,
                    processIdentifier: application.processIdentifier
                )
            },
            onscreenWindowCount: onscreenWindows.map {
                ordinaryWindowCount(
                    windowInfo: $0,
                    processIdentifier: application.processIdentifier
                )
            }
        )
    }

    private static func frontmostWindowFrame() -> CGRect? {
        guard let processIdentifier = NSWorkspace.shared
            .frontmostApplication?
            .processIdentifier
        else { return nil }
        let application = AXUIElementCreateApplication(processIdentifier)
        if let window = axAttribute(application, attribute: kAXFocusedWindowAttribute),
           CFGetTypeID(window) == AXUIElementGetTypeID(),
           let frame = axFrame(window as! AXUIElement),
           frame.width > 0,
           frame.height > 0 {
            return frame
        }
        guard let windowInfo = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }
        return frontmostWindowFrame(
            windowInfo: windowInfo,
            processIdentifier: processIdentifier
        )
    }

    private static func currentMouseLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Positive `lines` scrolls the content toward the beginning of the
    /// conversation, so the up key shows earlier messages.
    private static func postScrollWheel(lines: Int32) {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let event = CGEvent(
                  scrollWheelEvent2Source: source,
                  units: .line,
                  wheelCount: 1,
                  wheel1: lines,
                  wheel2: 0,
                  wheel3: 0
              )
        else { return }
        event.location = scrollTargetLocation(
            windowFrame: frontmostWindowFrame(),
            mouseLocation: currentMouseLocation()
        )
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        event.post(tap: .cghidEventTap)
    }

    private static func postSystemKey(type: Int32) {
        submitSystemKey(type: type)
    }

    @discardableResult
    static func submitSystemKey(
        type: Int32,
        eventPoster: (CGEvent) -> Bool = ShortcutEventSequence.post,
        logger: (String) -> Void = AppLogger.shared.write
    ) -> Bool {
        let operationID = UUID().uuidString
        let kind: String?
        switch type {
        case 16: kind = "play_pause"
        case 17: kind = "next_track"
        case 18: kind = "previous_track"
        default: kind = nil
        }
        // Keep volume repeats on their existing path without extra media logs.
        func log(_ message: String) {
            if kind != nil { logger(message) }
        }
        let prefix = "SYSTEM MEDIA operation_id=\(operationID) action=\(kind ?? "other") " +
            "target=system_media_dispatch"
        log("\(prefix) phase=requested post_tap=hid user_visible_result=unknown")
        var submitted = 0
        var reason = "none"
        for (index, isDown) in [true, false].enumerated() {
            let edge = isDown ? "down" : "up"
            let keyState = isDown ? 0xA : 0xB
            let data1 = Int((type << 16) | Int32(keyState << 8))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1
            ), let cgEvent = event.cgEvent else {
                reason = "construction_failed"
                log("\(prefix) phase=event_submission event_index=\(index + 1) edge=\(edge) result=construction_failed")
                continue
            }
            cgEvent.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            if let kind {
                ShortcutSessionObservation.shared.register(cgEvent, operationID: operationID,
                    eventIndex: index + 1, primaryKind: "system_\(kind)")
            }
            let accepted = eventPoster(cgEvent)
            if accepted { submitted += 1 }
            else {
                reason = "post_failed"
                if kind != nil { ShortcutSessionObservation.shared.discard(operationID: operationID, eventIndex: index + 1) }
            }
            log("\(prefix) phase=event_submission event_index=\(index + 1) edge=\(edge) " +
                "event_timestamp_ns=\(cgEvent.timestamp) result=\(accepted ? "submitted" : "failed")")
        }
        let succeeded = submitted == 2
        log("\(prefix) phase=completed result=\(succeeded ? "submitted" : "failed") reason=\(reason) " +
            "submitted_events=\(submitted) user_visible_result=unknown")
        return succeeded
    }

}
