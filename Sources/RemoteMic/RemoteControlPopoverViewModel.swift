import Combine
import CoreGraphics
import Foundation

enum PopoverHeaderConnectionState: Equatable {
    case paused
    case connected
    case macMicrophone
    case connecting
    case searching
    case disconnected
}

enum PopoverVirtualMicBadgeState: Equatable {
    case ready
    case paused
    case missing
}

enum PopoverDPadPreset: String, CaseIterable, Identifiable {
    case arrows
    case scrollAndHistory
    case pagesAndTabs

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .arrows:
            return "popover.button.dpad.preset.arrows"
        case .scrollAndHistory:
            return "popover.button.dpad.preset.scroll"
        case .pagesAndTabs:
            return "popover.button.dpad.preset.pages"
        }
    }

    var bindings: (up: ButtonAction, down: ButtonAction, left: ButtonAction, right: ButtonAction) {
        switch self {
        case .arrows:
            return (.arrowUp, .arrowDown, .arrowLeft, .arrowRight)
        case .scrollAndHistory:
            return (.scrollUp, .scrollDown, .previousCommandLeft, .nextCommandRight)
        case .pagesAndTabs:
            return (.pageUp, .pageDown, .commandPreviousTab, .commandNextTab)
        }
    }
}

@MainActor
final class RemoteControlPopoverViewModel: ObservableObject {
    static let centerQuickActions: [ButtonAction] = [
        .returnKey,
        .commandReturn,
        .shiftReturn,
        .playPause,
        .escape,
        .disabled,
    ]

    static let backQuickActions: [ButtonAction] = [
        .deleteBackward,
        .escape,
        .commandUndo,
        .previousCommandLeft,
        .commandClose,
        .appSwitcher,
        .disabled,
    ]

    static let dPadVerticalQuickActions: [ButtonAction] = [
        .arrowUp,
        .arrowDown,
        .scrollUp,
        .scrollDown,
        .pageUp,
        .pageDown,
        .volumeUp,
        .volumeDown,
        .disabled,
    ]

    static let dPadHorizontalQuickActions: [ButtonAction] = [
        .arrowLeft,
        .arrowRight,
        .previousCommandLeft,
        .nextCommandRight,
        .commandPreviousTab,
        .commandNextTab,
        .spaceLeft,
        .spaceRight,
        .disabled,
    ]

    // Header & Connection
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var headerConnectionState: PopoverHeaderConnectionState = .disconnected
    @Published private(set) var batteryLevel: Int? = nil
    @Published private(set) var powerState: RemotePowerState? = nil
    @Published private(set) var showBatteryBadge: Bool = false
    @Published private(set) var isMasterControlEnabled: Bool = true
    @Published var isDetached: Bool = false

    // Hero Voice Card & Live Status Bar
    @Published private(set) var isStreaming: Bool = false
    @Published private(set) var virtualMicName: String = DoubaoAudioDevicePolicy.preferredDeviceName
    @Published private(set) var isVirtualMicReady: Bool = false
    @Published private(set) var hasCompatibleVirtualMic: Bool = false
    @Published private(set) var virtualMicBadgeState: PopoverVirtualMicBadgeState = .missing
    @Published private(set) var sampleRateLabel: String = CoreAudioDeviceCatalog.unavailableSampleRateLabel
    @Published private(set) var hasLiveSampleRate: Bool = false
    @Published private(set) var systemDefaultInputName: String? = nil
    @Published private(set) var isSystemDefaultInputMismatched: Bool = false
    @Published private(set) var lastButtonLiveEvent: RemoteButtonLiveEvent? = nil

    // Voice & Doubao Controls
    @Published private(set) var isVoiceAudioRoutingEnabled: Bool = true
    @Published private(set) var voiceKeyMode: VoiceKeyMode = .function
    @Published private(set) var isRecordingLimitReminderEnabled: Bool = true
    @Published private(set) var isAdjustingRecordingLimitHUDPosition: Bool = false

    // Quick Remote Button Bindings
    @Published private(set) var okButtonAction: ButtonAction = .returnKey
    @Published private(set) var backButtonAction: ButtonAction = .deleteBackward
    @Published private(set) var dPadUpAction: ButtonAction = .arrowUp
    @Published private(set) var dPadDownAction: ButtonAction = .arrowDown
    @Published private(set) var dPadLeftAction: ButtonAction = .arrowLeft
    @Published private(set) var dPadRightAction: ButtonAction = .arrowRight

