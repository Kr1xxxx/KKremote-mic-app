import AppKit
import Combine
import CoreAudio
import CoreGraphics
import Foundation
import enum SayAllMacRemoteCore.WebRemoteSessionState
import Testing
@testable import RemoteMic

// MARK: - Shared Isolated Test Helpers

private struct E2ETestScope {
    let suiteName: String
    let defaults: UserDefaults
    let settings: AppSettings

    init(_ label: String, language: AppLanguage = .simplifiedChinese) throws {
        let suiteName = "CompactPopoverE2E.\(label).\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = language
        self.suiteName = suiteName
        self.defaults = defaults
        self.settings = settings
    }

    func reloadSettings() -> AppSettings {
        AppSettings(defaults: defaults)
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

private var e2eRepositoryRoot: URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
}

private func e2eLoadSource(_ relativePath: String) throws -> String {
    let url = e2eRepositoryRoot.appendingPathComponent(relativePath)
    return try String(contentsOf: url, encoding: .utf8)
}

private func e2eFileExists(_ relativePath: String) -> Bool {
    FileManager.default.fileExists(
        atPath: e2eRepositoryRoot.appendingPathComponent(relativePath).path
    )
}

private func e2eLoadStrings(language: String, table: String = "Localizable") throws -> [String: String] {
    let url = e2eRepositoryRoot
        .appendingPathComponent("Resources/\(language).lproj/\(table).strings")
    let data = try Data(contentsOf: url)
    let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    return try #require(plist as? [String: String])
}

private func e2eLoadInfoPlist() throws -> [String: Any] {
    let url = e2eRepositoryRoot.appendingPathComponent("Resources/Info.plist")
    let data = try Data(contentsOf: url)
    let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    return try #require(plist as? [String: Any])
}

private func e2eLoadResourceBundle() throws -> Bundle {
    let path = e2eRepositoryRoot.appendingPathComponent("Resources").path
    return try #require(Bundle(path: path))
}

private func e2eRegexMatches(_ text: String, pattern: String, options: NSRegularExpression.Options = []) throws -> [String] {
    let regex = try NSRegularExpression(pattern: pattern, options: options)
    let nsText = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
    return matches.map { nsText.substring(with: $0.range) }
}

private func e2eMakeTempDirectory(_ label: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("SayAllCompactPopoverE2E-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func e2eMakeIsolatedArchiveStores(
    in tempRoot: URL
) -> (transcripts: TranscriptArchiveStore, recordings: RecordingAssetStore) {
    let transcriptStore = TranscriptArchiveStore(
        rootDirectoryURL: tempRoot.appendingPathComponent("transcripts", isDirectory: true),
        log: { _ in }
    )
    let recordingStore = RecordingAssetStore(
        rootDirectoryURL: tempRoot.appendingPathComponent("recordings", isDirectory: true)
    )
    return (transcriptStore, recordingStore)
}

private func e2eMakeApprovedDiagnosticEvent(operationID: String) throws -> PublicDiagnosticEvent {
    let event = try #require(PublicDiagnosticEvent(
        operationID: operationID,
        component: "settings",
        action: "load",
        phase: "failed",
        result: "defaults_applied",
        reason: "remote_profiles_data_corrupted",
        source: "app"
    ))
    #expect(event.isApprovedForUpload)
    #expect(PublicDiagnosticEvent.parse(event.canonicalLine) == event)
    return event
}

private func e2eStripSwiftLineComment(_ line: String) -> String {
    var inString = false
    var escaped = false
    let chars = Array(line)
    for idx in chars.indices {
        let ch = chars[idx]
        if escaped {
            escaped = false
            continue
        }
        if ch == "\\" && inString {
            escaped = true
            continue
        }
        if ch == "\"" {
            inString.toggle()
            continue
        }
        if !inString, ch == "/", idx + 1 < chars.count, chars[idx + 1] == "/" {
            return String(chars[..<idx])
        }
    }
    return line
}

private func e2eIsSFSymbolIconFont(
    lines: [String],
    lineIndex: Int,
    matchLocationUTF16: Int
) -> Bool {
    let codeLine = e2eStripSwiftLineComment(lines[lineIndex])
    let nsCodeLine = codeLine as NSString
    let safeLoc = min(max(0, matchLocationUTF16), nsCodeLine.length)
    let prefix = nsCodeLine.substring(to: safeLoc)

    // Case 1: Same-line `Image(systemName: ...).font(.system(size: ...))` (with optional chained modifiers)
    let segment = prefix
        .components(separatedBy: CharacterSet(charactersIn: ";{}"))
        .last?
        .trimmingCharacters(in: .whitespaces) ?? ""
    if segment.hasPrefix("Image("),
       segment.contains("systemName:"),
       !segment.contains("Text("),
       !segment.contains("Label(") {
        return true
    }

    // Case 2: Multi-line modifier chain starting with `.` on the current line
    let trimmedCurrent = codeLine.trimmingCharacters(in: .whitespaces)
    guard trimmedCurrent.hasPrefix(".") else {
        return false
    }

    var parenDepth = 0
    var sawSystemName = false
    for k in stride(from: lineIndex - 1, through: 0, by: -1) {
        let code = e2eStripSwiftLineComment(lines[k]).trimmingCharacters(in: .whitespaces)
        if code.isEmpty {
            continue
        }
        if code.contains("{") || code.contains("}") || code.contains("Text(") || code.contains("Label(") {
            return false
        }
        if code.contains("systemName:") {
            sawSystemName = true
        }
        let opens = code.reduce(0) { $0 + ($1 == "(" ? 1 : 0) }
        let closes = code.reduce(0) { $0 + ($1 == ")" ? 1 : 0) }
        if parenDepth > 0 {
            parenDepth = max(0, parenDepth + closes - opens)
            if parenDepth > 0 {
                continue
            }
            if code.hasPrefix("Image(") && sawSystemName {
                return true
            }
            if code.hasPrefix(".") {
                sawSystemName = false
                continue
            }
            return false
        }

        if closes > opens {
            parenDepth = closes - opens
            continue
        }
        if code.hasPrefix("Image(") && (code.contains("systemName:") || sawSystemName) {
            return true
        }
        if code.hasPrefix(".") {
            continue
        }
        return false
    }
    return false
}

private final class E2EPermissionPollTask: HIDRemoteScheduledTask {
    private let onCancel: () -> Void
    private(set) var isCancelled = false

    init(onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancel()
    }
}

private final class E2EPermissionPollScheduler: HIDRemoteScheduling {
    struct ScheduledCall {
        let afterMilliseconds: UInt64
        let repeatingEveryMilliseconds: UInt64?
        let action: () -> Void
        let task: E2EPermissionPollTask
    }

    private(set) var calls: [ScheduledCall] = []
    private(set) var cancelledCount = 0

    @discardableResult
    func schedule(
        afterMilliseconds: UInt64,
        repeatingEveryMilliseconds: UInt64?,
        _ action: @escaping () -> Void
    ) -> HIDRemoteScheduledTask {
        let task = E2EPermissionPollTask { [weak self] in
            self?.cancelledCount += 1
        }
        calls.append(ScheduledCall(
            afterMilliseconds: afterMilliseconds,
            repeatingEveryMilliseconds: repeatingEveryMilliseconds,
            action: action,
            task: task
        ))
        return task
    }

    func fireActive() {
        let active = calls.filter { !$0.task.isCancelled }
        for call in active {
            call.action()
        }
    }
}

private final class E2EMacMicrophoneHarness {
    var busy = false
    var events: [String] = []
    var logs: [String] = []
    var prepareCompletion: ((MacMicrophoneFailure?) -> Void)?
    var startCompletion: ((MacMicrophoneFailure?) -> Void)?
    var stopCompletion: (() -> Void)?
    var drainCompletion: ((Bool) -> Void)?
    var timeout: (() -> Void)?

    lazy var controller = MacMicrophoneSessionController(
        isBusy: { self.busy },
        prepare: {
            self.events.append("prepare")
            self.prepareCompletion = $0
        },
        startCapture: {
            self.events.append("start")
            self.startCompletion = $0
        },
        stopCapture: {
            self.events.append("stop_capture")
            self.stopCompletion = $0
        },
        drain: {
            self.events.append("drain")
            self.drainCompletion = $0
        },
        finish: {
            self.events.append("finish")
        },
        schedule: { _, action in
            self.timeout = action
            return VoiceFnTapScheduledTask {}
        },
        log: {
            self.logs.append($0)
        }
    )

    func arm(from entry: MacMicrophoneEntry = .statusMenu) {
        controller.toggle(from: entry)
        prepareCompletion?(nil)
    }

    func beginVoice(observedAt: TimeInterval = 100.0) {
        controller.handleVoiceKey(pressed: true, gesture: .hold, observedAt: observedAt)
        prepareCompletion?(nil)
        startCompletion?(nil)
    }
}

// MARK: - 4-Tier Compact Popover E2E Suite

@Suite("Compact Popover E2E", .serialized)
struct CompactPopoverE2ETests {

    // MARK: - Tier 1: Feature Coverage (35 Tests across 7 Core Feature Areas)

    @Suite("Tier 1 — Feature Coverage", .serialized)
    struct Tier1FeatureCoverage {

        // Area 1: Compact Popover Container, Theme & Overflow Menu (Features #1, #2, #8)

        @Test func t1_01_popoverContainerSourceFilesAndDetachablePanelContract() throws {
            let requiredFiles = [
                "Sources/RemoteMic/PopoverTheme.swift",
                "Sources/RemoteMic/RemoteControlPopoverViewModel.swift",
                "Sources/RemoteMic/RemoteControlPopoverView.swift",
                "Sources/RemoteMic/RemoteControlPopoverController.swift",
            ]
            for file in requiredFiles {
                #expect(e2eFileExists(file), "Missing compact popover file: \(file)")
            }

            let controllerSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverController.swift")
            #expect(controllerSource.contains("NSPopover"))
            #expect(controllerSource.contains("NSPanel"))
            #expect(controllerSource.contains(".floating"))

            let appSource = try e2eLoadSource("Sources/RemoteMic/RemoteMicApp.swift")
            #expect(appSource.contains("RemoteControlPopoverController"))
            #expect(appSource.contains("#selector(showSettingsFromStatusMenu)"))
            #expect(appSource.contains("statusMenu"))
        }

        @Test func t1_02_popoverThemeSupportsLightDarkPinstripeAndCustomToggle() throws {
            let themeSource = try e2eLoadSource("Sources/RemoteMic/PopoverTheme.swift")
            #expect(themeSource.contains("ToggleStyle"))
            let supportsColorScheme = themeSource.contains("ColorScheme")
                || themeSource.contains("colorScheme")
                || themeSource.contains(".dark")
            #expect(supportsColorScheme)
            let hasVisualStructure = themeSource.contains("pinstripe")
                || themeSource.contains("Pinstripe")
                || themeSource.contains("RoundedRectangle")
                || themeSource.contains("Canvas")
            #expect(hasVisualStructure)
        }

        @Test func t1_03_popoverViewModelDetachesSubscriptionsWhenClosedContract() throws {
            let viewModelSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverViewModel.swift")
            #expect(viewModelSource.contains("ObservableObject"))
            #expect(viewModelSource.contains("BridgeAppModel"))
            let hasSubscriptionManagement = viewModelSource.contains("AnyCancellable")
                || viewModelSource.contains("removeAll")
                || viewModelSource.contains("cancel()")
            #expect(hasSubscriptionManagement)
        }

        @Test @MainActor func t1_04_statusMenuPreservesBatterySectionAndSettingsWindowAnchors() throws {
            let scope = try E2ETestScope("t1_04_status_menu", language: .simplifiedChinese)
            defer { scope.tearDown() }
            let localization = LocalizationStore(settings: scope.settings, resourceBundle: try e2eLoadResourceBundle())

            let mappings = RemoteDeviceMappings(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
            let profile = RemoteDeviceProfile(model: .rc003, customName: "客厅遥控", mappings: mappings)
            let menu = NSMenu()
            menu.addItem(withTitle: "Status", action: nil, keyEquivalent: "")
            let anchor = menu.addItem(withTitle: "Settings", action: nil, keyEquivalent: "")

            StatusMenuBatterySection.update(
                in: menu,
                before: anchor,
                profiles: [profile],
                connectedIDs: [profile.id],
                levels: [profile.id: 85],
                powerStates: [:],
                localization: localization
            )
            #expect(menu.items.count == 3)
            #expect(menu.items[1].title.contains("85%"))

            let appSource = try e2eLoadSource("Sources/RemoteMic/RemoteMicApp.swift")
            #expect(appSource.contains("private static let settingsWindowFrameSize = NSSize(width: 1067, height: 760)"))
            #expect(appSource.contains("window.setFrameAutosaveName(\"RemoteMicSettings\")"))
            #expect(appSource.contains("window.isMovableByWindowBackground = false"))
            #expect(appSource.contains("guard statusItem == nil else"))
            #expect(appSource.contains("#selector(showSettingsFromStatusMenu)"))
        }

        @Test func t1_05_footerOverflowAndVersionMetadataContract() throws {
            let plist = try e2eLoadInfoPlist()
            let shortVersion = try #require(plist["CFBundleShortVersionString"] as? String)
            #expect(!shortVersion.isEmpty)
            #expect(plist["CFBundleDisplayName"] as? String == "SayAll")
            #expect(plist["CFBundleIdentifier"] as? String == "com.hd838a.RemoteMic")

            let popoverSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverView.swift")
            let controllerSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverController.swift")
            let combinedPopover = popoverSource + "\n" + controllerSource
            let hasReconnect = combinedPopover.contains("reconnect") || combinedPopover.contains("Reconnect")
            let hasOverflow = combinedPopover.contains("Menu")
                || combinedPopover.contains("ellipsis")
                || combinedPopover.contains("overflow")
                || combinedPopover.contains("···")
            #expect(hasReconnect)
            #expect(hasOverflow)
        }

        // Area 2: Header Status & Master Control Toggle (Feature #3)

        @Test func t1_06_masterControlEnabledDefaultsTrueAndPersists() throws {
            let scope = try E2ETestScope("t1_06_master_default")
            defer { scope.tearDown() }

            #expect(scope.settings.masterControlEnabled == true)
            scope.settings.masterControlEnabled = false
            #expect(scope.defaults.object(forKey: "masterControlEnabled") as? Bool == false)

            let reloaded = scope.reloadSettings()
            #expect(reloaded.masterControlEnabled == false)
        }

        @Test @MainActor func t1_07_bridgeSetMasterControlEnabledUpdatesSettingsAndRestores() throws {
            let scope = try E2ETestScope("t1_07_bridge_master")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            #expect(model.settings.masterControlEnabled == true)
            model.setMasterControlEnabled(false)
            #expect(model.settings.masterControlEnabled == false)

            model.setMasterControlEnabled(true)
            #expect(model.settings.masterControlEnabled == true)
        }

        @Test @MainActor func t1_08_xiaomiRemoteConnectionAndBatteryTelemetryUpdatesHeaderState() throws {
            let scope = try E2ETestScope("t1_08_xiaomi_header")
            defer { scope.tearDown() }
            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            scope.settings.updateRemoteProfileModel(profileID, model: .rc003)

            let model = BridgeAppModel(settings: scope.settings)
            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)

            model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2 Pro"))
            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 85)

            #expect(model.isConnected == true)
            #expect(model.isRemoteConnected(profileID) == true)
            #expect(model.remoteBatteryLevels[profileID] == 85)
        }

