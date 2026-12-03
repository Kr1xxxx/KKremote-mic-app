import Combine
import SwiftUI

struct RemoteMicRootView: View {
    let model: BridgeAppModel
    private let buttonProfileImportRequests: ButtonProfileImportRequestStore
    /// AppKit 菜单与 ⌘1–⌘9 的导航桥，由 AppDelegate 持有并注入。
    private let settingsNavigation: SettingsNavigationStore
    private let settings: AppSettings
    private let updateInformation: UpdateInformationStore
    private let appIconCatalog: AppIconCatalog?
    let checkForUpdates: () -> Void
    let refreshUpdateInformation: () -> Void
    let setDockIconVisible: (Bool) -> Void
    let setStatusBarIconVisible: (Bool) -> Void
    let syncEntryPointVisibility: () -> Void
    private let initialSettingsSection: SettingsSection?
    @State private var isOnboardingComplete: Bool

    init(
        model: BridgeAppModel,
        buttonProfileImportRequests: ButtonProfileImportRequestStore = ButtonProfileImportRequestStore(),
        settingsNavigation: SettingsNavigationStore = SettingsNavigationStore(),
        updateInformation: UpdateInformationStore,
        appIconCatalog: AppIconCatalog? = nil,
        checkForUpdates: @escaping () -> Void,
        refreshUpdateInformation: @escaping () -> Void,
        setDockIconVisible: @escaping (Bool) -> Void,
        setStatusBarIconVisible: @escaping (Bool) -> Void,
        syncEntryPointVisibility: @escaping () -> Void,
        initialSettingsSection: SettingsSection? = nil
    ) {
        self.model = model
        self.buttonProfileImportRequests = buttonProfileImportRequests
        self.settingsNavigation = settingsNavigation
        settings = model.settings
        self.updateInformation = updateInformation
        self.appIconCatalog = appIconCatalog
        self.checkForUpdates = checkForUpdates
        self.refreshUpdateInformation = refreshUpdateInformation
        self.setDockIconVisible = setDockIconVisible
        self.setStatusBarIconVisible = setStatusBarIconVisible
        self.syncEntryPointVisibility = syncEntryPointVisibility
        self.initialSettingsSection = initialSettingsSection
        _isOnboardingComplete = State(initialValue: model.settings.isOnboardingComplete)
    }

    var body: some View {
        Group {
            if isOnboardingComplete {
                SettingsView(
                    model: model,
                    buttonProfileImportRequests: buttonProfileImportRequests,
                    settingsNavigation: settingsNavigation,
                    updateInformation: updateInformation,
                    checkForUpdates: checkForUpdates,
                    refreshUpdateInformation: refreshUpdateInformation,
                    setDockIconVisible: setDockIconVisible,
                    setStatusBarIconVisible: setStatusBarIconVisible,
                    syncEntryPointVisibility: syncEntryPointVisibility,
                    appIconCatalog: appIconCatalog,
                    initialSection: initialSettingsSection
                )
            } else {
                OnboardingView(model: model)
            }
        }
        // 窗口根挂一次：气泡覆盖整个窗口，`noticeAnchor` 上报的坐标也在这套坐标系里换算。
        .noticeHost()
        .onReceive(
            settings.$onboardingCompletedVersion
                .map { $0 >= AppSettings.currentOnboardingVersion }
                .removeDuplicates()
        ) { complete in
            isOnboardingComplete = complete
        }
        .onAppear {
            startRuntimeIfRequired(for: settings.onboardingStep)
        }
        .onReceive(settings.$onboardingStep) { step in
            startRuntimeIfRequired(for: step)
        }
    }

    private func startRuntimeIfRequired(for step: OnboardingStep) {
        guard OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: settings.isOnboardingComplete,
            step: step
        ) else { return }
        model.startIfNeeded()
    }
}