    // Footer & Overflow Menu Projections
    @Published private(set) var isMacMicrophoneEnabled: Bool = false
    @Published private(set) var macMicrophoneState: MacMicrophoneSessionState = .idle
    @Published private(set) var macMicrophoneSelectedDeviceIsReady: Bool = false
    @Published private(set) var canSendTestTone: Bool = false
    @Published private(set) var showDockIcon: Bool = AppBrandIdentity.current.defaultShowDockIcon
    @Published private(set) var remoteProfiles: [RemoteDeviceProfile] = []
    @Published private(set) var selectedRemoteProfileID: UUID? = nil
    @Published private(set) var connectedRemoteProfileIDs: Set<UUID> = []

    let appVersionLabel: String

    private let model: BridgeAppModel
    private let settings: AppSettings
    private(set) var isAttached: Bool = false
    private var cancellables = Set<AnyCancellable>()

    init(model: BridgeAppModel, bundle: Bundle = .main) {
        self.model = model
        self.settings = model.settings
        let shortVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let shortVersion, !shortVersion.isEmpty {
            self.appVersionLabel = "v\(shortVersion)"
        } else {
            self.appVersionLabel = "v0.0.0"
        }
        syncAllFromSources()
    }

    var isDPadDefault: Bool {
        dPadUpAction == .arrowUp &&
            dPadDownAction == .arrowDown &&
            dPadLeftAction == .arrowLeft &&
            dPadRightAction == .arrowRight
    }

    var activeDPadPreset: PopoverDPadPreset? {
        for preset in PopoverDPadPreset.allCases {
            let b = preset.bindings
            if dPadUpAction == b.up &&
                dPadDownAction == b.down &&
                dPadLeftAction == b.left &&
                dPadRightAction == b.right {
                return preset
            }
        }
        return nil
    }

    var activeSubscriptionCount: Int {
        cancellables.count
    }

    func attach() {
        guard !isAttached else { return }
        isAttached = true
        syncAllFromSources()
        model.refreshSelectedAudioDeviceSampleRate()
        subscribeToSources()
    }

    func detach() {
        guard isAttached else { return }
        isAttached = false
        cancellables.removeAll()
    }

    // MARK: - User Actions

    func setMasterControlEnabled(_ enabled: Bool) {
        guard settings.masterControlEnabled != enabled else { return }
        model.setMasterControlEnabled(enabled)
        syncAllFromSources()
    }

    func setVoiceAudioRoutingEnabled(_ enabled: Bool) {
        guard settings.voiceAudioRoutingEnabled != enabled else { return }
        model.setVoiceAudioRoutingEnabled(enabled)
        syncAudioAndVoice()
    }

    func setVoiceKeyMode(_ mode: VoiceKeyMode) {
        guard !isStreaming, settings.voiceKeyMode != mode else { return }
        model.setVoiceKeyMode(mode)
        setIfChanged(\.voiceKeyMode, to: settings.voiceKeyMode)
    }

    func setRecordingLimitReminderEnabled(_ enabled: Bool) {
        guard settings.recordingLimitReminderEnabled != enabled else { return }
        model.setRecordingLimitReminderEnabled(enabled)
        if !settings.recordingLimitReminderEnabled,
           model.recordingLimitHUDController.isPositioningModeActive {
            model.recordingLimitHUDController.endPositionAdjustmentMode()
        }
        setIfChanged(\.isRecordingLimitReminderEnabled, to: settings.recordingLimitReminderEnabled)
        setIfChanged(
            \.isAdjustingRecordingLimitHUDPosition,
            to: model.recordingLimitHUDController.isPositioningModeActive
        )
    }

