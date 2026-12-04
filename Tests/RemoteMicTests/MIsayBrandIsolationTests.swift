import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("MIsay Brand Isolation & Icon Suite")
struct MIsayBrandIsolationTests {
    @Test func misayIdentityIsCompletelyIsolatedFromSayAll() {
        let misay = AppBrandIdentity.resolve(bundleIdentifier: "com.misay.app", infoDictionary: nil)
        let sayAll = AppBrandIdentity.resolve(bundleIdentifier: "com.hd838a.RemoteMic", infoDictionary: nil)

        #expect(misay.isMIsay)
        #expect(!sayAll.isMIsay)
        #expect(misay.displayName == "MIsay")
        #expect(misay.bundleIdentifier != sayAll.bundleIdentifier)
        #expect(misay.appSupportFolderName == "MIsay")
        #expect(misay.appSupportFolderName != sayAll.appSupportFolderName)
        #expect(misay.logsFolderName == "MIsay")
        #expect(misay.logsFolderName != sayAll.logsFolderName)
        #expect(misay.diagnosticsFolderName == "MIsay")
        #expect(misay.diagnosticsFolderName != sayAll.diagnosticsFolderName)
        #expect(misay.preferredVirtualMicUID == "MIsayV2ch_UID")
        #expect(misay.preferredVirtualMicUID != sayAll.preferredVirtualMicUID)
        #expect(misay.preferredVirtualMicName == "MIsay")
        #expect(misay.defaultAppIconIdentifier == .standard)
        #expect(sayAll.defaultAppIconIdentifier == .facetedDuck)
        #expect(!misay.defaultShowDockIcon)
        #expect(sayAll.defaultShowDockIcon)
        #expect(misay.settingsWindowDefaultSize == CGSize(width: 880, height: 620))
        #expect(misay.settingsWindowMinSize == CGSize(width: 780, height: 540))
        #expect(misay.settingsWindowAutosaveName == "MIsaySettingsWindow")
        #expect(sayAll.settingsWindowDefaultSize == CGSize(width: 1067, height: 760))
        #expect(sayAll.settingsWindowAutosaveName == "RemoteMicSettings")
        #expect(RemoteMappingLayout.cardWidth(for: 724) == 264)
        #expect(RemoteMappingLayout.cardWidth(for: 624) == 214)
        #expect(RemoteMappingLayout.cardWidth(for: 920) == 300)
        #expect(
            SettingsWindowActivationPolicy.value(
                showDockIcon: misay.defaultShowDockIcon,
                isSettingsWindowOpen: false
            ) == .accessory
        )
    }

    @Test func misayIdentityCanResolveFromInfoDictionaryBrandMode() {
        let misay = AppBrandIdentity.resolve(
            bundleIdentifier: "com.apple.dt.xctest.tool",
            infoDictionary: ["MIsayBrandMode": "misay"]
        )
        #expect(misay == .misay)
    }

    @Test func misayStoragePathsDoNotOverlapSayAllStoragePaths() throws {
        let misayLock = try #require(ApplicationInstanceGuard.defaultLockURL(brand: .misay))
        let sayAllLock = try #require(ApplicationInstanceGuard.defaultLockURL(brand: .sayAll))
        #expect(misayLock != sayAllLock)
        #expect(misayLock.path.contains("/Application Support/MIsay/.app-instance.lock"))
    }

    @Test func removedFocusAndReflectionFeaturesAreNotExposed() {
        let sectionRawValues = Set(SettingsSection.allCases.map(\.rawValue))
        #expect(!sectionRawValues.contains("applications"))
        #expect(!sectionRawValues.contains("transcripts"))
        let actionRawValues = Set(ButtonAction.allCases.map(\.rawValue))
        #expect(!actionRawValues.contains("focusInput"))
    }

    @Test func doubaoAudioPolicyPrefersMIsayVirtualMicWhenRunningAsMIsay() {
        let sayAllDevice = AudioDeviceInfo(id: 1, uid: "MiRemoteV2ch_UID", name: "SayAll")
        let misayDevice = AudioDeviceInfo(id: 2, uid: "MIsayV2ch_UID", name: "MIsay")

        let misayChoice = DoubaoAudioDevicePolicy.device(
            in: [sayAllDevice, misayDevice],
            brand: .misay
        )
        #expect(misayChoice?.uid == "MIsayV2ch_UID")
        #expect(misayChoice?.name == "MIsay")

        let sayAllChoice = DoubaoAudioDevicePolicy.device(
            in: [misayDevice, sayAllDevice],
            brand: .sayAll
        )
        #expect(sayAllChoice?.uid == "MiRemoteV2ch_UID")

        #expect(VirtualAudioDeviceDiagnosticKind.classify(misayDevice) == .miRemoteV2ch)
        #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: [misayDevice]))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: "MIsayV2ch_UID", name: "MIsay"))
        #expect(AppEnvironmentSnapshot.audioDeviceKind(for: "MIsayV2ch_UID") == "misay_virtual")
    }

    @Test func misayIconSuiteAndDistinctBlackHolePatchExistAndAreValid() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let expectedImages: [(String, Int, Int)] = [
            ("Resources/MIsay/AppIcon.png", 1024, 1024),
            ("Resources/MIsay/StatusIconTemplate.png", 18, 18),
            ("Resources/MIsay/StatusIconTemplate@2x.png", 36, 36),
            ("Resources/MIsay/StatusIconActiveTemplate.png", 18, 18),
            ("Resources/MIsay/StatusIconActiveTemplate@2x.png", 36, 36),
        ]

        for (relativePath, expectedWidth, expectedHeight) in expectedImages {
            let url = root.appendingPathComponent(relativePath)
            #expect(FileManager.default.fileExists(atPath: url.path), "Missing \(relativePath)")
            let data = try Data(contentsOf: url)
            let rep = try #require(NSBitmapImageRep(data: data), "Invalid PNG \(relativePath)")
            #expect(rep.pixelsWide == expectedWidth, "\(relativePath) width mismatch")
            #expect(rep.pixelsHigh == expectedHeight, "\(relativePath) height mismatch")
        }

        let sayAllPatch = try String(
            contentsOf: root.appendingPathComponent("third_party/blackhole/blackhole-device-usb.patch"),
            encoding: .utf8
        )
        let misayPatch = try String(
            contentsOf: root.appendingPathComponent("third_party/blackhole/blackhole-misay-usb.patch"),
            encoding: .utf8
        )
        #expect(misayPatch.contains("kAudioDeviceTransportTypeUSB"))
        #expect(misayPatch.contains("8f4c2b1e-7d39-4a62-9e51-3b8d1c7f4a90"))
        #expect(!sayAllPatch.contains("8f4c2b1e-7d39-4a62-9e51-3b8d1c7f4a90"))
    }

    @Test func misayReleaseVersionParsingAndComparisonWork() {
        let v1 = MIsaySemanticVersion.parse("misay-v2.0.15-491")
        let v2 = MIsaySemanticVersion.parse("misay-v2.0.15-492")
        let v3 = MIsaySemanticVersion.parse("v2.0.16")
        let current = MIsaySemanticVersion.parse("2.0.15", fallbackBuild: 491)

        #expect(v1 == current)
        #expect(v2 != nil && current != nil && v2! > current!)
        #expect(v3 != nil && v2 != nil && v3! > v2!)
        #expect(MIsaySemanticVersion.parse("not-a-version") == nil)
    }

    @Test func misayReleasePolicySelectsArchitectureAssetAndRejectsUnsafeURLs() throws {
        let armDmg = URL(string: "https://github.com/Kr1xxxx/KKremote-mic-app/releases/download/misay-v2.0.16/MIsay-2.0.16-500-unsigned.dmg")!
        let intelDmg = URL(string: "https://github.com/Kr1xxxx/KKremote-mic-app/releases/download/misay-v2.0.16/MIsay-2.0.16-500-intel-unsigned.dmg")!
        let htmlURL = URL(string: "https://github.com/Kr1xxxx/KKremote-mic-app/releases/tag/misay-v2.0.16")!

        let release = MIsayGitHubRelease(
            tagName: "misay-v2.0.16-500",
            name: "MIsay 2.0.16",
            body: "Improved voice latency",
            htmlURL: htmlURL,
            draft: false,
            prerelease: false,
            assets: [
                MIsayReleaseAsset(name: "MIsay-2.0.16-500-intel-unsigned.dmg", browserDownloadURL: intelDmg, size: 100),
                MIsayReleaseAsset(name: "MIsay-2.0.16-500-unsigned.dmg", browserDownloadURL: armDmg, size: 100),
            ]
        )

        let armOutcome = MIsayReleaseUpdatePolicy.evaluate(
            releases: [release],
            currentShortVersion: "2.0.15",
            currentBuildVersion: "491",
            architecture: "arm64"
        )
        guard case let .updateAvailable(armUpdate) = armOutcome else {
            Issue.record("Expected arm64 updateAvailable")
            return
        }
        #expect(armUpdate.downloadURL == armDmg)
        #expect(armUpdate.displayVersion == "2.0.16")

        let intelOutcome = MIsayReleaseUpdatePolicy.evaluate(
            releases: [release],
            currentShortVersion: "2.0.15",
            currentBuildVersion: "491",
            architecture: "x86_64"
        )
        guard case let .updateAvailable(intelUpdate) = intelOutcome else {
            Issue.record("Expected x86_64 updateAvailable")
            return
        }
        #expect(intelUpdate.downloadURL == intelDmg)

        let upToDate = MIsayReleaseUpdatePolicy.evaluate(
            releases: [release],
            currentShortVersion: "2.0.16",
            currentBuildVersion: "500",
            architecture: "arm64"
        )
        #expect(upToDate == .upToDate(currentVersion: "2.0.16 (500)"))

        #expect(MIsayReleaseUpdatePolicy.isAllowedExternalURL(armDmg))
        #expect(!MIsayReleaseUpdatePolicy.isAllowedExternalURL(URL(string: "http://github.com/Kr1xxxx/KKremote-mic-app")!))
        #expect(!MIsayReleaseUpdatePolicy.isAllowedExternalURL(URL(string: "https://evil.example.com/MIsay.dmg")!))
        #expect(!MIsayReleaseUpdatePolicy.isAllowedExternalURL(URL(string: "file:///Applications/MIsay.app")!))
    }

    @Test @MainActor func misayUpdateCheckerEvaluatesMockedGitHubReleasesAndUpdatesStore() async throws {
        let suiteName = "MIsayUpdateCheckerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let updateStore = UpdateInformationStore(userDefaults: defaults)

        let json = """
        [
          {
            "tag_name": "misay-v2.0.16-501",
            "name": "MIsay 2.0.16",
            "body": "Bug fixes",
            "html_url": "https://github.com/Kr1xxxx/KKremote-mic-app/releases/tag/misay-v2.0.16-501",
            "draft": false,
            "prerelease": false,
            "assets": [
              {
                "name": "MIsay-2.0.16-501-unsigned.dmg",
                "browser_download_url": "https://github.com/Kr1xxxx/KKremote-mic-app/releases/download/misay-v2.0.16-501/MIsay-2.0.16-501-unsigned.dmg",
                "size": 12345
              }
            ]
          }
        ]
        """
        defaults.set("misay-v2.0.16-501", forKey: MIsayReleaseUpdatePolicy.skippedTagDefaultsKey)

        let checker = MIsayReleaseUpdateChecker(
            localization: localization,
            updateInformation: updateStore,
            userDefaults: defaults,
            repository: "Kr1xxxx/KKremote-mic-app",
            currentShortVersion: "2.0.15",
            currentBuildVersion: "491",
            fetcher: { request in
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(json.utf8), response)
            },
            openURL: { _ in }
        )

        // Skipped tag prevents modal alert during silent startup check while still populating UpdateInformationStore.
        let outcome = await checker.performCheck(userInitiated: false)
        guard case let .updateAvailable(update) = outcome else {
            Issue.record("Expected updateAvailable from mocked GitHub Releases API")
            return
        }
        #expect(update.tagName == "misay-v2.0.16-501")
        #expect(updateStore.hasUnseenUpdate)
    }

    @Test func settingsViewUsesBrandIdentityAndPopoverTheme() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        let popoverThemeSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/PopoverTheme.swift"),
            encoding: .utf8
        )

        #expect(!settingsSource.contains("Text(verbatim: \"SayAll\")"))
        #expect(settingsSource.contains("AppBrandIdentity.current.displayName"))
        #expect(settingsSource.contains("PopoverPalette(colorScheme: colorScheme)"))
        #expect(settingsSource.contains("PopoverPinstripeBackground()"))
        #expect(settingsSource.contains("PopoverSettingsButtonStyle("))
        #expect(settingsSource.contains("SettingsSidebarButton("))
        #expect(popoverThemeSource.contains("struct PopoverSettingsButtonStyle: ButtonStyle"))
    }

    @Test func misayReleasePolicyIgnoresSayAllReleases() throws {
        let sayAllZip = URL(string: "https://github.com/Kr1xxxx/KKremote-mic-app/releases/download/v2.0.16/SayAll-2.0.16-492.zip")!
        let sayAllRelease = MIsayGitHubRelease(
            tagName: "v2.0.16",
            name: "SayAll 2.0.16 (492)",
            body: "SayAll release",
            htmlURL: URL(string: "https://github.com/Kr1xxxx/KKremote-mic-app/releases/tag/v2.0.16")!,
            draft: false,
            prerelease: false,
            assets: [
                MIsayReleaseAsset(name: "SayAll-2.0.16-492.zip", browserDownloadURL: sayAllZip, size: 100),
            ]
        )

        let outcome = MIsayReleaseUpdatePolicy.evaluate(
            releases: [sayAllRelease],
            currentShortVersion: "2.0.15",
            currentBuildVersion: "491",
            architecture: "arm64"
        )
        guard case .noPublishedRelease = outcome else {
            Issue.record("Expected MIsay policy to ignore SayAll-only release, got \(outcome)")
            return
        }
    }

    @Test func misayOnboardingOnlyExposesDoubaoVoiceTool() {
        let availability: [OnboardingVoiceTool: OnboardingVoiceToolAvailability] = [
            .doubao: .available,
            .weixin: .available,
            .typeless: .available,
            .vokie: .available,
            .other: .available,
        ]
        #expect(OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: availability, isMIsay: true) == [.doubao])
        #expect(OnboardingVoiceToolVisibilityPolicy.visibleTools(availability: availability, isMIsay: false).contains(.weixin))
    }

    @Test func debouncedUsagePersistenceFlushesButtonPressStatistics() {
        let suiteName = "MIsayDebouncedUsage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults, usagePersistenceDebounce: 10.0)
        settings.recordButtonPress()
        settings.recordButtonPress()
        // Not written synchronously yet while debounce window is open.
        #expect(defaults.object(forKey: "usage.totalButtonPressCount") == nil)

        settings.flushPendingUsagePersistence()
        #expect(defaults.object(forKey: "usage.totalButtonPressCount") != nil)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.totalButtonPressCount == 2)
    }

    @Test func debouncedUsagePersistenceFlushesVoiceDurationAndRanking() {
        let suiteName = "MIsayDebouncedVoiceUsage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults, usagePersistenceDebounce: 10.0)
        settings.recordVoiceDuration(12.5)
        // Not written synchronously while debounce window is open.
        #expect(defaults.object(forKey: "usage.totalVoiceDuration") == nil)
        #expect(defaults.object(forKey: "usage.voiceSessionRanking") == nil)

        settings.flushPendingUsagePersistence()
        #expect(defaults.object(forKey: "usage.totalVoiceDuration") != nil)
        #expect(defaults.object(forKey: "usage.voiceSessionRanking") != nil)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.totalVoiceDuration == 12.5)
        #expect(restored.voiceSessionRanking.count == 1)
    }

    @Test func configurationFileDropAcceptsMIsayExtensionCaseInsensitively() {
        for name in ["backup.misay", "backup.MISAY", "MIsay-Settings.json"] {
            #expect(
                ConfigurationFileDropPolicy.accepts(URL(fileURLWithPath: "/Users/test/\(name)")),
                "\(name) must be accepted"
            )
        }
    }

    @Test func settingsViewDoesNotImportChartsFramework() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )
        #expect(!settingsSource.contains("import Charts"))
    }

    @Test func shouldRestoreNativeKeyMapperHonorsPersistedRecoveryRecord() {
        let suiteName = "MIsayNativeKeyRecovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keys = [
            BridgeAppModel.siriNativeKeyRecoveryKey,
            BridgeAppModel.chromecastNativeKeyRecoveryKey,
        ]
        for key in keys {
            #expect(!BridgeAppModel.shouldRestoreNativeKeyMapper(
                hasCreated: false,
                recoveryKey: key,
                defaults: defaults
            ))
            #expect(BridgeAppModel.shouldRestoreNativeKeyMapper(
                hasCreated: true,
                recoveryKey: key,
                defaults: defaults
            ))

            defaults.set(Data("{\"bootSession\":\"test\"}".utf8), forKey: key)
            #expect(BridgeAppModel.shouldRestoreNativeKeyMapper(
                hasCreated: false,
                recoveryKey: key,
                defaults: defaults
            ))
            defaults.removeObject(forKey: key)
            #expect(!BridgeAppModel.shouldRestoreNativeKeyMapper(
                hasCreated: false,
                recoveryKey: key,
                defaults: defaults
            ))
        }
    }

    @Test func misayMappingCanvasScalesProportionallyWhileSayAllStaysFullSize() {
        #expect(RemoteMappingLayout.canvasScale(for: 866, isMIsay: false) == 1.0)
        #expect(RemoteMappingLayout.canvasScale(for: 676, isMIsay: false) == 1.0)

        let compactScale = RemoteMappingLayout.canvasScale(for: 676, isMIsay: true)
        #expect(compactScale > 0.75 && compactScale < 0.80)
        #expect(RemoteMappingLayout.canvasScale(for: 500, isMIsay: true) == 0.66)
        #expect(RemoteMappingLayout.canvasScale(for: 920, isMIsay: true) == 0.80)
    }

    @Test func misayPowerButtonDefaultsToLongPressForceQuit() {
        let misaySingle = AppSettings.defaultButtonBindings(isMIsay: true)
        let misaySecondary = AppSettings.defaultSecondaryButtonBindings(isMIsay: true)
        #expect(misaySingle[.power] == .disabled)
        #expect(misaySecondary[.power]?[.longPress] == AppSettings.misayDefaultPowerLongPressBinding)
        #expect(AppSettings.misayDefaultPowerLongPressBinding.action == .customShortcut)
        #expect(AppSettings.misayDefaultPowerLongPressBinding.shortcut?.keyCode == 53)
        #expect(AppSettings.misayDefaultPowerLongPressBinding.shortcut?.modifierFlags == [.option, .command])

        #expect(AppSettings.defaultButtonBindings(isMIsay: false)[.power] == .escape)
        #expect(AppSettings.defaultSecondaryButtonBindings(isMIsay: false).isEmpty)
    }

    @Test func misayAutoInstallUpdaterAndHiddenFullScreenButtonAreWired() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let appSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteMicApp.swift"),
            encoding: .utf8
        )
        #expect(appSource.contains("private final class MIsayAutoInstallUserDriver: NSObject, SPUUserDriver"))
        #expect(appSource.contains("window.collectionBehavior.insert(.fullScreenNone)"))
        #expect(appSource.contains("window.standardWindowButton(.zoomButton)"))
    }
}