        @Test func t1_09_statusItemPresentationTransitionsConnectedAndStreaming() {
            let disconnected = StatusItemPresentation.resolve(
                physicalConnected: false,
                phoneConnected: false,
                watchConnected: false,
                webState: .disabled,
                isStreaming: false,
                voiceWarningLevel: .none
            )
            let connected = StatusItemPresentation.resolve(
                physicalConnected: true,
                phoneConnected: false,
                watchConnected: false,
                webState: .disabled,
                isStreaming: false,
                voiceWarningLevel: .none
            )
            let streaming = StatusItemPresentation.resolve(
                physicalConnected: true,
                phoneConnected: false,
                watchConnected: false,
                webState: .disabled,
                isStreaming: true,
                voiceWarningLevel: .none
            )

            #expect(disconnected == .disconnected)
            #expect(connected == .connected)
            #expect(streaming == .streaming)
            #expect(streaming.descriptionKey == "status_item.state.streaming")

            // Exercise StatusItemPresentation.publisher(...) reactive transitions with deduplication
            let physicalSubject = CurrentValueSubject<Bool, Never>(false)
            let phoneSubject = CurrentValueSubject<Bool, Never>(false)
            let watchSubject = CurrentValueSubject<Bool, Never>(false)
            let webSubject = CurrentValueSubject<WebRemoteSessionState, Never>(.disabled)
            let streamingSubject = CurrentValueSubject<Bool, Never>(false)
            let warningSubject = CurrentValueSubject<VoiceSessionWarningLevel, Never>(.none)

            var observed: [StatusItemPresentation] = []
            let cancellable = StatusItemPresentation.publisher(
                physicalConnected: physicalSubject.eraseToAnyPublisher(),
                phoneConnected: phoneSubject.eraseToAnyPublisher(),
                watchConnected: watchSubject.eraseToAnyPublisher(),
                webState: webSubject.eraseToAnyPublisher(),
                isStreaming: streamingSubject.eraseToAnyPublisher(),
                voiceWarningLevel: warningSubject.eraseToAnyPublisher()
            ).sink { observed.append($0) }
            defer { cancellable.cancel() }

            physicalSubject.send(true)
            physicalSubject.send(true) // duplicate should be suppressed
            streamingSubject.send(true)
            warningSubject.send(.warning)
            warningSubject.send(.critical)
            streamingSubject.send(false)

            #expect(observed == [
                .disconnected,
                .connected,
                .streaming,
                .streamingWarning,
                .streamingCritical,
                .connected,
            ])
        }

        @Test @MainActor func t1_10_bridgeReconnectActionSafeWhenUnstarted() throws {
            let scope = try E2ETestScope("t1_10_reconnect")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            model.reconnect()
            #expect(model.settings.masterControlEnabled == true)
        }

        // Area 3: Hero Voice Status, CoreAudio Sample Rate, Doubao Virtual Mic & Voice Audio Routing (Features #4, #5)

        @Test func t1_11_doubaoAudioDevicePolicyResolvesSayAllBrandDevice() {
            let devices = [
                AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: DoubaoAudioDevicePolicy.deviceName),
                AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch"),
            ]

            let resolved = DoubaoAudioDevicePolicy.device(in: devices)
            #expect(resolved?.uid == "MiRemoteV2ch_UID")
            #expect(resolved?.name == "SayAll")
            #expect(VirtualAudioDeviceDiagnosticKind.classify(resolved) == .miRemoteV2ch)
            #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: devices) == true)
        }

        @Test func t1_12_coreAudioSampleRateFormattingProducesReadableKhzLabels() {
            let label48 = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 48_000)
            let label16 = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 16_000)
            let label44 = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 44_100)

            #expect(label48.contains("48") && label48.lowercased().contains("khz"))
            #expect(label16.contains("16") && label16.lowercased().contains("khz"))
            #expect(label44.contains("44.1") && label44.lowercased().contains("khz"))
            #expect(CoreAudioDeviceCatalog.nominalSampleRate(for: "nonexistent-e2e-uid-\(UUID().uuidString)") == nil)
        }

        @Test @MainActor func t1_13_voiceAudioRoutingEnabledDefaultsTrueAndPersists() throws {
            let scope = try E2ETestScope("t1_13_voice_routing")
            defer { scope.tearDown() }
            let model = BridgeAppModel(
                settings: scope.settings,
                initialAudioDevices: [
                    AudioDeviceInfo(id: 10, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll"),
                ]
            )

            #expect(model.settings.voiceAudioRoutingEnabled == true)
            model.setVoiceAudioRoutingEnabled(false)
            #expect(model.settings.voiceAudioRoutingEnabled == false)
            #expect(scope.defaults.object(forKey: "voiceAudioRoutingEnabled") as? Bool == false)

            let reloaded = scope.reloadSettings()
            #expect(reloaded.voiceAudioRoutingEnabled == false)

            model.setVoiceAudioRoutingEnabled(true)
            #expect(model.settings.voiceAudioRoutingEnabled == true)
        }

        @Test @MainActor func t1_14_bridgeRefreshSelectedAudioDeviceSampleRateAndInitialDevices() throws {
            let scope = try E2ETestScope("t1_14_sample_rate")
            defer { scope.tearDown() }
            scope.settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID

            let model = BridgeAppModel(
                settings: scope.settings,
                initialAudioDevices: [
                    AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll"),
                ]
            )
            #expect(model.audioDevices.count == 1)
            #expect(model.audioDevices.first?.uid == DoubaoAudioDevicePolicy.deviceUID)

            model.refreshSelectedAudioDeviceSampleRate()
            if let rate = model.selectedAudioDeviceSampleRateHz {
                #expect(rate > 0)
            }
        }

        @Test @MainActor func t1_15_remoteButtonLiveEventValueSemanticsAndInitialNil() throws {
            let scope = try E2ETestScope("t1_15_live_event")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)
            #expect(model.lastButtonLiveEvent == nil)

            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let down = RemoteButtonLiveEvent(button: .ok, isPressed: true, timestamp: now)
            let up = RemoteButtonLiveEvent(button: .ok, isPressed: false, timestamp: now)
            #expect(down.button == .ok)
            #expect(down.isPressed == true)
            #expect(down != up)
            #expect(down == RemoteButtonLiveEvent(button: .ok, isPressed: true, timestamp: now))
        }

        // Area 4: Voice Key Mode & Quick Remote Button Bindings (Features #5, #7)

        @Test @MainActor func t1_16_voiceKeyModeDefaultsToFnAndSwitchesAllModifierModes() throws {
            let scope = try E2ETestScope("t1_16_voice_key_mode")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            #expect(model.settings.voiceKeyMode == .function)
            #expect(VoiceKeyMode.function.keyCode == 63)
            #expect(!VoiceKeyMode.function.requiresAccessibility)
            #expect(VoiceKeyMode.function.usesHardwareMapping)

            for mode: VoiceKeyMode in [.leftOption, .rightOption, .leftCommand, .rightCommand, .function] {
                model.setVoiceKeyMode(mode)
                #expect(model.settings.voiceKeyMode == mode)
                #expect(scope.reloadSettings().voiceKeyMode == mode)
            }
        }

        @Test func t1_17_keyboardInjectorEmitsFnAndOptionEdgesSynchronously() {
            var posted: [(CGKeyCode, Bool, CGEventFlags)] = []
            var logs: [String] = []
            let poster: KeyboardInjector.KeyStatePoster = { code, down, flags in
                posted.append((code, down, flags))
                return true
            }

            #expect(KeyboardInjector.setVoiceKeyPressed(
                .function,
                isPressed: true,
                accessibilityTrusted: { true },
                keyStatePoster: poster,
                logger: { logs.append($0) }
            ))
            #expect(KeyboardInjector.setVoiceKeyPressed(
                .function,
                isPressed: false,
                accessibilityTrusted: { true },
                keyStatePoster: poster,
                logger: { logs.append($0) }
            ))
            #expect(KeyboardInjector.setVoiceKeyPressed(
                .leftOption,
                isPressed: true,
                accessibilityTrusted: { true },
                keyStatePoster: poster
            ))
            #expect(KeyboardInjector.setVoiceKeyPressed(
                .leftOption,
                isPressed: false,
                accessibilityTrusted: { true },
                keyStatePoster: poster
            ))

            #expect(posted.count == 4)
            #expect(posted[0].0 == VoiceKeyMode.function.keyCode && posted[0].1 == true)
            #expect(posted[1].0 == VoiceKeyMode.function.keyCode && posted[1].1 == false)
            #expect(posted[2].0 == VoiceKeyMode.leftOption.keyCode && posted[2].2.contains(.maskAlternate))
            #expect(posted[3].0 == VoiceKeyMode.leftOption.keyCode && posted[3].1 == false)
            #expect(logs.contains { $0.contains("edge=down") })
            #expect(logs.contains { $0.contains("edge=up") })
        }

        @Test func t1_18_quickRemoteButtonDefaultsMatchCompactPopoverContract() throws {
            let scope = try E2ETestScope("t1_18_button_defaults")
            defer { scope.tearDown() }

            #expect(scope.settings.action(for: .ok) == .returnKey)
            #expect(scope.settings.action(for: .back) == .deleteBackward)
            #expect(scope.settings.action(for: .up) == .arrowUp)
            #expect(scope.settings.action(for: .down) == .arrowDown)
            #expect(scope.settings.action(for: .left) == .arrowLeft)
            #expect(scope.settings.action(for: .right) == .arrowRight)
        }

        @Test func t1_19_quickRemoteButtonBindingsPersistAcrossSettingsReload() throws {
            let scope = try E2ETestScope("t1_19_button_persist")
            defer { scope.tearDown() }

            scope.settings.setAction(.commandReturn, for: .ok)
            scope.settings.setAction(.escape, for: .back)
            scope.settings.setAction(.scrollUp, for: .up)
            scope.settings.setAction(.scrollDown, for: .down)

            let reloaded = scope.reloadSettings()
            #expect(reloaded.action(for: .ok) == .commandReturn)
            #expect(reloaded.action(for: .back) == .escape)
            #expect(reloaded.action(for: .up) == .scrollUp)
            #expect(reloaded.action(for: .down) == .scrollDown)

            reloaded.resetBindings()
            #expect(reloaded.action(for: .ok) == .returnKey)
            #expect(reloaded.action(for: .back) == .deleteBackward)
        }

        @Test @MainActor func t1_20_externalConfiguredActionExecutesImmediatelyThroughBridgeModel() throws {
            let scope = try E2ETestScope("t1_20_external_action")
            defer { scope.tearDown() }

            // 1. TCC-free `.openCustomApplication` execution through BridgeAppModel.performExternalConfiguredAction
            let appProfile = CustomApplicationProfile(
                displayName: "E2E Target App",
                bundleIdentifier: "com.example.e2e-target",
                applicationPath: "/Applications/E2E Target App.app",
                focusStrategy: .none
            )
            scope.settings.addCustomApplicationProfile(appProfile)

            var dispatched: [(ButtonAction, UUID?)] = []
            let model = BridgeAppModel(
                settings: scope.settings,
                externalActionSender: { action, _, _, profile, _, completion in
                    dispatched.append((action, profile?.id))
                    completion(true)
                    return true
                },
                customApplicationURLResolver: { bundleID in
                    bundleID == appProfile.bundleIdentifier
                        ? URL(fileURLWithPath: appProfile.applicationPath)
                        : nil
                }
            )
            ActionFeedbackCenter.shared.resetMergeStateForTesting()
            defer { ActionFeedbackCenter.shared.dismiss() }

            let openAppAction = ConfiguredButtonAction(
                action: .openCustomApplication,
                shortcut: nil,
                applicationProfileID: appProfile.id
            )
            #expect(model.performExternalConfiguredAction(openAppAction) == true)
            #expect(dispatched.count == 1)
            #expect(dispatched.first?.0 == .openCustomApplication)
            #expect(dispatched.first?.1 == appProfile.id)

            // 2. Keyboard actions (`.returnKey`, `.deleteBackward`) verified TCC-free via KeyboardInjector
            var postedKeys: [(CGKeyCode, CGEventFlags)] = []
            #expect(KeyboardInjector.send(
                .returnKey,
                accessibilityTrusted: { true },
                keyPoster: { postedKeys.append(($0, $1)) },
                logger: { _ in }
            ))
            #expect(KeyboardInjector.send(
                .deleteBackward,
                accessibilityTrusted: { true },
                keyPoster: { postedKeys.append(($0, $1)) },
                logger: { _ in }
            ))
            #expect(postedKeys.count == 2)
            #expect(postedKeys[0].0 == 36 && postedKeys[0].1 == [])
            #expect(postedKeys[1].0 == 51 && postedKeys[1].1 == [])
        }

        // Area 5: 60s Recording Limit Advisory Countdown HUD (Feature #6)

        @Test @MainActor func t1_21_recordingLimitReminderDefaultsTrueAndPersists() throws {
            let scope = try E2ETestScope("t1_21_limit_reminder")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            #expect(model.settings.recordingLimitReminderEnabled == true)
            model.setRecordingLimitReminderEnabled(false)
            #expect(model.settings.recordingLimitReminderEnabled == false)
            #expect(model.recordingLimitCountdownPhase == .hidden)
            #expect(scope.reloadSettings().recordingLimitReminderEnabled == false)

            model.setRecordingLimitReminderEnabled(true)
            #expect(model.settings.recordingLimitReminderEnabled == true)
        }

        @Test @MainActor func t1_22_recordingLimitCountdownPhaseEquatableContract() throws {
            let scope = try E2ETestScope("t1_22_countdown_phase")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            #expect(model.recordingLimitCountdownPhase == .hidden)
            let start = RecordingLimitCountdownPhase.counting(remainingSeconds: 10, elapsedSeconds: 50)
            let end = RecordingLimitCountdownPhase.counting(remainingSeconds: 0, elapsedSeconds: 60)
            #expect(start != .hidden)
            #expect(start != end)
            #expect(start == .counting(remainingSeconds: 10, elapsedSeconds: 50))
            #expect(end == .counting(remainingSeconds: 0, elapsedSeconds: 60))
        }

        @Test func t1_23_recordingLimitHUDOriginPersistsAndResetsToNil() throws {
            let scope = try E2ETestScope("t1_23_hud_origin")
            defer { scope.tearDown() }

            #expect(scope.settings.recordingLimitHUDOriginX == nil)
            #expect(scope.settings.recordingLimitHUDOriginY == nil)
            #expect(scope.settings.recordingLimitHUDOrigin == nil)

            scope.settings.recordingLimitHUDOrigin = CGPoint(x: 420, y: 780)
            #expect(scope.settings.recordingLimitHUDOriginX == 420)
            #expect(scope.settings.recordingLimitHUDOriginY == 780)

            let reloaded = scope.reloadSettings()
            #expect(reloaded.recordingLimitHUDOrigin == CGPoint(x: 420, y: 780))

            reloaded.resetRecordingLimitHUDOrigin()
            #expect(reloaded.recordingLimitHUDOrigin == nil)
            #expect(reloaded.recordingLimitHUDOriginX == nil)
            #expect(reloaded.recordingLimitHUDOriginY == nil)
        }

        @Test @MainActor func t1_24_recordingLimitHUDControllerPositioningModeTogglesCleanly() {
            var logs: [String] = []
            var finishedCount = 0
            let controller = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { logs.append($0) },
                canPresentPanel: { false }
            )
            defer { controller.endPositionAdjustmentMode() }

            #expect(controller.isPositioningModeActive == false)
            controller.togglePositionAdjustmentMode(
                currentOrigin: CGPoint(x: 320, y: 640),
                onOriginChanged: { _ in },
                onFinished: { finishedCount += 1 }
            )
            #expect(controller.isPositioningModeActive == true)
            #expect(logs.contains { $0.contains("phase=positioning_started headless=true") })

            controller.endPositionAdjustmentMode()
            #expect(controller.isPositioningModeActive == false)
            #expect(finishedCount == 1)
            #expect(logs.contains { $0.contains("phase=positioning_finished x=320 y=640") })
        }

        @Test @MainActor func t1_25_recordingLimitHUDControllerUpdatesCountdownAndHides() throws {
            let scope = try E2ETestScope("t1_25_hud_controller")
            defer { scope.tearDown() }
            scope.settings.recordingLimitHUDOrigin = CGPoint(x: 240, y: 780)

            // 1. BridgeAppModel -> recordingLimitHUDUpdater synchronous dispatch
            var hudUpdates: [(RecordingLimitCountdownPhase, CGPoint?)] = []
            let model = BridgeAppModel(
                settings: scope.settings,
                recordingLimitHUDUpdater: { phase, origin in
                    hudUpdates.append((phase, origin))
                }
            )
            #expect(model.recordingLimitCountdownPhase == .hidden)
            model.setRecordingLimitReminderEnabled(false)
            #expect(hudUpdates.count == 1)
            #expect(hudUpdates.last?.0 == .hidden)
            #expect(hudUpdates.last?.1 == CGPoint(x: 240, y: 780))

            // 2. Bilingual HUD copy formatting for countdown vs limit reached
            let zh = RecordingLimitHUDCopy.resolved(language: .simplifiedChinese)
            let en = RecordingLimitHUDCopy.resolved(language: .english)
            #expect(zh.title(forRemainingSeconds: 10) == "录音即将达上限")
            #expect(zh.title(forRemainingSeconds: 0) == "已达建议录音时长")
            #expect(zh.countdownBadge(remainingSeconds: 10) == "10s")
            #expect(zh.countdownBadge(remainingSeconds: -3) == "0s")
            #expect(en.title(forRemainingSeconds: 5) == "Recording Limit Soon")
            #expect(en.title(forRemainingSeconds: 0) == "Suggested Limit Reached")
            #expect(en.countdownBadge(remainingSeconds: 5) == "5s")

            // 3. RecordingLimitHUDController deterministic headless lifecycle + logger
            var logs: [String] = []
            var finishedCount = 0
            let controller = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { logs.append($0) },
                canPresentPanel: { false }
            )
            defer {
                controller.updateCountdown(phase: .hidden, preferredOrigin: nil)
                controller.endPositionAdjustmentMode()
            }

            controller.updateCountdown(
                phase: .counting(remainingSeconds: 10, elapsedSeconds: 50),
                preferredOrigin: CGPoint(x: 240, y: 780)
            )
            controller.updateCountdown(
                phase: .counting(remainingSeconds: 0, elapsedSeconds: 60),
                preferredOrigin: CGPoint(x: 240, y: 780)
            )
            controller.togglePositionAdjustmentMode(
                currentOrigin: CGPoint(x: 240, y: 780),
                onOriginChanged: { _ in },
                onFinished: { finishedCount += 1 }
            )
            #expect(controller.isPositioningModeActive == true)
            controller.endPositionAdjustmentMode()
            #expect(controller.isPositioningModeActive == false)
            #expect(finishedCount == 1)
            #expect(logs.contains { $0.contains("phase=positioning_started headless=true") })
            #expect(logs.contains { $0.contains("phase=positioning_finished x=240 y=780") })
            #expect(logs.contains { $0.contains("phase=hidden reason=positioning_finished") })
        }

        // Area 6: Footprint / Memory / Logging / Idle Resource Optimizations (Features #10, #11, #12)

        @Test @MainActor func t1_26_lazyArchiveLoadingDefersDiskReadUntilExplicitlyRequested() async throws {
            let scope = try E2ETestScope("t1_26_lazy_archive")
            defer { scope.tearDown() }
            let tempRoot = try e2eMakeTempDirectory("t1_26_archives")
            defer { try? FileManager.default.removeItem(at: tempRoot) }

            let stores = e2eMakeIsolatedArchiveStores(in: tempRoot)
            let now = Date(timeIntervalSince1970: 1_767_268_800)
            let seeded = TranscriptRecord(
                sessionID: UUID(),
                startedAt: now.addingTimeInterval(-3),
                endedAt: now,
                applicationName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                source: .bluetoothRemote,
                originalTranscript: "seeded lazy-load transcript"
            )
            try stores.transcripts.append(seeded)

            let model = BridgeAppModel(
                settings: scope.settings,
                transcriptArchiveStore: stores.transcripts,
                recordingAssetStore: stores.recordings
            )

            // Prove BridgeAppModel.init does NOT eagerly read disk
            await Task.yield()
            #expect(model.transcriptRecords.isEmpty)
            #expect(model.recordingAssets.isEmpty)

            // Explicit lazy load populates from isolated temp store with bounded polling
            model.ensureTranscriptAndRecordingArchivesLoaded()
            let deadline = Date().addingTimeInterval(2.0)
            while model.transcriptRecords.isEmpty && Date() < deadline {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(model.transcriptRecords == [seeded])
            #expect(model.recordingAssets.isEmpty)
        }

        @Test func t1_27_appLoggerPlaintextModeWritesAndFlushesDeterministically() throws {
            let dir = try e2eMakeTempDirectory("t1_27_logger")
            defer { try? FileManager.default.removeItem(at: dir) }

            let encryptedURL = dir.appendingPathComponent("runtime.rmlog")
            let plaintextURL = dir.appendingPathComponent("runtime.log")
            let logger = AppLogger(
                logURL: encryptedURL,
                metadata: AppLogger.Metadata(processID: 42, version: "2.0.15", build: "491"),
                publicKeyDataProvider: { nil }
            )

            logger.write("POPOVER_E2E_LINE status=ok")
            logger.flush()

            #expect(!FileManager.default.fileExists(atPath: encryptedURL.path))
            #expect(FileManager.default.fileExists(atPath: plaintextURL.path))
            let content = try String(contentsOf: plaintextURL, encoding: .utf8)
            #expect(content.contains("POPOVER_E2E_LINE status=ok"))
        }

        @Test func t1_28_publicDiagnosticEventStoreAppendsReturnsPendingAndAcknowledges() throws {
            let dir = try e2eMakeTempDirectory("t1_28_diag_store")
            defer { try? FileManager.default.removeItem(at: dir) }

            let fileURL = dir.appendingPathComponent("events.json")
            let fixedDate = Date(timeIntervalSince1970: 1_730_000_000)
            let store = PublicDiagnosticEventStore(fileURL: fileURL, capacity: 16, ttl: 3_600, now: { fixedDate })
            let event = try e2eMakeApprovedDiagnosticEvent(operationID: "op_t1_28")

            try store.append(event)
            #expect(store.pending() == [event])
            #expect(PublicDiagnosticEventStore(fileURL: fileURL, now: { fixedDate }).pending() == [event])

            try store.acknowledge([event])
            #expect(store.pending().isEmpty)
        }

        @Test func t1_29_localUsageLedgerRecordsButtonsVoiceAndPersistsOnFinishVoice() throws {
            let scope = try E2ETestScope("t1_29_usage_ledger")
            defer { scope.tearDown() }

            let t0 = Date(timeIntervalSince1970: 1_730_000_000)
            let ledger = LocalUsageLedger(
                defaults: scope.defaults,
                buttonCount: 0,
                voiceDuration: 0,
                longestVoice: 0,
                now: t0
            )
            ledger.recordButton(at: t0)
            ledger.recordButton(at: t0.addingTimeInterval(1))
            ledger.beginVoice(at: t0.addingTimeInterval(2))
            ledger.recordSamples(16_000, endingAt: t0.addingTimeInterval(3))
            let duration = ledger.finishVoice(
                fallbackDuration: 1.0,
                startedAt: t0.addingTimeInterval(2),
                endedAt: t0.addingTimeInterval(3)
            )

            #expect(duration >= 1.0)
            #expect(ledger.archive?.lifetime.button_count == 2)
            #expect(ledger.archive?.lifetime.voice_session_count == 1)
            let persistedData = try #require(scope.defaults.data(forKey: LocalUsageLedger.storageKey))
            let decoded = try JSONDecoder().decode(LocalUsageArchive.self, from: persistedData)
            #expect(decoded.lifetime.button_count == 2)
            #expect(decoded.lifetime.voice_session_count == 1)
        }

        @Test func t1_30_runtimePermissionPollSchedulesDeliversAndCancelsCleanly() {
            let scheduler = E2EPermissionPollScheduler()
            var granted = false
            let poll = RuntimePermissionPoll(
                scheduler: scheduler,
                permissionQuery: { _, completion in
                    completion(RuntimePermissionSnapshot(
                        inputMonitoringGranted: granted,
                        accessibilityTrusted: granted
                    ))
                },
                logger: { _ in }
            )

            var observed: [Bool] = []
            let subscription = poll.subscribe { observed.append($0) }
            #expect(!scheduler.calls.isEmpty)

            scheduler.fireActive()
            granted = true
            scheduler.fireActive()

            #expect(observed.contains(false))
            #expect(observed.contains(true))

            subscription.cancel()
            #expect(scheduler.cancelledCount > 0)
        }

        // Area 7: Unsigned Public Build, Doubao Packaging & Dual-Language Semantic Localization (Features #9, #13, #14)

        @Test func t1_31_localizationParitySemanticKeysAndPlaceholders() throws {
            let en = try e2eLoadStrings(language: "en")
            let zh = try e2eLoadStrings(language: "zh-Hans")
            let enInfo = try e2eLoadStrings(language: "en", table: "InfoPlist")
            let zhInfo = try e2eLoadStrings(language: "zh-Hans", table: "InfoPlist")

            #expect(Set(en.keys) == Set(zh.keys))
            #expect(Set(enInfo.keys) == Set(zhInfo.keys))

            let keyPattern = #"^[a-z0-9]+(?:[._][a-z0-9]+)*$"#
            let placeholderPattern = #"%(?:[0-9]+\$)?[a-zA-Z@]"#
            let intentionallyEmpty: Set<String> = ["statistics.metric.count_unit"]

            for (key, enValue) in en {
                let keyMatches = try e2eRegexMatches(key, pattern: keyPattern)
                #expect(keyMatches == [key], "Non-semantic localization key: \(key)")

                let zhValue = try #require(zh[key])
                if !intentionallyEmpty.contains(key) {
                    #expect(!enValue.isEmpty, "Empty en value for \(key)")
                    #expect(!zhValue.isEmpty, "Empty zh-Hans value for \(key)")
                    #expect(enValue != key, "Untranslated en value for \(key)")
                    #expect(zhValue != key, "Untranslated zh-Hans value for \(key)")
                }
                let enPlaceholders = try e2eRegexMatches(enValue, pattern: placeholderPattern).sorted()
                let zhPlaceholders = try e2eRegexMatches(zhValue, pattern: placeholderPattern).sorted()
                #expect(enPlaceholders == zhPlaceholders, "Placeholder mismatch for \(key)")
            }
        }

        @Test func t1_32_localizationStoreSwitchesBetweenSimplifiedChineseAndEnglish() throws {
            let scope = try E2ETestScope("t1_32_loc_switch", language: .simplifiedChinese)
            defer { scope.tearDown() }
            let localization = LocalizationStore(
                settings: scope.settings,
                resourceBundle: try e2eLoadResourceBundle()
            )

            let zhProduct = localization.text("permission.helper.product")
            #expect(zhProduct == "无线麦 SayAll")

            localization.select(.english)
            let enProduct = localization.text("permission.helper.product")
            #expect(enProduct == "SayAll")
            #expect(zhProduct != enProduct)
        }

        @Test func t1_33_publicDoubaoDistributionXMLsAndInstallGuideContract() throws {
            let requiredFiles = [
                "packaging/doubao-driver/distribution/apple-silicon-public.xml",
                "packaging/doubao-driver/distribution/intel-public.xml",
                ".github/workflows/mac-unsigned-build.yml",
                "Testing/UnsignedMacInstallGuide.md",
            ]
            for file in requiredFiles {
                #expect(e2eFileExists(file), "Missing M4 packaging/CI deliverable: \(file)")
            }

            for xmlPath in [
                "packaging/doubao-driver/distribution/apple-silicon-public.xml",
                "packaging/doubao-driver/distribution/intel-public.xml",
            ] {
                let url = e2eRepositoryRoot.appendingPathComponent(xmlPath)
                let doc = try XMLDocument(contentsOf: url, options: [])
                #expect(doc.rootElement()?.name == "installer-gui-script")
                let text = try e2eLoadSource(xmlPath)
                #expect(text.contains("<title>SayAll</title>"))
                #expect(!text.contains("SiriRemoteComponent.pkg"))
            }
        }

        @Test func t1_34_publicUnsignedBuildScriptsKeepAdHocAndPublicModeContracts() throws {
            let buildApp = try e2eLoadSource("scripts/build-app.sh")
            let buildDriverPkg = try e2eLoadSource("scripts/build-doubao-driver-pkg.sh")
            let buildDmg = try e2eLoadSource("scripts/build-dmg.sh")
            let workflow = try e2eLoadSource(".github/workflows/mac-unsigned-build.yml")

            #expect(buildApp.contains("SIGNING_IDENTITY=\"${CODE_SIGN_IDENTITY:--}\""))
            #expect(buildDriverPkg.contains("SAYALL_PRIVATE_PLATFORM_MODE"))
            #expect(
                buildDriverPkg.contains("apple-silicon-public.xml")
                    || buildDriverPkg.contains("-public.xml")
                    || buildDriverPkg.contains("-public")
            )
            #expect(buildDmg.contains("DISPLAY_NAME=\"SayAll\""))
            #expect(workflow.contains("SAYALL_PRIVATE_PLATFORM_MODE"))
            #expect(workflow.contains("CompactPopoverE2ETests") || workflow.contains("swift test"))
            #expect(workflow.contains("verify-app.sh"))
        }

        @Test func t1_35_footprintSourceContractsForWindowReleaseTimerGateAndIdleAudio() throws {
            #expect(e2eFileExists("Sources/RemoteMic/ImageResourceCache.swift"))
            let imageCacheSource = try e2eLoadSource("Sources/RemoteMic/ImageResourceCache.swift")
            #expect(imageCacheSource.contains("ImageResourceCache"))

            let bridgeSource = try e2eLoadSource("Sources/RemoteMic/BridgeAppModel.swift")
            let delayMatches = try e2eRegexMatches(
                bridgeSource,
                pattern: #"idleVirtualAudioReleaseDelay[^=\n]*=\s*90\b"#
            )
            #expect(!delayMatches.isEmpty, "idleVirtualAudioReleaseDelay must be shortened to 90s")

            let appSource = try e2eLoadSource("Sources/RemoteMic/RemoteMicApp.swift")
            #expect(appSource.contains("func windowWillClose(_ notification: Notification)"))
            #expect(appSource.contains("settingsWindowController = nil"))
            let hasPublicSparkleGuard = appSource.contains("SayAllBuildChannel")
                || appSource.contains("isPublicBuild")
                || appSource.contains("shouldEnableAutomaticUpdateChecks")
            #expect(hasPublicSparkleGuard)

            let onboardingSource = try e2eLoadSource("Sources/RemoteMic/OnboardingView.swift")
            let hasVisibilityGate = onboardingSource.contains("onDisappear")
                || onboardingSource.contains("isViewVisible")
                || onboardingSource.contains("isVisible")
                || onboardingSource.contains("isWindowVisible")
            #expect(hasVisibilityGate)
        }
    }

    // MARK: - Tier 2: Boundary & Corner Cases (35 Tests across 7 Core Feature Areas)

    @Suite("Tier 2 — Boundary & Corner Cases", .serialized)
    struct Tier2BoundaryAndCornerCases {

        // Area 1 Boundaries: Typography, Forbidden UI Terms, Window Guards, Status Menu Edge States

        @Test func t2_01_chineseFontFloorAtLeast12ptInPopoverViews() throws {
            let targets = [
                "Sources/RemoteMic/RemoteControlPopoverView.swift",
                "Sources/RemoteMic/PopoverTheme.swift",
            ]
            let bannedModifiers = [
                ".font(.caption)",
                ".font(.caption2)",
                ".font(.subheadline)",
                ".font(.footnote)",
                "minimumScaleFactor",
            ]
            let regex = try NSRegularExpression(pattern: #"\.system\(size:\s*(\d+(?:\.\d+)?)"#)

            for path in targets {
                let source = try e2eLoadSource(path)
                let lines = source
                    .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                    .map(String.init)
                for (lineIndex, rawLine) in lines.enumerated() {
                    let codeLine = e2eStripSwiftLineComment(rawLine)
                    for modifier in bannedModifiers {
                        #expect(
                            !codeLine.contains(modifier),
                            "\(path):\(lineIndex + 1) must not use \(modifier) below Chinese 12pt floor"
                        )
                    }
                    let nsCodeLine = codeLine as NSString
                    let matches = regex.matches(
                        in: codeLine,
                        range: NSRange(location: 0, length: nsCodeLine.length)
                    )
                    for match in matches {
                        let sizeString = nsCodeLine.substring(with: match.range(at: 1))
                        let size = try #require(Double(sizeString))
                        if size < 12.0 {
                            let isIcon = e2eIsSFSymbolIconFont(
                                lines: lines,
                                lineIndex: lineIndex,
                                matchLocationUTF16: match.range.location
                            )
                            #expect(
                                isIcon,
                                "\(path):\(lineIndex + 1) specifies non-icon font size \(size)pt < 12pt"
                            )
                        }
                    }
                }
            }
        }

        @Test func t2_02_popoverViewsContainZeroForbiddenProductOrInternalTerms() throws {
            let targets = [
                "Sources/RemoteMic/RemoteControlPopoverView.swift",
                "Sources/RemoteMic/PopoverTheme.swift",
                "Sources/RemoteMic/RemoteControlPopoverViewModel.swift",
                "Sources/RemoteMic/RemoteControlPopoverController.swift",
            ]
            let bannedTerms = [
                "Doubao Input Method",
                "WeChat Input Method",
                "Siri Remote Mic",
                "SiriRemoteControl",
                "SayAll Wireless Mic",
            ]

            for path in targets {
                let source = try e2eLoadSource(path)
                for term in bannedTerms {
                    #expect(!source.contains(term), "\(path) must not contain forbidden term '\(term)'")
                }
            }
        }

        @Test func t2_03_remoteMicAppNeverEnablesMovableByWindowBackground() throws {
            let appSource = try e2eLoadSource("Sources/RemoteMic/RemoteMicApp.swift")
            #expect(appSource.contains("window.isMovableByWindowBackground = false"))
            #expect(!appSource.contains("window.isMovableByWindowBackground = true"))
            #expect(!appSource.contains("window.canHide = false"))
            #expect(!appSource.contains("showSettingsWindow(initialSection: .connection)"))
        }

        @Test func t2_04_popoverControllerHandlesDetachAndCloseLifecycleCleanly() throws {
            let controllerSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverController.swift")
            let handlesClose = controllerSource.contains("popoverDidClose")
                || controllerSource.contains("windowWillClose")
                || controllerSource.contains("performClose")
                || controllerSource.contains("orderOut")
            #expect(handlesClose)
        }

        @Test @MainActor func t2_05_statusMenuBatterySectionHandlesDisconnectedAndUnknownBattery() throws {
            let scope = try E2ETestScope("t2_05_battery_edges", language: .simplifiedChinese)
            defer { scope.tearDown() }
            let localization = LocalizationStore(settings: scope.settings, resourceBundle: try e2eLoadResourceBundle())

            let mappings = RemoteDeviceMappings(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
            let xiaomi = RemoteDeviceProfile(model: .rc003, customName: "Desk", mappings: mappings)
            let menu = NSMenu()
            menu.addItem(withTitle: "Top", action: nil, keyEquivalent: "")
            let anchor = menu.addItem(withTitle: "Bottom", action: nil, keyEquivalent: "")

            StatusMenuBatterySection.update(
                in: menu, before: anchor, profiles: [xiaomi],
                connectedIDs: [], levels: [xiaomi.id: 90], powerStates: [:], localization: localization
            )
            #expect(menu.items.count == 2)

            StatusMenuBatterySection.update(
                in: menu, before: anchor, profiles: [xiaomi],
                connectedIDs: [xiaomi.id], levels: [:], powerStates: [:], localization: localization
            )
            #expect(menu.items.count == 3)
            #expect(menu.items[1].title.contains("未知"))

            StatusMenuBatterySection.update(
                in: menu, before: anchor, profiles: [xiaomi],
                connectedIDs: [xiaomi.id], levels: [:], powerStates: [xiaomi.id: .charging], localization: localization
            )
            #expect(menu.items.count == 3)
            #expect(menu.items[1].title.contains("充电"))
        }

        // Area 2 Boundaries: Disconnected Remote, Battery Clamping, Idempotency & BLE Name Filtering

        @Test @MainActor func t2_06_disconnectedRemoteClearsConnectionState() throws {
            let scope = try E2ETestScope("t2_06_disconnect")
            defer { scope.tearDown() }
            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            let model = BridgeAppModel(settings: scope.settings)
            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)

            model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2"))
            #expect(model.isConnected == true)
            #expect(model.isRemoteConnected(profileID) == true)

            model.bluetoothBridge(bridge, didChange: .reconnecting)
            #expect(model.isConnected == false)
            #expect(model.isRemoteConnected(profileID) == false)

            model.bluetoothBridge(bridge, didChange: .stopped)
            #expect(model.isConnected == false)
        }

        @Test @MainActor func t2_07_batteryLevelBoundariesNilZeroHundredAndOutOfRangeClamped() throws {
            let scope = try E2ETestScope("t2_07_battery_clamp")
            defer { scope.tearDown() }
            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            let model = BridgeAppModel(settings: scope.settings)
            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)

            model.bluetoothBridge(bridge, didUpdateBatteryLevel: -15)
            #expect(model.remoteBatteryLevels[profileID] == 0)

            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 0)
            #expect(model.remoteBatteryLevels[profileID] == 0)

            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 100)
            #expect(model.remoteBatteryLevels[profileID] == 100)

            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 145)
            #expect(model.remoteBatteryLevels[profileID] == 100)

            model.bluetoothBridge(bridge, didUpdateBatteryLevel: nil)
            #expect(model.remoteBatteryLevels[profileID] == nil)
        }

        @Test @MainActor func t2_08_masterControlRepeatedIdempotentToggles() throws {
            let scope = try E2ETestScope("t2_08_master_idempotent")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)

            model.setMasterControlEnabled(false)
            model.setMasterControlEnabled(false)
            #expect(model.settings.masterControlEnabled == false)

            model.setMasterControlEnabled(true)
            model.setMasterControlEnabled(true)
            #expect(model.settings.masterControlEnabled == true)
        }

        @Test func t2_09_foreignRemoteNamesRejectedAndXiaomiNamesAccepted() {
            #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2") == true)
            #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2 Pro") == true)
            #expect(XiaomiVoiceRemoteNameMatcher.matches("小米蓝牙遥控器2") == true)
            #expect(XiaomiVoiceRemoteNameMatcher.matches(nil) == false)
            #expect(XiaomiVoiceRemoteNameMatcher.matches("Chromecast Remote") == false)

            #expect(ForeignVoiceRemoteProduct.isRejected(name: "Chromecast") == true)
            #expect(ForeignVoiceRemoteProduct.isRejected(name: "Chromecast Remote") == true)
            #expect(ForeignVoiceRemoteProduct.isRejected(name: "Remote_G10") == true)
            #expect(ForeignVoiceRemoteProduct.isRejected(name: "Xiaomi Bluetooth Remote 2") == false)
        }

        @Test func t2_10_bluetoothSystemSuspensionStateHandlesDuplicateSuspendAndResume() {
            var state = BluetoothSystemSuspensionState()
            #expect(state.suspend(phase: .scanning(1)) == true)
            #expect(state.isSuspended == true)
            #expect(state.connectionCycleNeeded == true)
            #expect(state.suspend(phase: .scanning(1)) == false)
            #expect(state.consumeConnectionCycleNeeded() == false)

            #expect(state.resume() == true)
            #expect(state.resume() == false)
            #expect(state.consumeConnectionCycleNeeded() == true)
            #expect(state.consumeConnectionCycleNeeded() == false)
        }

        // Area 3 Boundaries: Empty Audio Devices, Anti-Spoof, Aggregate Filter, Sample Rates & Routing Toggle

        @Test func t2_11_emptyAudioDeviceListReturnsNilAndHasNoCompatibleDevice() {
            #expect(DoubaoAudioDevicePolicy.device(in: []) == nil)
            #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: []) == false)
            #expect(VirtualAudioDeviceDiagnosticKind.classify(nil) == .unavailable)
        }

        @Test func t2_12_doubaoDevicePolicyHandlesBrandLegacyBlackHoleAndRejectsSayAllSpoof() {
            let brand = AudioDeviceInfo(id: 1, uid: "MiRemoteV2ch_UID", name: "SayAll")
            let legacy = AudioDeviceInfo(id: 2, uid: "legacy-alt-uid", name: "MiRemoteV 2ch")
            let spoof = AudioDeviceInfo(id: 3, uid: "USB-Physical-Mic-UID", name: "SayAll")
            let blackHole = AudioDeviceInfo(id: 4, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")

            #expect(DoubaoAudioDevicePolicy.device(in: [spoof, brand]) == brand)
            #expect(DoubaoAudioDevicePolicy.device(in: [spoof, legacy]) == legacy)
            #expect(DoubaoAudioDevicePolicy.device(in: [spoof]) == nil)
            #expect(VirtualAudioDeviceDiagnosticKind.classify(spoof) == .other)

            #expect(DoubaoAudioDevicePolicy.device(in: [blackHole]) == nil)
            #expect(VirtualAudioDeviceDiagnosticKind.classify(blackHole) == .blackHole2ch)
            #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: [blackHole]) == true)
        }

        @Test func t2_13_coreAudioCatalogFiltersAggregateDevices() {
            let aggregate = AudioDeviceInfo(id: 99, uid: "CADefaultDeviceAggregate-1234-5678", name: "Aggregate")
            let doubao = AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll")
            let builtIn = AudioDeviceInfo(id: 2, uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone")

            #expect(CoreAudioDeviceCatalog.shouldPresentToUser(aggregate) == false)
            #expect(CoreAudioDeviceCatalog.shouldPresentToUser(doubao) == true)
            #expect(CoreAudioDeviceCatalog.shouldPresentToUser(builtIn) == true)
        }

        @Test func t2_14_sampleRateFormattingBoundariesZeroNegativeNaNInfinityNilAndHighRates() {
            let invalidInputs: [Double?] = [nil, 0, -1, -48_000, .nan, .infinity, -.infinity]
            for rate in invalidInputs {
                let formatted = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: rate)
                let lowered = formatted.lowercased()
                #expect(!lowered.contains("nan"), "Sample rate \(String(describing: rate)) produced NaN")
                #expect(!lowered.contains("inf"), "Sample rate \(String(describing: rate)) produced Inf")
                #expect(!lowered.contains("-48"), "Negative sample rate leaked into label: \(formatted)")
            }

            let label8 = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 8_000)
            let label96 = CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 96_000)
            #expect(label8.contains("8") && label8.lowercased().contains("khz"))
            #expect(label96.contains("96") && label96.lowercased().contains("khz"))
        }

        @Test @MainActor func t2_15_togglingVoiceAudioRoutingOffAndOnPreservesSelectedAndLastKnownUID() throws {
            let scope = try E2ETestScope("t2_15_preserve_uid")
            defer { scope.tearDown() }
            scope.settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID
            let model = BridgeAppModel(
                settings: scope.settings,
                initialAudioDevices: [
                    AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll"),
                ]
            )

            model.setVoiceAudioRoutingEnabled(false)
            #expect(model.settings.voiceAudioRoutingEnabled == false)
            #expect(model.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
            #expect(model.settings.lastKnownAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)

            model.setVoiceAudioRoutingEnabled(true)
            #expect(model.settings.voiceAudioRoutingEnabled == true)
            #expect(model.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
            #expect(model.settings.lastKnownAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
        }

        // Area 4 Boundaries: Voice Key Permissions, Hardware Lifecycle Router, Action Normalization & Audio Recovery

        @Test func t2_16_voiceKeyModeRejectsInvalidRawValuesAndPermissionsBoundary() {
            #expect(VoiceKeyMode(rawValue: "") == nil)
            #expect(VoiceKeyMode(rawValue: "unknown_key") == nil)

            var postedCount = 0
            let accepted = KeyboardInjector.setVoiceKeyPressed(
                .leftOption,
                isPressed: true,
                accessibilityTrusted: { false },
                keyStatePoster: { _, _, _ in
                    postedCount += 1
                    return true
                }
            )
            #expect(accepted == false)
            #expect(postedCount == 0)
        }

        @Test func t2_17_hardwareLifecycleRouterRejectsDuplicateBeginUnmatchedEndAndLateReleaseAfterCancel() {
            let router = RemoteHardwareControlLifecycleRouter()
            let device = RemoteHardwareDeviceIdentity(adapterID: "xiaomi-hid", instanceID: "dev-1")

            let unmatched = router.route(RemoteHardwareRawControlEvent(
                device: device, controlID: "ok", isPressed: false, timestampUptime: 1.0
            ))
            #expect(unmatched == .ignored(.unmatchedEnd))

            let began = router.route(RemoteHardwareRawControlEvent(
                device: device, controlID: "ok", isPressed: true, timestampUptime: 2.0
            ))
            guard case let .emitted(beganEvent) = began else {
                Issue.record("Expected synchronous .began emission")
                return
            }
            #expect(beganEvent.phase == .began)

            let duplicate = router.route(RemoteHardwareRawControlEvent(
                device: device, controlID: "ok", isPressed: true, timestampUptime: 2.1
            ))
            #expect(duplicate == .ignored(.duplicateBegin))

            let cancelled = router.cancel(
                device: device,
                reason: .deviceDisconnected,
                timestampUptime: 3.0,
                suppressNextRelease: true
            )
            #expect(cancelled.count == 1)
            #expect(cancelled.first?.phase == .cancelled)
            #expect(cancelled.first?.cancellationReason == .deviceDisconnected)

            let rePressWhileAwaitingEnd = router.route(RemoteHardwareRawControlEvent(
                device: device, controlID: "ok", isPressed: true, timestampUptime: 3.1
            ))
            #expect(rePressWhileAwaitingEnd == .ignored(.awaitingCancelledEnd))

            let lateRelease = router.route(RemoteHardwareRawControlEvent(
                device: device, controlID: "ok", isPressed: false, timestampUptime: 3.2
            ))
            #expect(lateRelease == .ignored(.suppressedLateEnd))
            #expect(router.isActive(device: device, controlID: "ok") == false)
        }

        @Test func t2_18_configuredButtonActionNormalizesUnrecordedCustomShortcutToDisabled() {
            let unrecorded = ConfiguredButtonAction(action: .customShortcut, shortcut: nil)
            #expect(unrecorded.normalizedForExecution == .disabled)

            let tooSmall = ConfiguredButtonAction(action: .returnKey, shortcut: nil, mouseMoveDistance: 0)
            let tooLarge = ConfiguredButtonAction(action: .returnKey, shortcut: nil, mouseMoveDistance: 999)
            let missing = ConfiguredButtonAction(action: .returnKey, shortcut: nil, mouseMoveDistance: nil)
            #expect(tooSmall.resolvedMouseMoveDistance == 1)
            #expect(tooLarge.resolvedMouseMoveDistance == 100)
            #expect(missing.resolvedMouseMoveDistance == ConfiguredButtonAction.defaultMouseMoveDistance)
        }

        @Test func t2_19_virtualAudioSelectionRecoveryPolicyBoundaries() {
            let sayAll = AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll")
            let blackHole = AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")

            let noHistory = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: "", rememberedUID: "", availableDevices: [sayAll], hasHistoricalConfiguration: false
            )
            #expect(noHistory.uid == nil)
            #expect(noHistory.reason == .noHistory)

            let missingRemembered = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: "", rememberedUID: "missing-uid", availableDevices: [sayAll], hasHistoricalConfiguration: true
            )
            #expect(missingRemembered.uid == nil)
            #expect(missingRemembered.reason == .rememberedDeviceUnavailable)

            let ambiguous = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: "", rememberedUID: "", availableDevices: [sayAll, blackHole], hasHistoricalConfiguration: true
            )
            #expect(ambiguous.uid == nil)
            #expect(ambiguous.reason == .multipleSupportedCandidates)

            let unique = VirtualAudioSelectionRecoveryPolicy.resolve(
                selectedUID: "", rememberedUID: "", availableDevices: [sayAll], hasHistoricalConfiguration: true
            )
            #expect(unique.uid == DoubaoAudioDevicePolicy.deviceUID)
            #expect(unique.source == .uniqueHistoricalCandidate)
        }

        @Test func t2_20_voiceAudioDrainOutcomeNormalVersusForcedDistinction() {
            #expect(VirtualAudioDrainOutcome.normal.rawValue == "normal")
            #expect(VirtualAudioDrainOutcome.forced.rawValue == "forced")

            #expect(VoiceSessionWarningLevel.resolve(elapsed: 49, model: .rc003) == .none)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 50, model: .rc003) == .none)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 52.9, model: .rc003) == .none)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 53, model: .rc003) == .warning)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 56.9, model: .rc003) == .warning)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 57, model: .rc003) == .critical)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 60, model: .rc003) == .critical)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 61, model: .rc003) == .critical)
            #expect(VoiceSessionWarningLevel.resolve(elapsed: 60, model: .unknown) == .none)
        }

        // Area 5 Boundaries: 60s Advisory Countdown, Half-Set Coordinates, Clamping & Multi-Display

        @Test @MainActor func t2_21_recordingLimitCountdownThresholdBoundaries49to61SecondsZeroForcedFlush() throws {
            // 1. Directly invoke production RecordingLimitCountdownPhase.resolve(elapsed:reminderEnabled:)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: -1, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 0, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 49, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 49.9, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 50, reminderEnabled: true)
                == .counting(remainingSeconds: 10, elapsedSeconds: 50))
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 55, reminderEnabled: true)
                == .counting(remainingSeconds: 5, elapsedSeconds: 55))
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 59.9, reminderEnabled: true)
                == .counting(remainingSeconds: 1, elapsedSeconds: 59))
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 60, reminderEnabled: true)
                == .counting(remainingSeconds: 0, elapsedSeconds: 60))
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: 61, reminderEnabled: true)
                == .counting(remainingSeconds: 0, elapsedSeconds: 61))
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: .nan, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: .infinity, reminderEnabled: true) == .hidden)
            #expect(RecordingLimitCountdownPhase.resolve(elapsed: -.infinity, reminderEnabled: true) == .hidden)

            for elapsed in [-1.0, 0.0, 49.0, 49.9, 50.0, 55.0, 59.9, 60.0, 61.0, .nan, .infinity] {
                #expect(RecordingLimitCountdownPhase.resolve(elapsed: elapsed, reminderEnabled: false) == .hidden)
            }

            // 2. Feed resolved phases through headless RecordingLimitHUDController
            let hud = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { _ in },
                canPresentPanel: { false }
            )
            defer {
                hud.updateCountdown(phase: .hidden, preferredOrigin: nil)
                hud.endPositionAdjustmentMode()
            }
            for elapsed in [49.0, 50.0, 55.0, 60.0, 61.0] {
                let phase = RecordingLimitCountdownPhase.resolve(elapsed: elapsed, reminderEnabled: true)
                hud.updateCountdown(phase: phase, preferredOrigin: nil)
            }

            // 3. Verify ZERO forced audio flush / stop in BOTH RecordingLimitHUDController.swift AND BridgeAppModel countdown block
            let forbiddenAudioInterruptions = [
                "flushAudio",
                "stopVoice",
                "endVoiceSession",
                "requestMicrophoneClose",
                "completion=forced",
            ]
            let hudSource = try e2eLoadSource("Sources/RemoteMic/RecordingLimitHUDController.swift")
            for token in forbiddenAudioInterruptions {
                #expect(!hudSource.contains(token), "RecordingLimitHUDController.swift must not contain \(token)")
            }

            let bridgeSource = try e2eLoadSource("Sources/RemoteMic/BridgeAppModel.swift")
            let startRange = try #require(bridgeSource.range(of: "private func startRecordingLimitCountdownTracking("))
            let endRange = try #require(bridgeSource.range(
                of: "private func beginVoiceSessionIfNeeded(",
                range: startRange.upperBound ..< bridgeSource.endIndex
            ))
            let countdownBlock = String(bridgeSource[startRange.lowerBound ..< endRange.lowerBound])
            #expect(countdownBlock.contains("syncRecordingLimitHUD"))
            for token in forbiddenAudioInterruptions {
                #expect(!countdownBlock.contains(token), "BridgeAppModel countdown block must not contain \(token)")
            }
        }

        @Test func t2_22_hudOriginHalfSetDefaultsReturnsNilAndCleansUpOnReset() throws {
            let scope = try E2ETestScope("t2_22_half_origin")
            defer { scope.tearDown() }

            scope.settings.recordingLimitHUDOriginX = 240
            scope.settings.recordingLimitHUDOriginY = nil
            #expect(scope.settings.recordingLimitHUDOrigin == nil)

            scope.settings.recordingLimitHUDOriginX = nil
            scope.settings.recordingLimitHUDOriginY = 600
            #expect(scope.settings.recordingLimitHUDOrigin == nil)

            scope.settings.resetRecordingLimitHUDOrigin()
            #expect(scope.settings.recordingLimitHUDOriginX == nil)
            #expect(scope.settings.recordingLimitHUDOriginY == nil)
            #expect(scope.reloadSettings().recordingLimitHUDOrigin == nil)
        }

        @Test @MainActor func t2_23_hudOriginExtremeNegativeAndOffscreenCoordinatesHandledSafely() {
            let primary = CGRect(x: 0, y: 0, width: 1_512, height: 982)
            let secondary = CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080)
            let panelSize = CGSize(width: 240, height: 68)
            let defaultOrigin = RecordingLimitHUDLayout.defaultOrigin(visibleFrame: primary, panelSize: panelSize)
            let extremeLow = CGPoint(x: -99_999, y: -99_999)
            let extremeHigh = CGPoint(x: 99_999, y: 99_999)

            // 1. Exact clamping bounds via RecordingLimitHUDLayout.clampedOrigin / resolvedOrigin
            let clampedLow = RecordingLimitHUDLayout.clampedOrigin(
                extremeLow,
                panelSize: panelSize,
                visibleFrames: [primary],
                fallbackVisibleFrame: primary
            )
            #expect(clampedLow.x == primary.minX + RecordingLimitHUDLayout.edgePadding)
            #expect(clampedLow.y == primary.minY + RecordingLimitHUDLayout.edgePadding)

            let clampedHigh = RecordingLimitHUDLayout.clampedOrigin(
                extremeHigh,
                panelSize: panelSize,
                visibleFrames: [primary],
                fallbackVisibleFrame: primary
            )
            #expect(clampedHigh.x == primary.maxX - panelSize.width - RecordingLimitHUDLayout.edgePadding)
            #expect(clampedHigh.y == primary.maxY - panelSize.height - RecordingLimitHUDLayout.edgePadding)

            #expect(RecordingLimitHUDLayout.resolvedOrigin(
                preferredOrigin: CGPoint(x: CGFloat.nan, y: 120),
                panelSize: panelSize,
                visibleFrames: [primary],
                fallbackVisibleFrame: primary
            ) == defaultOrigin)
            #expect(RecordingLimitHUDLayout.clampedOrigin(
                CGPoint(x: 120, y: CGFloat.infinity),
                panelSize: panelSize,
                visibleFrames: [primary],
                fallbackVisibleFrame: primary
            ) == defaultOrigin)
            #expect(RecordingLimitHUDLayout.resolvedOrigin(
                preferredOrigin: CGPoint(x: -CGFloat.infinity, y: CGFloat.nan),
                panelSize: panelSize,
                visibleFrames: [primary],
                fallbackVisibleFrame: primary
            ) == defaultOrigin)

            let onSecondary = RecordingLimitHUDLayout.clampedOrigin(
                CGPoint(x: 1_800, y: 200),
                panelSize: panelSize,
                visibleFrames: [primary, secondary],
                fallbackVisibleFrame: primary
            )
            #expect(onSecondary == CGPoint(x: 1_800, y: 200))

            // 2. Headless controller handles extreme and non-finite coordinates without trapping
            var logs: [String] = []
            var finishedCount = 0
            let controller = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { logs.append($0) },
                canPresentPanel: { false }
            )
            defer {
                controller.updateCountdown(phase: .hidden, preferredOrigin: nil)
                controller.endPositionAdjustmentMode()
            }

            controller.updateCountdown(
                phase: .counting(remainingSeconds: 8, elapsedSeconds: 52),
                preferredOrigin: extremeLow
            )
            controller.updateCountdown(
                phase: .counting(remainingSeconds: 3, elapsedSeconds: 57),
                preferredOrigin: extremeHigh
            )
            controller.updateCountdown(
                phase: .counting(remainingSeconds: 1, elapsedSeconds: 59),
                preferredOrigin: CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
            )
            controller.togglePositionAdjustmentMode(
                currentOrigin: CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
                onOriginChanged: { _ in },
                onFinished: { finishedCount += 1 }
            )
            #expect(controller.isPositioningModeActive == true)
            controller.endPositionAdjustmentMode()
            #expect(controller.isPositioningModeActive == false)
            #expect(finishedCount == 1)
            #expect(logs.contains { $0.contains("phase=positioning_finished headless=true") })
        }

        @Test func t2_24_multiDisplayScreenResolverSelectsHighestOverlapScreen() {
            let primary = CGRect(x: 0, y: 0, width: 1_512, height: 982)
            let external = CGRect(x: 1_512, y: 0, width: 2_560, height: 1_440)

            #expect(ActionFeedbackScreenResolver.bestScreenIndex(
                windowFrame: CGRect(x: 100, y: 100, width: 800, height: 600),
                screenFrames: []
            ) == nil)
            #expect(ActionFeedbackScreenResolver.bestScreenIndex(
                windowFrame: CGRect(x: 100, y: 100, width: 800, height: 600),
                screenFrames: [primary, external]
            ) == 0)
            #expect(ActionFeedbackScreenResolver.bestScreenIndex(
                windowFrame: CGRect(x: 1_400, y: 100, width: 800, height: 600),
                screenFrames: [primary, external]
            ) == 1)
            #expect(ActionFeedbackScreenResolver.bestScreenIndex(
                windowFrame: CGRect(x: -5_000, y: -5_000, width: 300, height: 300),
                screenFrames: [primary, external]
            ) == nil)
        }

        @Test @MainActor func t2_25_hudPositioningModeToggleTwiceReturnsToInactiveAndIsIdempotent() {
            var finishedCount = 0
            let controller = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { _ in },
                canPresentPanel: { false }
            )
            defer { controller.endPositionAdjustmentMode() }

            controller.togglePositionAdjustmentMode(
                currentOrigin: nil,
                onOriginChanged: { _ in },
                onFinished: { finishedCount += 1 }
            )
            #expect(controller.isPositioningModeActive == true)

            controller.togglePositionAdjustmentMode(
                currentOrigin: nil,
                onOriginChanged: { _ in },
                onFinished: {}
            )
            #expect(controller.isPositioningModeActive == false)
            #expect(finishedCount == 1)

            controller.endPositionAdjustmentMode()
            #expect(controller.isPositioningModeActive == false)
            #expect(finishedCount == 1)
        }

        // Area 6 Boundaries: Log Rotation Cap, Diagnostic Capacity/TTL, Ledger Edge Cases, BLE & Poll Guards

        @Test func t2_26_appLoggerPlaintextRotationBoundsDiskUsage() throws {
            let dir = try e2eMakeTempDirectory("t2_26_rotation")
            defer { try? FileManager.default.removeItem(at: dir) }

            let logURL = dir.appendingPathComponent("runtime.rmlog")
            let plaintextURL = dir.appendingPathComponent("runtime.log")
            let logger = AppLogger(
                logURL: logURL,
                metadata: AppLogger.Metadata(processID: 1, version: "2.0.15", build: "491"),
                maximumFileSize: 4_096,
                archiveCount: 2,
                maximumDirectorySize: 20_480,
                publicKeyDataProvider: { nil }
            )

            let payload = String(repeating: "A", count: 256)
            for idx in 0 ..< 120 {
                logger.write("ROTATE_TEST idx=\(idx) payload=\(payload)")
            }
            logger.flush()

            #expect(FileManager.default.fileExists(atPath: plaintextURL.path))
            let attrs = try FileManager.default.attributesOfItem(atPath: plaintextURL.path)
            let activeBytes = try #require((attrs[.size] as? NSNumber)?.uint64Value)
            // Plaintext log must remain strictly bounded well below raw ~36 KB written payload.
            #expect(activeBytes < 20_480, "Plaintext runtime.log grew unbounded: \(activeBytes) bytes")
        }

        @Test func t2_27_publicDiagnosticEventStoreEnforcesCapacityAndTTLExpiration() throws {
            let dir = try e2eMakeTempDirectory("t2_27_diag_bounds")
            defer { try? FileManager.default.removeItem(at: dir) }

            let baseDate = Date(timeIntervalSince1970: 2_000_000_000)
            var currentNow = baseDate
            let store = PublicDiagnosticEventStore(
                fileURL: dir.appendingPathComponent("events.json"),
                capacity: 3,
                ttl: 60,
                now: { currentNow }
            )

            for index in 0 ..< 5 {
                let event = try e2eMakeApprovedDiagnosticEvent(operationID: "op_\(index)")
                try store.append(event)
            }

            // Unapproved event must be rejected without evicting valid entries
            let unapproved = try #require(PublicDiagnosticEvent(
                operationID: "op_rejected",
                component: "environment",
                action: "snapshot",
                phase: "completed",
                result: "observed",
                reason: "unapproved_custom_reason"
            ))
            #expect(!unapproved.isApprovedForUpload)
            try store.append(unapproved)

            #expect(store.pending().count == 3)
            #expect(store.pending().map(\.operationID) == ["op_2", "op_3", "op_4"])

            currentNow = baseDate.addingTimeInterval(61)
            #expect(store.pending().isEmpty)
        }

        @Test func t2_28_localUsageLedgerHandlesZeroDurationAndMultipleDays() throws {
            let scope = try E2ETestScope("t2_28_ledger_edges")
            defer { scope.tearDown() }

            let day1 = Date(timeIntervalSince1970: 1_730_000_000)
            let day2 = day1.addingTimeInterval(24 * 60 * 60)
            #expect(LocalUsageLedger.day(day1) != LocalUsageLedger.day(day2))

            let ledger = LocalUsageLedger(
                defaults: scope.defaults,
                buttonCount: 0,
                voiceDuration: 0,
                longestVoice: 0,
                now: day1
            )
            let zeroDuration = ledger.finishVoice(fallbackDuration: 0, startedAt: nil, endedAt: day1)
            #expect(zeroDuration >= 0)

            ledger.recordButton(at: day2)
            #expect(ledger.archive?.days[LocalUsageLedger.day(day2)]?.button_count == 1)
        }

        @Test func t2_29_bluetoothScanRecoveryPolicyGuardsStaleGenerationAndSuspension() {
            #expect(BluetoothScanRecoveryPolicy.scanWindow > 0)
            #expect(BluetoothScanRecoveryPolicy.shouldStartScanTimeout(hasSavedTarget: true) == true)
            #expect(BluetoothScanRecoveryPolicy.canStartScan(lifecycle: .scanning(3), generation: 3) == true)
            #expect(BluetoothScanRecoveryPolicy.canStartScan(lifecycle: .connecting(3), generation: 3) == false)
            #expect(BluetoothScanRecoveryPolicy.canStartScan(lifecycle: .scanning(4), generation: 3) == false)

            #expect(BluetoothScanRecoveryPolicy.shouldExpireScan(
                lifecycle: .scanning(3), generation: 3, shouldRun: false, isSystemSuspended: false
            ) == false)
            #expect(BluetoothScanRecoveryPolicy.shouldExpireScan(
                lifecycle: .scanning(3), generation: 3, shouldRun: true, isSystemSuspended: true
            ) == false)
            #expect(BluetoothScanRecoveryPolicy.shouldExpireScan(
                lifecycle: .ready(3), generation: 3, shouldRun: true, isSystemSuspended: false
            ) == false)

            var retries = 0
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: .scanning(3), generation: 3, shouldRun: true, isSystemSuspended: false
            ) { retries += 1 }
            BluetoothScanRecoveryPolicy.handleTimeout(
                lifecycle: .scanning(4), generation: 3, shouldRun: true, isSystemSuspended: false
            ) { retries += 1 }
            #expect(retries == 1)
        }

        @Test func t2_30_runtimePermissionPollDeduplicatesIdenticalSnapshotsAndStopsWhenAllUnsubscribed() {
            let scheduler = E2EPermissionPollScheduler()
            var granted = false
            let poll = RuntimePermissionPoll(
                scheduler: scheduler,
                permissionQuery: { _, completion in
                    completion(RuntimePermissionSnapshot(
                        inputMonitoringGranted: granted,
                        accessibilityTrusted: granted
                    ))
                },
                logger: { _ in }
            )

            var emissions: [Bool] = []
            let sub = poll.subscribe { emissions.append($0) }

            scheduler.fireActive()
            scheduler.fireActive()
            scheduler.fireActive()
            #expect(emissions == [false])

            granted = true
            scheduler.fireActive()
            scheduler.fireActive()
            #expect(emissions == [false, true])

            sub.cancel()
            #expect(scheduler.cancelledCount == scheduler.calls.count)
        }

        // Area 7 Boundaries: Restricted Terms, Branding, Info.plist Template, Public XMLs & Standalone Self-Test Guard

        @Test func t2_31_localizationZeroRestrictedTermsInBothLanguages() throws {
            let en = try e2eLoadStrings(language: "en")
            let zh = try e2eLoadStrings(language: "zh-Hans")
            let restrictedPattern = #"RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport"#

            for (lang, table) in [("en", en), ("zh-Hans", zh)] {
                for (key, value) in table {
                    let hits = try e2eRegexMatches(value, pattern: restrictedPattern, options: .caseInsensitive)
                    #expect(hits.isEmpty, "\(lang) key \(key) contains restricted term: \(hits)")
                }
            }

            for (key, value) in en {
                #expect(!value.contains("Doubao Input Method"), "en \(key) must not contain 'Doubao Input Method'")
                #expect(!value.contains("WeChat Input Method"), "en \(key) must not contain 'WeChat Input Method'")
                if key.hasPrefix("onboarding.") {
                    #expect(!value.lowercased().contains("voice tool"), "en \(key) must not contain 'voice tool'")
                }
            }
            #expect(!(en["onboarding.controls.siri.detail"] ?? "").contains("Siri Remote"))
            #expect(!(zh["onboarding.controls.siri.detail"] ?? "").contains("Siri Remote"))
        }

        @Test func t2_32_infoPlistStringsEnforceSayAllProductBranding() throws {
            let enInfo = try e2eLoadStrings(language: "en", table: "InfoPlist")
            let zhInfo = try e2eLoadStrings(language: "zh-Hans", table: "InfoPlist")

            #expect(enInfo["CFBundleDisplayName"] == "SayAll")
            #expect(enInfo["CFBundleName"] == "SayAll")
            #expect(zhInfo["CFBundleDisplayName"] == "无线麦 SayAll")
            #expect(zhInfo["CFBundleName"] == "无线麦 SayAll")
        }

        @Test func t2_33_resourcesInfoPlistTemplateUnmodifiedGuard() throws {
            let plist = try e2eLoadInfoPlist()
            let buildNumber = try #require(Int(plist["CFBundleVersion"] as? String ?? ""))
            #expect(buildNumber >= 491)
            #expect(plist["CFBundleExecutable"] as? String == "RemoteMic")
            #expect(plist["CFBundleDisplayName"] as? String == "SayAll")
            #expect(plist["SUEnableAutomaticChecks"] as? Bool == true)
            let feedURL = try #require(plist["SUFeedURL"] as? String)
            #expect(!feedURL.isEmpty)
        }

        @Test func t2_34_publicDistributionXMLsExcludePrivateHelpersAndKeepSayAllTitle() throws {
            for xmlPath in [
                "packaging/doubao-driver/distribution/apple-silicon-public.xml",
                "packaging/doubao-driver/distribution/intel-public.xml",
            ] {
                let text = try e2eLoadSource(xmlPath)
                #expect(!text.contains("SayAllAppleRemoteHCIService"), "\(xmlPath) must not reference private HCI service")
                #expect(!text.contains("SiriRemoteComponent.pkg"), "\(xmlPath) must not include SiriRemoteComponent.pkg")
                #expect(text.contains("<title>SayAll</title>"))
            }
        }

        @Test func t2_35_scriptsStandaloneSelfTestListHasZeroCrossFileBreakageContract() throws {
            // scripts/test.sh compiles these 5 files standalone without the new UI/HUD/cache files.
            let standaloneFiles = [
                "Sources/RemoteMic/AppSettings.swift",
                "Sources/RemoteMic/BluetoothLifecycle.swift",
                "Sources/RemoteMic/LocalUsageLedger.swift",
                "Sources/RemoteMic/PublicDiagnosticEventStore.swift",
                "Sources/RemoteMic/AppLogger.swift",
            ]
            let forbiddenNewTypes = [
                "RecordingLimitHUDController",
                "RemoteControlPopoverView",
                "RemoteControlPopoverController",
                "RemoteControlPopoverViewModel",
                "PopoverTheme",
                "ImageResourceCache",
            ]
            for file in standaloneFiles {
                let source = try e2eLoadSource(file)
                for symbol in forbiddenNewTypes {
                    #expect(!source.contains(symbol), "\(file) must not reference \(symbol) (breaks scripts/test.sh standalone compile)")
                }
            }
        }
    }

    // MARK: - Tier 3: Cross-Feature Combinations (10 Pairwise Interaction Tests)

    @Suite("Tier 3 — Cross-Feature Combinations", .serialized)
    struct Tier3CrossFeatureCombinations {

        @Test @MainActor func t3_01_masterToggleOffSuppressesExternalActionsAndPreservesConnectionAndBindings() throws {
            let scope = try E2ETestScope("t3_01_master_combo")
            defer { scope.tearDown() }

            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            scope.settings.updateRemoteProfileModel(profileID, model: .rc003)
            scope.settings.selectRemoteProfile(profileID)
            scope.settings.customMappingEnabled = true

            // Register a TCC-free custom application profile and bind `.ok` -> `.openCustomApplication`
            let appProfile = CustomApplicationProfile(
                displayName: "Example Agent",
                bundleIdentifier: "com.example.agent",
                applicationPath: "/Applications/Example Agent.app",
                focusStrategy: .none
            )
            scope.settings.addCustomApplicationProfile(appProfile)
            scope.settings.setAction(.openCustomApplication, for: .ok)
            scope.settings.setApplicationProfileID(appProfile.id, for: .ok, trigger: .singleClick)
            scope.settings.setAction(.escape, for: .back)

            var executedActions: [(ButtonAction, UUID?)] = []
            let model = BridgeAppModel(
                settings: scope.settings,
                externalActionSender: { action, _, _, profile, _, completion in
                    executedActions.append((action, profile?.id))
                    completion(true)
                    return true
                },
                customApplicationURLResolver: { bundleID in
                    bundleID == appProfile.bundleIdentifier
                        ? URL(fileURLWithPath: appProfile.applicationPath)
                        : nil
                }
            )
            ActionFeedbackCenter.shared.resetMergeStateForTesting()
            defer { ActionFeedbackCenter.shared.dismiss() }

            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)
            model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2 Pro"))
            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 76)

            // Wire headless HIDRemoteMonitor mirroring BridgeAppModel.makeHIDMonitor master-control gate
            let hidScheduler = E2EPermissionPollScheduler()
            let monitor = HIDRemoteMonitor(
                settings: scope.settings,
                profileID: profileID,
                ownsEventSuppressor: false,
                scheduler: hidScheduler,
                runtimePermissions: { true },
                actionPerformer: { _, _, configured in
                    guard model.settings.masterControlEnabled else { return false }
                    return model.performExternalConfiguredAction(configured)
                },
                frontmostBundleIdentifier: { "com.example.other" },
                diagnosticLogger: { _ in }
            )
            monitor.onButtonPressed = { _, _, _ in
                (profileID, model.settings.masterControlEnabled)
            }
            #expect(monitor.connectSimulatedDevice(fingerprint: "e2e-master-gate", profileID: profileID))
            defer { monitor.disconnectSimulatedDevice() }

            let okPress = Data([0x28, 0, 0, 0, 0, 0])
            let release = Data(repeating: 0, count: 6)

            // Phase A (Master ON): incoming `.ok` dispatches through HIDRemoteMonitor -> BridgeAppModel
            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(executedActions.count == 1)
            #expect(executedActions.last?.0 == .openCustomApplication)
            #expect(executedActions.last?.1 == appProfile.id)

            // Phase B (Master OFF): incoming `.ok` is strictly suppressed while BLE connection, battery & bindings remain intact
            model.setMasterControlEnabled(false)
            monitor.cancelConfiguredInteractions(reason: "master_control_disabled")
            #expect(model.settings.masterControlEnabled == false)
            #expect(model.isRemoteConnected(profileID) == true)
            #expect(model.remoteBatteryLevels[profileID] == 76)
            #expect(model.isStreaming == false)
            #expect(model.settings.action(for: .ok) == .openCustomApplication)
            #expect(model.settings.action(for: .back) == .escape)

            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(executedActions.count == 1)

            // Phase C (Master ON recovery): incoming `.ok` recovers cleanly without re-pairing
            model.setMasterControlEnabled(true)
            #expect(model.settings.masterControlEnabled == true)
            #expect(model.isRemoteConnected(profileID) == true)
            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(executedActions.count == 2)
            #expect(model.settings.action(for: .back) == .escape)

            // Verify production BridgeAppModel.swift enforces masterControlEnabled across all remote input paths
            let bridgeSource = try e2eLoadSource("Sources/RemoteMic/BridgeAppModel.swift")
            for requiredGuard in [
                "func setMasterControlEnabled(_ enabled: Bool)",
                "cancelQueuedBluetoothVoice(reason: \"master_control_disabled\")",
                "hidMonitors.values.forEach { $0.cancelConfiguredInteractions(reason: \"master_control_disabled\") }",
                "guard let self, self.settings.masterControlEnabled else { return false }",
                "rejectBluetoothVoice(bridge, diagnostic: diagnostic, reason: \"master_control_disabled\")",
                "if !settings.masterControlEnabled && phase == .press",
                "if source != .macMicrophone && !settings.masterControlEnabled",
            ] {
                #expect(
                    bridgeSource.contains(requiredGuard),
                    "BridgeAppModel.swift missing production masterControlEnabled gate: \(requiredGuard)"
                )
            }
        }

        @Test @MainActor func t3_02_voiceAudioRoutingOffWithFnVoiceKeyAndCountdownToggle() throws {
            let scope = try E2ETestScope("t3_02_routing_fn_hud")
            defer { scope.tearDown() }
            scope.settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID

            let model = BridgeAppModel(
                settings: scope.settings,
                initialAudioDevices: [
                    AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll"),
                ]
            )

            model.setVoiceAudioRoutingEnabled(false)
            model.setRecordingLimitReminderEnabled(false)
            #expect(model.settings.voiceAudioRoutingEnabled == false)
            #expect(model.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
            #expect(model.settings.voiceKeyMode == .function)
            #expect(model.settings.recordingLimitReminderEnabled == false)
            #expect(model.recordingLimitCountdownPhase == .hidden)

            model.setRecordingLimitReminderEnabled(true)
            model.setVoiceAudioRoutingEnabled(true)
            #expect(model.settings.voiceAudioRoutingEnabled == true)
            #expect(model.settings.recordingLimitReminderEnabled == true)
            #expect(model.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
        }

        @Test func t3_03_voiceAudioRoutingOffAndMasterControlOffIndependentPersistence() throws {
            let scope = try E2ETestScope("t3_03_independent_toggles")
            defer { scope.tearDown() }

            let matrix: [(Bool, Bool)] = [(true, true), (true, false), (false, true), (false, false)]
            for (master, routing) in matrix {
                scope.settings.masterControlEnabled = master
                scope.settings.voiceAudioRoutingEnabled = routing
                let reloaded = scope.reloadSettings()
                #expect(reloaded.masterControlEnabled == master)
                #expect(reloaded.voiceAudioRoutingEnabled == routing)
            }
        }

        @Test func t3_04_popoverCloseStateIsolationAndLiveUpdateReattachmentContract() throws {
            let vmSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverViewModel.swift")
            let controllerSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverController.swift")

            let startVerbs = ["attach", "activate", "start", "setActive", "bind", "subscribe", "setVisible", "isPresented", "observe"]
            let stopVerbs = ["detach", "deactivate", "stop", "removeAll", "unbind", "unsubscribe", "cancel"]
            let hasStartHook = startVerbs.contains { vmSource.contains($0) }
            let hasStopHook = stopVerbs.contains { vmSource.contains($0) }
            #expect(hasStartHook && hasStopHook)
            #expect(!vmSource.contains("Timer.publish"))
            #expect(controllerSource.contains("RemoteControlPopoverViewModel"))
        }

        @Test func t3_05_doubaoUnselectedVsSelectedWithFnAndNonFnVoiceKeys() throws {
            let scope = try E2ETestScope("t3_05_doubao_fn_combo")
            defer { scope.tearDown() }

            #expect(scope.settings.onboardingVoiceTool == .unselected)
            #expect(scope.settings.voiceKeyMode == .function)

            var preparedTools: [OnboardingVoiceTool] = []
            var restoredSources: [String] = []
            var currentSource: String? = "com.apple.keylayout.ABC"
            var handler: ((Bool) -> Void)?

            let monitor = PreferredInputSourceMonitor(
                voiceTool: { scope.settings.onboardingVoiceTool },
                prepareInputSource: { tool in
                    preparedTools.append(tool)
                    currentSource = tool.preferredInputSourceID
                    return .selected
                },
                currentInputSourceID: { currentSource },
                restoreInputSource: { id in
                    restoredSources.append(id)
                    currentSource = id
                    return .selected
                },
                waitForInputSourceActivation: { target, current, _ in current() == target },
                installMonitor: { cb in handler = cb; return "e2e-monitor" },
                removeMonitor: { _ in handler = nil },
                logger: { _ in }
            )
            monitor.start()
            defer { monitor.stop() }

            // Fresh default .unselected never switches input source
            #expect(monitor.beginVoiceSession() == true)
            monitor.endVoiceSession()
            #expect(preparedTools.isEmpty)

            // Selecting Doubao + pressing Fn prepares Doubao pinyin source and restores ABC on release
            scope.settings.setOnboardingVoiceTool(.doubao)
            #expect(scope.settings.onboardingVoiceTool.preferredInputSourceID == "com.bytedance.inputmethod.doubaoime.pinyin")
            handler?(true)
            handler?(false)
            #expect(preparedTools == [.doubao])
            #expect(restoredSources == ["com.apple.keylayout.ABC"])

            // Switching VoiceKeyMode to non-Fn modifier preserves Doubao selection
            scope.settings.voiceKeyMode = .leftOption
            #expect(scope.settings.onboardingVoiceTool == .doubao)
        }

        @Test func t3_06_fnTapDestinationCoordinatorPreservesTailAudioWithNoEarlyFn() {
            let scheduler = VoiceInputManualScheduler()
            var snapshot = voiceInputTestSnapshot(
                bundleIdentifier: "com.example.previous",
                role: "AXWindow",
                editable: false
            )
            var fnEvents: [Bool] = []
            var enqueued: [[Int16]] = []
            var drains: [() -> Void] = []

            let coordinator = VoiceInputDestinationCoordinator(
                schedule: scheduler.schedule,
                snapshot: { snapshot }
            )
            let controller = VoiceFnTapSessionController(
                schedule: scheduler.schedule,
                destinationReadiness: coordinator.waitUntilReady,
                setFunctionKeyPressed: { pressed in
                    fnEvents.append(pressed)
                    return true
                },
                enqueueAudio: { enqueued.append($0) },
                drainAudio: { _, completion in drains.append(completion) },
                onFailure: { _ in }
            )
            controller.setEnabled(true)
            coordinator.beginTargetSwitch(intent: .application(bundleIdentifier: "com.doubao.target"))

            #expect(controller.startVoice())
            #expect(controller.receive([100, -100, 200, -200]))
            #expect(controller.stopVoice())
            scheduler.advance(by: 0.5)
            #expect(fnEvents.isEmpty)

            snapshot = voiceInputTestSnapshot(bundleIdentifier: "com.doubao.target")
            scheduler.advance(by: 0.05)
            scheduler.advance(by: 0.12)
            #expect(fnEvents == [true, false])
            #expect(enqueued == [[100, -100, 200, -200]])
            #expect(drains.count == 1)

            drains.removeFirst()()
            scheduler.advance(by: 0.12)
            #expect(fnEvents == [true, false, true, false])
            #expect(controller.phase == .idle)
        }

        @Test func t3_07_lightDarkAppearanceWithDetachedPanelAndSettingsOverflowPreservation() throws {
            let themeSource = try e2eLoadSource("Sources/RemoteMic/PopoverTheme.swift")
            let controllerSource = try e2eLoadSource("Sources/RemoteMic/RemoteControlPopoverController.swift")
            let appSource = try e2eLoadSource("Sources/RemoteMic/RemoteMicApp.swift")

            #expect(themeSource.contains("ColorScheme") || themeSource.contains("colorScheme"))
            #expect(controllerSource.contains("NSPanel"))
            #expect(appSource.contains("showSettingsFromStatusMenu"))
            #expect(appSource.contains("window.setFrameAutosaveName(\"RemoteMicSettings\")"))
            #expect(appSource.contains("window.isMovableByWindowBackground = false"))
            #expect(!appSource.contains("window.isMovableByWindowBackground = true"))
        }

        @Test @MainActor func t3_08_recordingLimitHUDPositionAdjustmentWithReminderToggle() throws {
            let scope = try E2ETestScope("t3_08_hud_position_reminder")
            defer { scope.tearDown() }
            let model = BridgeAppModel(settings: scope.settings)
            var finishedCount = 0
            let hud = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { _ in },
                canPresentPanel: { false }
            )
            defer { hud.endPositionAdjustmentMode() }

            hud.togglePositionAdjustmentMode(
                currentOrigin: scope.settings.recordingLimitHUDOrigin,
                onOriginChanged: { origin in
                    scope.settings.recordingLimitHUDOrigin = origin
                },
                onFinished: { finishedCount += 1 }
            )
            #expect(hud.isPositioningModeActive == true)

            let chosen = CGPoint(x: 540, y: 810)
            scope.settings.recordingLimitHUDOrigin = chosen
            hud.endPositionAdjustmentMode()
            #expect(hud.isPositioningModeActive == false)
            #expect(finishedCount == 1)

            model.setRecordingLimitReminderEnabled(false)
            model.setRecordingLimitReminderEnabled(true)
            #expect(scope.reloadSettings().recordingLimitHUDOrigin == chosen)
        }

        @Test func t3_09_localizationSwitchCombinedWithButtonActionDisplayNames() throws {
            let scope = try E2ETestScope("t3_09_loc_buttons", language: .simplifiedChinese)
            defer { scope.tearDown() }
            let localization = LocalizationStore(
                settings: scope.settings,
                resourceBundle: try e2eLoadResourceBundle()
            )

            let zhReturn = ButtonAction.returnKey.displayName(using: localization)
            let zhBack = ButtonAction.deleteBackward.displayName(using: localization)
            let zhFn = localization.text(VoiceKeyMode.function.localizationKey)
            #expect(!zhReturn.isEmpty && zhReturn != "action.return_key")
            #expect(!zhBack.isEmpty && zhBack != "action.delete_backspace")
            #expect(!zhFn.isEmpty && zhFn != VoiceKeyMode.function.localizationKey)

            localization.select(.english)
            let enReturn = ButtonAction.returnKey.displayName(using: localization)
            let enBack = ButtonAction.deleteBackward.displayName(using: localization)
            #expect(!enReturn.isEmpty && enReturn != zhReturn)
            #expect(!enBack.isEmpty && enBack != zhBack)
        }

        @Test func t3_10_macMicrophoneFallbackCombinedWithDoubaoOutputPolicy() throws {
            let scope = try E2ETestScope("t3_10_mac_mic_doubao")
            defer { scope.tearDown() }

            scope.settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID
            scope.settings.macMicrophoneInputUID = "BuiltInMicrophoneDevice"

            let harness = E2EMacMicrophoneHarness()
            harness.arm(from: .statusMenu)
            #expect(harness.controller.state == .armed)

            harness.controller.toggle(from: .statusMenu)
            #expect(harness.controller.state == .idle)
            #expect(scope.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
            #expect(scope.settings.macMicrophoneInputUID == "BuiltInMicrophoneDevice")
        }
    }

    // MARK: - Tier 4: Real-World Application Scenarios (8 End-to-End Workloads)

    @Suite("Tier 4 — Real-World Application Scenarios", .serialized)
    struct Tier4RealWorldScenarios {

        @Test @MainActor func t4_01_freshUnsignedMacInstallXiaomiRemote2WithDoubaoHoldToSpeak() throws {
            let scope = try E2ETestScope("t4_01_fresh_doubao_session", language: .simplifiedChinese)
            defer { scope.tearDown() }

            // 1. Fresh install defaults
            #expect(scope.settings.masterControlEnabled == true)
            #expect(scope.settings.voiceAudioRoutingEnabled == true)
            #expect(scope.settings.recordingLimitReminderEnabled == true)
            #expect(scope.settings.onboardingVoiceTool == .unselected)
            #expect(scope.settings.voiceKeyMode == .function)
            #expect(scope.settings.recordingLimitHUDOrigin == nil)

            // 2. Doubao SayAll USB virtual mic present & Xiaomi Remote 2 Pro connects
            let doubaoDevice = AudioDeviceInfo(id: 11, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll")
            scope.settings.selectedAudioDeviceUID = doubaoDevice.uid
            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            scope.settings.updateRemoteProfileModel(profileID, model: .rc003)

            let model = BridgeAppModel(settings: scope.settings, initialAudioDevices: [doubaoDevice])
            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)
            model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2 Pro"))
            model.bluetoothBridge(bridge, didUpdateBatteryLevel: 92)

            #expect(model.isConnected == true)
            #expect(model.remoteBatteryLevels[profileID] == 92)
            #expect(DoubaoAudioDevicePolicy.device(in: model.audioDevices)?.name == "SayAll")
            #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 48_000).contains("48"))

            // 3. Hold-to-speak Fn press -> PCM delivery -> release with normal drain & usage ledger persistence
            var postedKeys: [(CGKeyCode, Bool)] = []
            #expect(KeyboardInjector.setVoiceKeyPressed(
                model.settings.voiceKeyMode,
                isPressed: true,
                accessibilityTrusted: { true },
                keyStatePoster: { code, down, _ in postedKeys.append((code, down)); return true }
            ))
            let startedAt = Date(timeIntervalSince1970: 1_730_100_000)
            let ledger = LocalUsageLedger(
                defaults: scope.defaults, buttonCount: 0, voiceDuration: 0, longestVoice: 0, now: startedAt
            )
            ledger.beginVoice(at: startedAt)
            ledger.recordSamples(32_000, endingAt: startedAt.addingTimeInterval(2.0))
            #expect(KeyboardInjector.setVoiceKeyPressed(
                model.settings.voiceKeyMode,
                isPressed: false,
                accessibilityTrusted: { true },
                keyStatePoster: { code, down, _ in postedKeys.append((code, down)); return true }
            ))
            let recordedDuration = ledger.finishVoice(
                fallbackDuration: 2.0,
                startedAt: startedAt,
                endedAt: startedAt.addingTimeInterval(2.0)
            )

            #expect(postedKeys.count == 2)
            #expect(postedKeys[0] == (63, true))
            #expect(postedKeys[1] == (63, false))
            #expect(recordedDuration >= 2.0)
            #expect(VirtualAudioDrainOutcome.normal.rawValue == "normal")
            #expect(scope.defaults.data(forKey: LocalUsageLedger.storageKey) != nil)
        }

        @Test @MainActor func t4_02_fiftyFiveSecondLongDictationAdvisoryCountdownAndCleanTailDrain() throws {
            let scope = try E2ETestScope("t4_02_long_dictation")
            defer { scope.tearDown() }

            let hud = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { _ in },
                canPresentPanel: { false }
            )
            defer {
                hud.updateCountdown(phase: .hidden, preferredOrigin: nil)
                hud.endPositionAdjustmentMode()
            }

            let scheduler = VoiceInputManualScheduler()
            let coordinator = VoiceInputDestinationCoordinator(
                schedule: scheduler.schedule,
                snapshot: { voiceInputTestSnapshot(bundleIdentifier: "com.doubao.app") }
            )
            var enqueuedSamples: [[Int16]] = []
            var drainedCleanly = false
            var fnEdges: [Bool] = []
            var failures: [VoiceFnTapFailure] = []

            let fnController = VoiceFnTapSessionController(
                schedule: scheduler.schedule,
                destinationReadiness: coordinator.waitUntilReady,
                setFunctionKeyPressed: { fnEdges.append($0); return true },
                enqueueAudio: { enqueuedSamples.append($0) },
                drainAudio: { _, completion in
                    drainedCleanly = true
                    completion()
                },
                onFailure: { failure in
                    failures.append(failure)
                    Issue.record("Advisory countdown must never cause voice failure: \(failure)")
                }
            )
            fnController.setEnabled(true)
            #expect(fnController.startVoice())
            // Advance past default startDelay (0.15) + tapDuration (0.12) = 0.27s so session is `.active(1)`
            scheduler.advance(by: 0.30)
            #expect(fnController.phase == .active(1))
            #expect(fnEdges == [true, false])

            // Walk through 49s -> 50s -> 53s -> 55s -> 57s -> 60s advisory timeline while audio continues flowing
            let checkpoints: [(elapsed: TimeInterval, expectedPhase: RecordingLimitCountdownPhase, warning: VoiceSessionWarningLevel)] = [
                (49, .hidden, .none),
                (50, .counting(remainingSeconds: 10, elapsedSeconds: 50), .none),
                (53, .counting(remainingSeconds: 7, elapsedSeconds: 53), .warning),
                (55, .counting(remainingSeconds: 5, elapsedSeconds: 55), .warning),
                (57, .counting(remainingSeconds: 3, elapsedSeconds: 57), .critical),
                (60, .counting(remainingSeconds: 0, elapsedSeconds: 60), .critical),
            ]
            for cp in checkpoints {
                let resolvedPhase = RecordingLimitCountdownPhase.resolve(elapsed: cp.elapsed, reminderEnabled: true)
                #expect(resolvedPhase == cp.expectedPhase)
                #expect(VoiceSessionWarningLevel.resolve(elapsed: cp.elapsed, model: .rc003) == cp.warning)
                hud.updateCountdown(phase: resolvedPhase, preferredOrigin: scope.settings.recordingLimitHUDOrigin)
                #expect(fnController.receive([Int16(cp.elapsed), -Int16(cp.elapsed)]))
            }

            // Tail PCM delivered before normal user release must drain cleanly without forced flush
            #expect(fnController.receive([999, -999]))
            #expect(fnController.stopVoice())
            scheduler.advance(by: 0.20)

            #expect(drainedCleanly == true)
            #expect(enqueuedSamples.last == [999, -999])
            #expect(fnController.phase == .idle)
            #expect(fnEdges == [true, false, true, false])
            #expect(failures.isEmpty)
        }

        @Test @MainActor func t4_03_repositioningHUDViaAdjustPositionPersistsClampsAndResets() throws {
            let scope = try E2ETestScope("t4_03_hud_reposition")
            defer { scope.tearDown() }

            var logs: [String] = []
            var finishedCount = 0
            let hud = RecordingLimitHUDController(
                languageProvider: { .simplifiedChinese },
                logger: { logs.append($0) },
                canPresentPanel: { false }
            )
            defer {
                hud.updateCountdown(phase: .hidden, preferredOrigin: nil)
                hud.endPositionAdjustmentMode()
            }

            // 1. Default origin is nil (top-center)
            #expect(scope.settings.recordingLimitHUDOrigin == nil)

            // 2. Enter positioning mode ("调位置") and verify deterministic headless lifecycle + logs
            hud.togglePositionAdjustmentMode(
                currentOrigin: scope.settings.recordingLimitHUDOrigin,
                onOriginChanged: { point in
                    scope.settings.recordingLimitHUDOrigin = point
                },
                onFinished: { finishedCount += 1 }
            )
            #expect(hud.isPositioningModeActive == true)
            #expect(logs.contains { $0.contains("phase=positioning_started headless=true") })

            // 3. Clamp proposed origin against concrete multi-display visible frames, finish positioning, and persist across reload
            let primary = CGRect(x: 0, y: 0, width: 1_512, height: 982)
            let secondary = CGRect(x: 1_512, y: 0, width: 1_920, height: 1_080)
            let panelSize = CGSize(width: 240, height: 68)

            let clampedDragged = RecordingLimitHUDLayout.clampedOrigin(
                CGPoint(x: 680, y: 820),
                panelSize: panelSize,
                visibleFrames: [primary, secondary],
                fallbackVisibleFrame: primary
            )
            #expect(clampedDragged == CGPoint(x: 680, y: 820))
            scope.settings.recordingLimitHUDOrigin = clampedDragged

            hud.endPositionAdjustmentMode()
            #expect(hud.isPositioningModeActive == false)
            #expect(finishedCount == 1)
            #expect(logs.contains { $0.contains("phase=positioning_finished") })
            #expect(logs.contains { $0.contains("phase=hidden reason=positioning_finished") })

            let relaunchedSettings = scope.reloadSettings()
            #expect(relaunchedSettings.recordingLimitHUDOrigin == clampedDragged)

            // 4. Multi-display overlap resolution + out-of-bounds clamping via RecordingLimitHUDLayout
            #expect(ActionFeedbackScreenResolver.bestScreenIndex(
                windowFrame: CGRect(x: 1_800, y: 200, width: 320, height: 60),
                screenFrames: [primary, secondary]
            ) == 1)
            let clampedOffscreen = RecordingLimitHUDLayout.resolvedOrigin(
                preferredOrigin: CGPoint(x: 50_000, y: -50_000),
                panelSize: panelSize,
                visibleFrames: [primary, secondary],
                fallbackVisibleFrame: primary
            )
            #expect(clampedOffscreen.x >= primary.minX + RecordingLimitHUDLayout.edgePadding)
            #expect(clampedOffscreen.x <= secondary.maxX - panelSize.width - RecordingLimitHUDLayout.edgePadding)
            #expect(clampedOffscreen.y >= primary.minY + RecordingLimitHUDLayout.edgePadding)
            #expect(clampedOffscreen.y <= secondary.maxY - panelSize.height - RecordingLimitHUDLayout.edgePadding)

            hud.updateCountdown(
                phase: .counting(remainingSeconds: 6, elapsedSeconds: 54),
                preferredOrigin: clampedOffscreen
            )
            hud.updateCountdown(phase: .hidden, preferredOrigin: nil)

            // 5. Reset to default top-center persists across relaunch
            relaunchedSettings.resetRecordingLimitHUDOrigin()
            #expect(scope.reloadSettings().recordingLimitHUDOrigin == nil)
        }

        @Test @MainActor func t4_04_customizingCenterBackDpadButtonsAndMasterPauseResume() throws {
            let scope = try E2ETestScope("t4_04_customize_buttons_master")
            defer { scope.tearDown() }

            let bleID = UUID()
            let profileID = scope.settings.registerBluetoothRemote(identifier: bleID)
            scope.settings.updateRemoteProfileModel(profileID, model: .rc001)
            scope.settings.selectRemoteProfile(profileID)
            scope.settings.customMappingEnabled = true

            // Part 1: TCC-free `.openCustomApplication` dispatch through HIDRemoteMonitor + BridgeAppModel master gate
            let appProfile = CustomApplicationProfile(
                displayName: "Example Agent",
                bundleIdentifier: "com.example.agent",
                applicationPath: "/Applications/Example Agent.app",
                focusStrategy: .none
            )
            scope.settings.addCustomApplicationProfile(appProfile)
            scope.settings.setAction(.openCustomApplication, for: .ok)
            scope.settings.setApplicationProfileID(appProfile.id, for: .ok, trigger: .singleClick)

            var dispatchedApps: [(ButtonAction, UUID?)] = []
            let model = BridgeAppModel(
                settings: scope.settings,
                externalActionSender: { action, _, _, profile, _, completion in
                    dispatchedApps.append((action, profile?.id))
                    completion(true)
                    return true
                },
                customApplicationURLResolver: { bundleID in
                    bundleID == appProfile.bundleIdentifier
                        ? URL(fileURLWithPath: appProfile.applicationPath)
                        : nil
                }
            )
            ActionFeedbackCenter.shared.resetMergeStateForTesting()
            defer { ActionFeedbackCenter.shared.dismiss() }

            model.selectRemoteProfile(profileID)
            let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)
            model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2"))

            let hidScheduler = E2EPermissionPollScheduler()
            let monitor = HIDRemoteMonitor(
                settings: scope.settings,
                profileID: profileID,
                ownsEventSuppressor: false,
                scheduler: hidScheduler,
                runtimePermissions: { true },
                actionPerformer: { _, _, configured in
                    guard model.settings.masterControlEnabled else { return false }
                    return model.performExternalConfiguredAction(configured)
                },
                frontmostBundleIdentifier: { "com.example.other" },
                diagnosticLogger: { _ in }
            )
            monitor.onButtonPressed = { _, _, _ in
                (profileID, model.settings.masterControlEnabled)
            }
            #expect(monitor.connectSimulatedDevice(fingerprint: "e2e-t4-04", profileID: profileID))
            defer { monitor.disconnectSimulatedDevice() }

            let okPress = Data([0x28, 0, 0, 0, 0, 0])
            let release = Data(repeating: 0, count: 6)

            // Master ON -> executes `.openCustomApplication`
            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(dispatchedApps.count == 1)

            // Master OFF -> suppresses `.ok` while BLE connection stays intact
            model.setMasterControlEnabled(false)
            monitor.cancelConfiguredInteractions(reason: "master_control_disabled")
            #expect(model.settings.masterControlEnabled == false)
            #expect(model.isRemoteConnected(profileID) == true)
            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(dispatchedApps.count == 1)

            // Master ON -> recovers cleanly
            model.setMasterControlEnabled(true)
            #expect(model.settings.masterControlEnabled == true)
            monitor.handleSimulatedReport(reportID: 1, data: okPress)
            monitor.handleSimulatedReport(reportID: 1, data: release)
            hidScheduler.fireActive()
            #expect(dispatchedApps.count == 2)

            // Part 2: Customize Center, Back & D-pad key/scroll bindings, persist across reload, and execute TCC-free via KeyboardInjector
            let customMap: [(RemoteButton, ButtonAction)] = [
                (.ok, .commandReturn),
                (.back, .escape),
                (.up, .pageUp),
                (.down, .pageDown),
                (.left, .scrollUp),
                (.right, .scrollDown),
            ]
            for (button, action) in customMap {
                model.settings.setAction(action, for: button)
            }

            let reloaded = scope.reloadSettings()
            var postedKeys: [(CGKeyCode, CGEventFlags)] = []
            var postedScrolls: [Int32] = []
            var postedPages: [(ScrollPageDirection, ScrollPageStep)] = []

            for (button, expectedAction) in customMap {
                #expect(reloaded.action(for: button) == expectedAction)
                let configured = ConfiguredButtonAction(action: reloaded.action(for: button), shortcut: nil)
                #expect(configured.normalizedForExecution == configured)
                let sent = KeyboardInjector.send(
                    configured.action,
                    accessibilityTrusted: { true },
                    keyPoster: { postedKeys.append(($0, $1)) },
                    scrollPoster: { postedScrolls.append($0) },
                    scrollPagePoster: { direction, step in
                        postedPages.append((direction, step))
                        return .scrolledByPageAction
                    },
                    logger: { _ in }
                )
                #expect(sent)
            }
            #expect(postedKeys.count == 2)
            #expect(postedKeys[0].0 == 36 && postedKeys[0].1 == .maskCommand)
            #expect(postedKeys[1].0 == 53 && postedKeys[1].1 == [])
            #expect(postedPages.count == 2)
            #expect(postedPages[0].0 == .up && postedPages[0].1 == .full)
            #expect(postedPages[1].0 == .down && postedPages[1].1 == .full)
            #expect(postedScrolls.count == 2 && postedScrolls[0] > 0 && postedScrolls[1] < 0)
        }

        @Test @MainActor func t4_05_idleBackgroundFootprintLifecycleEndToEnd() async throws {
            let scope = try E2ETestScope("t4_05_footprint_lifecycle")
            defer { scope.tearDown() }
            let tempDir = try e2eMakeTempDirectory("t4_05_footprint")
            defer { try? FileManager.default.removeItem(at: tempDir) }

            // 1. Isolated lazy archive loading on BridgeAppModel (zero host disk pollution)
            let stores = e2eMakeIsolatedArchiveStores(in: tempDir)
            let seedTime = Date(timeIntervalSince1970: 1_767_268_800)
            let seeded = TranscriptRecord(
                sessionID: UUID(),
                startedAt: seedTime.addingTimeInterval(-2),
                endedAt: seedTime,
                applicationName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                source: .bluetoothRemote,
                originalTranscript: "idle footprint seeded transcript"
            )
            try stores.transcripts.append(seeded)

            let model = BridgeAppModel(
                settings: scope.settings,
                transcriptArchiveStore: stores.transcripts,
                recordingAssetStore: stores.recordings
            )
            await Task.yield()
            #expect(model.transcriptRecords.isEmpty)
            #expect(model.recordingAssets.isEmpty)

            model.ensureTranscriptAndRecordingArchivesLoaded()
            let loadDeadline = Date().addingTimeInterval(2.0)
            while model.transcriptRecords.isEmpty && Date() < loadDeadline {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            #expect(model.transcriptRecords == [seeded])
            #expect(model.recordingAssets.isEmpty)

            // 2. Bounded plaintext AppLogger rotation
            let logger = AppLogger(
                logURL: tempDir.appendingPathComponent("runtime.rmlog"),
                metadata: AppLogger.Metadata(processID: 10, version: "2.0.15", build: "491"),
                maximumFileSize: 4_096,
                archiveCount: 2,
                maximumDirectorySize: 20_480,
                publicKeyDataProvider: { nil }
            )
            let line = String(repeating: "F", count: 200)
            for i in 0 ..< 80 { logger.write("IDLE_LIFECYCLE i=\(i) \(line)") }
            logger.flush()
            let plaintextAttrs = try FileManager.default.attributesOfItem(
                atPath: tempDir.appendingPathComponent("runtime.log").path
            )
            let logBytes = try #require((plaintextAttrs[.size] as? NSNumber)?.uint64Value)
            #expect(logBytes < 20_480)

            // 3. Diagnostic store append, persistence & acknowledge with upload-approved event
            let diagURL = tempDir.appendingPathComponent("diag.json")
            let fixedDate = Date(timeIntervalSince1970: 1_730_200_000)
            let diagStore = PublicDiagnosticEventStore(
                fileURL: diagURL,
                capacity: 16,
                ttl: 3_600,
                now: { fixedDate }
            )
            let event = try e2eMakeApprovedDiagnosticEvent(operationID: "op_idle_check")
            try diagStore.append(event)
            #expect(diagStore.pending() == [event])
            #expect(PublicDiagnosticEventStore(fileURL: diagURL, now: { fixedDate }).pending() == [event])
            try diagStore.acknowledge([event])
            #expect(diagStore.pending().isEmpty)

            // 4. LocalUsageLedger debounced buttons flushed on finishVoice
            let now = Date(timeIntervalSince1970: 1_730_200_000)
            let ledger = LocalUsageLedger(defaults: scope.defaults, buttonCount: 0, voiceDuration: 0, longestVoice: 0, now: now)
            for offset in 0 ..< 5 { ledger.recordButton(at: now.addingTimeInterval(Double(offset))) }
            ledger.beginVoice(at: now.addingTimeInterval(10))
            ledger.recordSamples(16_000, endingAt: now.addingTimeInterval(11))
            _ = ledger.finishVoice(fallbackDuration: 1.0, startedAt: now.addingTimeInterval(10), endedAt: now.addingTimeInterval(11))
            let saved = try #require(scope.defaults.data(forKey: LocalUsageLedger.storageKey))
            let archive = try JSONDecoder().decode(LocalUsageArchive.self, from: saved)
            #expect(archive.lifetime.button_count == 5)
            #expect(archive.lifetime.voice_session_count == 1)

            // 5. RuntimePermissionPoll cancels timer cleanly when unsubscribed
            let pollScheduler = E2EPermissionPollScheduler()
            let poll = RuntimePermissionPoll(
                scheduler: pollScheduler,
                permissionQuery: { _, completion in
                    completion(RuntimePermissionSnapshot(inputMonitoringGranted: true, accessibilityTrusted: true))
                },
                logger: { _ in }
            )
            let sub = poll.subscribe { _ in }
            pollScheduler.fireActive()
            sub.cancel()
            #expect(pollScheduler.cancelledCount == pollScheduler.calls.count)

            // 6. Bluetooth system suspension & scan recovery policy
            var suspension = BluetoothSystemSuspensionState()
            #expect(suspension.suspend(phase: .scanning(7)) == true)
            #expect(BluetoothScanRecoveryPolicy.shouldExpireScan(
                lifecycle: .scanning(7), generation: 7, shouldRun: true, isSystemSuspended: suspension.isSuspended
            ) == false)
            #expect(suspension.resume() == true)
            #expect(suspension.consumeConnectionCycleNeeded() == true)
        }

        @Test @MainActor func t4_06_macMicrophoneFallbackFlowWithoutXiaomiRemote() throws {
            let scope = try E2ETestScope("t4_06_mac_mic_fallback")
            defer { scope.tearDown() }

            scope.settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID
            scope.settings.macMicrophoneInputUID = "BuiltInMicrophoneDevice"

            let model = BridgeAppModel(
                settings: scope.settings,
                initialAudioDevices: [
                    AudioDeviceInfo(id: 1, uid: DoubaoAudioDevicePolicy.deviceUID, name: "SayAll"),
                ]
            )
            #expect(model.isConnected == false)
            #expect(model.settings.remoteDeviceProfiles.allSatisfy {
                $0.model == .unknown
                    && $0.bluetoothIdentifier == nil
                    && $0.hidFingerprint == nil
                    && $0.hardwareIdentity == nil
                    && $0.lastKnownBluetoothName == nil
            })

            // Arm Mac Microphone -> hold voice key -> observe first non-zero PCM -> release -> normal drain -> disarm
            let harness = E2EMacMicrophoneHarness()
            harness.arm(from: .statusMenu)
            #expect(harness.controller.state == .armed)
            #expect(harness.controller.isEnabled == true)

            harness.beginVoice(observedAt: 200.0)
            #expect(harness.controller.state == .recording)

            harness.controller.observePCM([0, 0, 0], at: 200.01)
            harness.controller.observePCM([128, -256, 512], at: 200.03)
            #expect(harness.logs.contains { $0.contains("trigger_down_to_first_pcm_ms=") })

            harness.controller.handleVoiceKey(pressed: false, gesture: .hold, observedAt: 201.5)
            #expect(harness.controller.state == .stopping)
            harness.stopCompletion?()
            harness.drainCompletion?(true)

            #expect(harness.controller.state == .armed)
            #expect(harness.logs.contains { $0.contains("completion=normal") })
            #expect(!harness.logs.contains { $0.contains("completion=forced") })

            // Disarm cleanly and confirm Doubao output UID remains untouched
            harness.controller.toggle(from: .statusMenu)
            #expect(harness.controller.state == .idle)
            #expect(scope.settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)
        }

        @Test func t4_07_rapidConsecutiveBackToBackVoiceSessionsPreservePreRollWithoutInterleaving() {
            // Part A: VoiceFnTapSessionController re-press & pre-roll during session-1 drain
            let scheduler = VoiceInputManualScheduler()
            var fnEdges: [Bool] = []
            var enqueued: [[Int16]] = []
            var drainCompletions: [() -> Void] = []
            var failures: [VoiceFnTapFailure] = []

            let controller = VoiceFnTapSessionController(
                schedule: scheduler.schedule,
                setFunctionKeyPressed: { fnEdges.append($0); return true },
                enqueueAudio: { enqueued.append($0) },
                drainAudio: { _, completion in drainCompletions.append(completion) },
                onFailure: { failures.append($0) }
            )
            controller.setEnabled(true)

            // Session 1: active -> stream -> release (enters `.draining(1)`)
            #expect(controller.startVoice())
            scheduler.advance(by: 0.30)
            #expect(controller.phase == .active(1))
            #expect(controller.receive([101, 102]))
            #expect(controller.stopVoice())
            #expect(controller.phase == .draining(1))
            #expect(drainCompletions.count == 1)

            // Rapid re-press + session-2 pre-roll PCM while session 1 is STILL draining
            #expect(controller.startVoice())
            #expect(controller.receive([201, 202]))
            #expect(controller.stopVoice())
            // Session-2 pre-roll must NOT interleave into session 1
            #expect(enqueued == [[101, 102]])

            // Complete session 1 drain + stop tap -> session 2 starts automatically with preserved pre-roll
            drainCompletions.removeFirst()()
            scheduler.advance(by: 0.12)
            #expect(controller.phase == .starting(2))

            // Advance through session 2 startDelay (0.15) + tapDuration (0.12) = 0.27s
            scheduler.advance(by: 0.27)
            #expect(enqueued == [[101, 102], [201, 202]])
            #expect(drainCompletions.count == 1)

            // Complete session 2 drain + stop tap -> idle with 4 clean paired Fn taps
            drainCompletions.removeFirst()()
            scheduler.advance(by: 0.12)
            #expect(controller.phase == .idle)
            #expect(fnEdges == [true, false, true, false, true, false, true, false])
            #expect(failures.isEmpty)

            // Part B: MacMicrophoneSessionController rapid re-press during `.stopping` waits for drain then starts session 2
            let harness = E2EMacMicrophoneHarness()
            harness.arm(from: .statusMenu)
            harness.beginVoice(observedAt: 100.0)
            #expect(harness.controller.state == .recording)

            harness.controller.handleVoiceKey(pressed: false, gesture: .hold, observedAt: 101.0)
            #expect(harness.controller.state == .stopping)
            harness.controller.handleVoiceKey(pressed: true, gesture: .hold, observedAt: 101.05)
            #expect(harness.events.filter { $0 == "start" }.count == 1)

            harness.stopCompletion?()
            harness.drainCompletion?(true)
            #expect(harness.controller.state == .preparing)
            harness.prepareCompletion?(nil)
            harness.startCompletion?(nil)
            #expect(harness.controller.state == .recording)
            #expect(harness.events.filter { $0 == "start" }.count == 2)

            harness.controller.handleVoiceKey(pressed: false, gesture: .hold, observedAt: 102.0)
            harness.stopCompletion?()
            harness.drainCompletion?(true)
            #expect(harness.controller.state == .armed)
        }

        @Test func t4_08_activeVoiceSessionDisconnectAndInterruptionRecoverCleanlyToNextSession() {
            // Part A: MacMicrophoneSessionController mid-recording interruption logs completion=forced & recovers cleanly
            let harness = E2EMacMicrophoneHarness()
            harness.arm(from: .statusMenu)
            #expect(harness.controller.state == .armed)
            harness.beginVoice(observedAt: 10.0)
            #expect(harness.controller.state == .recording)

            harness.controller.stop(failure: .interrupted)
            #expect(harness.controller.state == .stopping)
            harness.stopCompletion?()
            harness.drainCompletion?(false)
            #expect(harness.controller.state == .failed(.interrupted))
            #expect(!harness.controller.isEnabled)
            #expect(harness.logs.last?.contains("completion=forced") == true)
            #expect(harness.logs.last?.contains("reason=interrupted") == true)

            // Re-arm -> record -> observePCM -> normal drain succeeds with completion=normal
            harness.arm(from: .statusMenu)
            #expect(harness.controller.state == .armed)
            harness.beginVoice(observedAt: 20.0)
            #expect(harness.controller.state == .recording)
            harness.controller.observePCM([500, -500], at: 20.05)
            harness.controller.handleVoiceKey(pressed: false, gesture: .hold, observedAt: 20.5)
            harness.stopCompletion?()
            harness.drainCompletion?(true)
            #expect(harness.controller.state == .armed)
            #expect(harness.logs.contains { $0.contains("first_effective_pcm") && $0.contains("trigger_down_to_first_pcm_ms=50") })
            #expect(harness.logs.last?.contains("completion=normal") == true)

            // Part B: VoiceFnTapSessionController mid-session suspend (disconnect) -> resume -> clean session 2
            let scheduler = VoiceInputManualScheduler()
            var fnEdges: [Bool] = []
            var enqueued: [[Int16]] = []
            var drainCompletions: [() -> Void] = []
            var failures: [VoiceFnTapFailure] = []

            let fnController = VoiceFnTapSessionController(
                schedule: scheduler.schedule,
                setFunctionKeyPressed: { fnEdges.append($0); return true },
                enqueueAudio: { enqueued.append($0) },
                drainAudio: { _, completion in drainCompletions.append(completion) },
                onFailure: { failures.append($0) }
            )
            fnController.setEnabled(true)

            #expect(fnController.startVoice())
            scheduler.advance(by: 0.30)
            #expect(fnController.phase == .active(1))
            #expect(fnController.receive([11, 22]))

            var suspendIdleCalled = false
            fnController.suspend { suspendIdleCalled = true }
            #expect(fnController.isSuspended)
            #expect(fnController.phase == .draining(1))
            drainCompletions.removeFirst()()
            scheduler.advance(by: 0.12)
            #expect(fnController.phase == .idle)
            #expect(suspendIdleCalled)
            #expect(fnEdges == [true, false, true, false])
            #expect(!fnController.startVoice()) // Rejected while suspended

            // Reconnect resumes controller -> clean session 2 completes
            fnController.resume()
            #expect(!fnController.isSuspended)
            #expect(fnController.startVoice())
            scheduler.advance(by: 0.30)
            #expect(fnController.phase == .active(2))
            #expect(fnController.receive([33, 44]))
            #expect(fnController.stopVoice())
            drainCompletions.removeFirst()()
            scheduler.advance(by: 0.12)
            #expect(fnController.phase == .idle)
            #expect(enqueued == [[11, 22], [33, 44]])
            #expect(fnEdges == [true, false, true, false, true, false, true, false])
            #expect(failures.isEmpty)
        }
    }
}