    func toggleRecordingLimitHUDPosition() {
        let controller = model.recordingLimitHUDController
        controller.togglePositionAdjustmentMode(
            currentOrigin: settings.recordingLimitHUDOrigin,
            onOriginChanged: { [weak settings] newOrigin in
                settings?.recordingLimitHUDOrigin = newOrigin
            },
            onFinished: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.setIfChanged(
                        \.isAdjustingRecordingLimitHUDPosition,
                        to: self.model.recordingLimitHUDController.isPositioningModeActive
                    )
                }
            }
        )
        setIfChanged(\.isAdjustingRecordingLimitHUDPosition, to: controller.isPositioningModeActive)
    }

    func resetRecordingLimitHUDPosition() {
        settings.resetRecordingLimitHUDOrigin()
        let controller = model.recordingLimitHUDController
        if controller.isPositioningModeActive {
            controller.endPositionAdjustmentMode(persistOrigin: false)
            setIfChanged(\.isAdjustingRecordingLimitHUDPosition, to: false)
        } else {
            controller.updateCountdown(
                phase: model.recordingLimitCountdownPhase,
                preferredOrigin: nil
            )
        }
    }

    func updateButtonAction(_ action: ButtonAction, for button: RemoteButton) {
        let profileID = settings.selectedRemoteProfileID
        var configured = settings.configuredBaseAction(for: button, trigger: .singleClick)
        guard configured.action != action else { return }
        configured.action = action
        if action != .customShortcut {
            configured.shortcut = nil
        }
        if action != .openCustomApplication {
            configured.applicationProfileID = nil
        }
        if action != .combinationAction {
            configured.macroID = nil
        }
        if !action.isMouseMove {
            configured.mouseMoveDistance = nil
        }
        _ = settings.writeBaseBinding(
            configured,
            for: button,
            trigger: .singleClick,
            profileID: profileID
        )
        if !settings.customMappingEnabled {
            settings.customMappingEnabled = true
            model.applyHIDSettings(allowVoiceKeyModeFallback: false, restartSiriRemote: false)
        }
        syncButtonBindings()
    }

    func applyDPadPreset(_ preset: PopoverDPadPreset) {
        let bindings = preset.bindings
        let profileID = settings.selectedRemoteProfileID
        let pairs: [(RemoteButton, ButtonAction)] = [
            (.up, bindings.up),
            (.down, bindings.down),
            (.left, bindings.left),
            (.right, bindings.right),
        ]
        var didChange = false
        for (button, action) in pairs {
            var configured = settings.configuredBaseAction(for: button, trigger: .singleClick)
            guard configured.action != action else { continue }
            configured.action = action
            configured.shortcut = nil
            configured.applicationProfileID = nil
            configured.macroID = nil
            configured.mouseMoveDistance = nil
            _ = settings.writeBaseBinding(
                configured,
                for: button,
                trigger: .singleClick,
                profileID: profileID
            )
            didChange = true
        }
        if didChange, preset != .arrows, !settings.customMappingEnabled {
            settings.customMappingEnabled = true
            model.applyHIDSettings(allowVoiceKeyModeFallback: false, restartSiriRemote: false)
        }
        syncButtonBindings()
    }

    func resetDPadToDefault() {
        applyDPadPreset(.arrows)
    }

    func selectRemoteProfile(_ profileID: UUID) {
        model.selectRemoteProfile(profileID, persistSelection: true)
        syncConnectionAndBattery()
        syncButtonBindings()
    }

    // MARK: - Formatting Helpers

    func displayName(
        for profile: RemoteDeviceProfile,
        using localization: LocalizationStore
    ) -> String {
        RemoteDeviceNamePolicy.displayName(
            for: profile,
            among: remoteProfiles,
            defaultName: localization.text(profile.model.localizationKey)
        )
    }

    func buttonDisplayName(
        for button: RemoteButton,
        using localization: LocalizationStore
    ) -> String {
        if button == .ok {
            return localization.text("popover.hero.event.center")
        }
        return button.displayName(using: localization)
    }

    func macMicrophoneMenuTitle(using localization: LocalizationStore) -> String {
        model.macMicrophoneButtonTitle(using: localization)
    }

    func quickOptions(
        base: [ButtonAction],
        current: ButtonAction
    ) -> [ButtonAction] {
        if base.contains(current) {
            return base
        }
        return [current] + base
    }

    // MARK: - Selective Combine Subscriptions

    private func subscribeToSources() {
        cancellables.removeAll()

        Publishers.MergeMany([
            model.$isConnected.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$connectedRemoteProfileIDs.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$remoteBatteryLevels.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$remotePowerStates.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$connectionStatus.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$remoteRecoveryStates.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$selectedRemoteProfileID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$remoteDeviceProfiles.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$masterControlEnabled.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            MainActor.assumeIsolated {
                self?.syncConnectionAndBattery()
                self?.syncAudioAndVoice()
            }
        }
        .store(in: &cancellables)

        Publishers.MergeMany([
            model.$isStreaming.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$audioDevices.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$audioStatus.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$isAudioOutputReady.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$selectedAudioDeviceSampleRateHz.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$systemDefaultInputDevice.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$isPlayingTestTone.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$selectedAudioDeviceUID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$voiceAudioRoutingEnabled.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            MainActor.assumeIsolated {
                self?.syncAudioAndVoice()
            }
        }
        .store(in: &cancellables)

        model.$lastButtonLiveEvent
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                MainActor.assumeIsolated {
                    self?.setIfChanged(\.lastButtonLiveEvent, to: event)
                }
            }
            .store(in: &cancellables)

        Publishers.MergeMany([
            settings.$voiceKeyMode.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$recordingLimitReminderEnabled.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$showDockIcon.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            MainActor.assumeIsolated {
                self?.syncPreferences()
            }
        }
        .store(in: &cancellables)

        Publishers.MergeMany([
            settings.$unifiedBaseBindings.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$buttonBindings.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$selectedRemoteProfileID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            MainActor.assumeIsolated {
                self?.syncButtonBindings()
            }
        }
        .store(in: &cancellables)

        Publishers.MergeMany([
            model.$macMicrophoneEnabled.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$macMicrophoneState.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            model.$macMicrophoneDevices.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            settings.$macMicrophoneInputUID.dropFirst().map { _ in () }.eraseToAnyPublisher(),
        ])
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            MainActor.assumeIsolated {
                self?.syncMacMicrophone()
                self?.syncConnectionAndBattery()
                self?.syncAudioAndVoice()
            }
        }
        .store(in: &cancellables)
    }

    // MARK: - Projection Sync

    private func syncAllFromSources() {
        syncConnectionAndBattery()
        syncAudioAndVoice()
        syncPreferences()
        syncButtonBindings()
        syncMacMicrophone()
        setIfChanged(\.lastButtonLiveEvent, to: model.lastButtonLiveEvent)
        setIfChanged(
            \.isAdjustingRecordingLimitHUDPosition,
            to: model.recordingLimitHUDController.isPositioningModeActive
        )
    }

    private func syncConnectionAndBattery() {
        let connected = model.isConnected || !model.connectedRemoteProfileIDs.isEmpty
        setIfChanged(\.isConnected, to: connected)
        setIfChanged(\.isMasterControlEnabled, to: settings.masterControlEnabled)
        setIfChanged(\.remoteProfiles, to: settings.remoteDeviceProfiles)
        setIfChanged(\.selectedRemoteProfileID, to: settings.selectedRemoteProfileID)
        setIfChanged(\.connectedRemoteProfileIDs, to: model.connectedRemoteProfileIDs)

        let activeProfile: RemoteDeviceProfile? = {
            if let selected = settings.selectedRemoteProfile, model.isRemoteConnected(selected.id) {
                return selected
            }
            if let firstConnected = settings.remoteDeviceProfiles.first(where: {
                model.isRemoteConnected($0.id)
            }) {
                return firstConnected
            }
            return settings.selectedRemoteProfile
        }()

        if let profile = activeProfile, model.isRemoteConnected(profile.id) {
            let level = model.batteryLevel(for: profile.id)
            let power = model.powerState(for: profile.id)
            let shouldShow = RemoteBatteryPresentationPolicy.shouldShowBattery(
                model: profile.model,
                level: level,
                powerState: power
            ) && (level != nil || power == .charging || power == .externalPower)
            setIfChanged(\.batteryLevel, to: level)
            setIfChanged(\.powerState, to: power)
            setIfChanged(\.showBatteryBadge, to: shouldShow)
        } else {
            setIfChanged(\.batteryLevel, to: nil)
            setIfChanged(\.powerState, to: nil)
            setIfChanged(\.showBatteryBadge, to: false)
        }

        let resolvedHeaderState: PopoverHeaderConnectionState = {
            if !settings.masterControlEnabled {
                return .paused
            }
            if connected {
                return .connected
            }
            if model.macMicrophoneEnabled || model.macMicrophoneState.isActive {
                return .macMicrophone
            }
            if model.remoteRecoveryStates.values.contains(.recovering) {
                return .connecting
            }
            if model.remoteDiscoveryIsActive || model.remoteRecoveryStates.values.contains(.waiting) {
                return .searching
            }
            return .disconnected
        }()
        setIfChanged(\.headerConnectionState, to: resolvedHeaderState)
    }

    private func syncAudioAndVoice() {
        setIfChanged(\.isStreaming, to: model.isStreaming)
        setIfChanged(\.isVoiceAudioRoutingEnabled, to: settings.voiceAudioRoutingEnabled)
        setIfChanged(\.canSendTestTone, to: model.canSendTestTone)

        let selectedDevice = model.audioDevices.first { $0.uid == settings.selectedAudioDeviceUID }
        let doubaoDevice = DoubaoAudioDevicePolicy.device(in: model.audioDevices)
        let resolvedName = selectedDevice?.name
            ?? doubaoDevice?.name
            ?? DoubaoAudioDevicePolicy.preferredDeviceName
        setIfChanged(\.virtualMicName, to: resolvedName)

        let compatibleSelected: Bool = {
            guard let selectedDevice else { return false }
            let kind = VirtualAudioDeviceDiagnosticKind.classify(selectedDevice)
            return kind == .miRemoteV2ch || kind == .blackHole2ch
        }()
        let hasCompatible = model.hasCompatibleVoiceOutputDevice
        setIfChanged(\.hasCompatibleVirtualMic, to: hasCompatible)

        let routingEnabled = settings.voiceAudioRoutingEnabled
        let hasExplicitAudioFailure = !model.isAudioOutputReady
            && VirtualAudioOutputStatusPolicy.isFailureStatusKey(model.audioStatus.key)
        let hasUnselectedAutoCandidate = settings.selectedAudioDeviceUID.isEmpty && hasCompatible
        let ready = routingEnabled
            && !hasExplicitAudioFailure
            && (model.isAudioOutputReady || compatibleSelected || hasUnselectedAutoCandidate)
        setIfChanged(\.isVirtualMicReady, to: ready)

        let badgeState: PopoverVirtualMicBadgeState = {
            if !routingEnabled {
                return .paused
            }
            return ready ? .ready : .missing
        }()
        setIfChanged(\.virtualMicBadgeState, to: badgeState)

        let formattedRate = CoreAudioDeviceCatalog.formattedSampleRateLabel(
            hz: model.selectedAudioDeviceSampleRateHz
        )
        setIfChanged(\.sampleRateLabel, to: formattedRate)
        setIfChanged(\.hasLiveSampleRate, to: model.selectedAudioDeviceSampleRateHz != nil)

        let resolvedTargetUID = selectedDevice?.uid ?? doubaoDevice?.uid
        let currentSystemInput = model.systemDefaultInputDevice
        setIfChanged(\.systemDefaultInputName, to: currentSystemInput?.name)
        let mismatched = settings.masterControlEnabled
            && routingEnabled
            && ready
            && isConnected
            && !model.macMicrophoneEnabled
            && currentSystemInput != nil
            && resolvedTargetUID != nil
            && currentSystemInput?.uid != resolvedTargetUID
        setIfChanged(\.isSystemDefaultInputMismatched, to: mismatched)
    }

    private func syncPreferences() {
        setIfChanged(\.voiceKeyMode, to: settings.voiceKeyMode)
        setIfChanged(\.isRecordingLimitReminderEnabled, to: settings.recordingLimitReminderEnabled)
        if !settings.recordingLimitReminderEnabled,
           model.recordingLimitHUDController.isPositioningModeActive {
            model.recordingLimitHUDController.endPositionAdjustmentMode()
        }
        setIfChanged(
            \.isAdjustingRecordingLimitHUDPosition,
            to: model.recordingLimitHUDController.isPositioningModeActive
        )
        setIfChanged(\.showDockIcon, to: settings.showDockIcon)
    }

    private func syncButtonBindings() {
        setIfChanged(
            \.okButtonAction,
            to: settings.configuredAction(for: .ok, trigger: .singleClick).action
        )
        setIfChanged(
            \.backButtonAction,
            to: settings.configuredAction(for: .back, trigger: .singleClick).action
        )
        setIfChanged(
            \.dPadUpAction,
            to: settings.configuredAction(for: .up, trigger: .singleClick).action
        )
        setIfChanged(
            \.dPadDownAction,
            to: settings.configuredAction(for: .down, trigger: .singleClick).action
        )
        setIfChanged(
            \.dPadLeftAction,
            to: settings.configuredAction(for: .left, trigger: .singleClick).action
        )
        setIfChanged(
            \.dPadRightAction,
            to: settings.configuredAction(for: .right, trigger: .singleClick).action
        )
    }

    private func syncMacMicrophone() {
        setIfChanged(\.isMacMicrophoneEnabled, to: model.macMicrophoneEnabled)
        setIfChanged(\.macMicrophoneState, to: model.macMicrophoneState)
        setIfChanged(\.macMicrophoneSelectedDeviceIsReady, to: model.macMicrophoneSelectedDeviceIsReady)
    }

    private func setIfChanged<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<RemoteControlPopoverViewModel, Value>,
        to newValue: Value
    ) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }
}
