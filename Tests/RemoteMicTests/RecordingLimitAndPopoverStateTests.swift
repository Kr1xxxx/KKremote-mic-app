import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteMic

@Suite("Recording limit and popover state", .serialized)
struct RecordingLimitAndPopoverStateTests {
    @Test func appSettingsPopoverAndHUDDefaultsAndPersistence() throws {
        let suiteName = "RemoteMicTests.PopoverStateDefaults.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.masterControlEnabled)
        #expect(settings.voiceAudioRoutingEnabled)
        #expect(settings.recordingLimitReminderEnabled)
        #expect(settings.recordingLimitHUDOriginX == nil)
        #expect(settings.recordingLimitHUDOriginY == nil)
        #expect(settings.recordingLimitHUDOrigin == nil)
        #expect(settings.onboardingVoiceTool == .unselected)
        #expect(settings.corruptedSettingKeys.isEmpty)

        settings.masterControlEnabled = false
        settings.voiceAudioRoutingEnabled = false
        settings.recordingLimitReminderEnabled = false
        settings.recordingLimitHUDOrigin = CGPoint(x: 0, y: 0)

        let reloaded = AppSettings(defaults: defaults)
        #expect(!reloaded.masterControlEnabled)
        #expect(!reloaded.voiceAudioRoutingEnabled)
        #expect(!reloaded.recordingLimitReminderEnabled)
        #expect(reloaded.recordingLimitHUDOriginX == 0)
        #expect(reloaded.recordingLimitHUDOriginY == 0)
        #expect(reloaded.recordingLimitHUDOrigin == CGPoint(x: 0, y: 0))

        reloaded.recordingLimitHUDOrigin = CGPoint(x: -420, y: -180)
        let negativeReloaded = AppSettings(defaults: defaults)
        #expect(negativeReloaded.recordingLimitHUDOrigin == CGPoint(x: -420, y: -180))

        negativeReloaded.recordingLimitHUDOrigin = CGPoint(x: Double.nan, y: 120)
        #expect(negativeReloaded.recordingLimitHUDOrigin == nil)
        #expect(negativeReloaded.recordingLimitHUDOriginX == nil)
        #expect(negativeReloaded.recordingLimitHUDOriginY == nil)

        negativeReloaded.recordingLimitHUDOrigin = CGPoint(x: 240, y: Double.infinity)
        #expect(negativeReloaded.recordingLimitHUDOrigin == nil)

        negativeReloaded.recordingLimitHUDOrigin = CGPoint(x: 320, y: 640)
        #expect(negativeReloaded.recordingLimitHUDOrigin == CGPoint(x: 320, y: 640))
        negativeReloaded.resetRecordingLimitHUDOrigin()
        #expect(negativeReloaded.recordingLimitHUDOrigin == nil)
        #expect(AppSettings(defaults: defaults).recordingLimitHUDOrigin == nil)
    }

    @Test func appSettingsPopoverTogglesSurviveExportImportWhileHUDOriginStaysLocal() throws {
        let sourceSuite = "RemoteMicTests.PopoverExportSource.\(UUID().uuidString)"
        let targetSuite = "RemoteMicTests.PopoverExportTarget.\(UUID().uuidString)"
        let sourceDefaults = try #require(TestUserDefaults(suiteName: sourceSuite))
        let targetDefaults = try #require(TestUserDefaults(suiteName: targetSuite))
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }

        let source = AppSettings(defaults: sourceDefaults)
        source.masterControlEnabled = false
        source.voiceAudioRoutingEnabled = false
        source.recordingLimitReminderEnabled = false
        source.recordingLimitHUDOrigin = CGPoint(x: 150, y: 720)

        let target = AppSettings(defaults: targetDefaults)
        target.recordingLimitHUDOrigin = CGPoint(x: 500, y: 800)

        let exported = try source.exportedConfigurationData()
        try target.importConfiguration(from: exported)

        #expect(!target.masterControlEnabled)
        #expect(!target.voiceAudioRoutingEnabled)
        #expect(!target.recordingLimitReminderEnabled)
        #expect(target.recordingLimitHUDOrigin == CGPoint(x: 500, y: 800))
    }

    @Test func sampleRateFormattingCoversCommonAndInvalidValues() {
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 48_000) == "48kHz")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 44_100) == "44.1kHz")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 16_000) == "16kHz")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 96_000) == "96kHz")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 88_200) == "88.2kHz")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: nil) == "--")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: 0) == "--")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: -48_000) == "--")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: .nan) == "--")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: .infinity) == "--")
        #expect(CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: -.infinity) == "--")
        #expect(
            CoreAudioDeviceCatalog.formattedSampleRateLabel(hz: .greatestFiniteMagnitude) == "--"
        )
        #expect(CoreAudioDeviceCatalog.nominalSampleRate(for: "") == nil)
    }

    @Test func recordingLimitCountdownPhaseResolutionMatchesThresholds() {
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 0, reminderEnabled: true) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 49, reminderEnabled: true) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 49.9, reminderEnabled: true) == .hidden)
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 50, reminderEnabled: true)
                == .counting(remainingSeconds: 10, elapsedSeconds: 50)
        )
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 55, reminderEnabled: true)
                == .counting(remainingSeconds: 5, elapsedSeconds: 55)
        )
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 59.9, reminderEnabled: true)
                == .counting(remainingSeconds: 1, elapsedSeconds: 59)
        )
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 60, reminderEnabled: true)
                == .counting(remainingSeconds: 0, elapsedSeconds: 60)
        )
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 61, reminderEnabled: true)
                == .counting(remainingSeconds: 0, elapsedSeconds: 61)
        )
        #expect(
            RecordingLimitCountdownPhase.resolve(elapsed: 120, reminderEnabled: true)
                == .counting(remainingSeconds: 0, elapsedSeconds: 120)
        )
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: .nan, reminderEnabled: true) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: -1, reminderEnabled: true) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: .infinity, reminderEnabled: true) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 50, reminderEnabled: false) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 55, reminderEnabled: false) == .hidden)
        #expect(RecordingLimitCountdownPhase.resolve(elapsed: 60, reminderEnabled: false) == .hidden)
    }

    @MainActor
    @Test func bridgeAppModelMasterVoiceRoutingAndReminderControls() throws {
        let suiteName = "RemoteMicTests.BridgePopoverControls.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID
        settings.recordingLimitHUDOrigin = CGPoint(x: 240, y: 780)

        let doubaoDevice = AudioDeviceInfo(
            id: 42,
            uid: DoubaoAudioDevicePolicy.deviceUID,
            name: DoubaoAudioDevicePolicy.deviceName
        )
        var hudUpdates: [(RecordingLimitCountdownPhase, CGPoint?)] = []
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [doubaoDevice],
            recordingLimitHUDUpdater: { phase, origin in
                hudUpdates.append((phase, origin))
            }
        )

        #expect(model.recordingLimitCountdownPhase == .hidden)

        model.setMasterControlEnabled(false)
        #expect(!settings.masterControlEnabled)
        model.setMasterControlEnabled(true)
        #expect(settings.masterControlEnabled)

        model.setVoiceAudioRoutingEnabled(false)
        #expect(!settings.voiceAudioRoutingEnabled)
        #expect(settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)

        settings.selectedAudioDeviceUID = ""
        model.setVoiceAudioRoutingEnabled(true)
        #expect(settings.voiceAudioRoutingEnabled)
        #expect(settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)

        model.setRecordingLimitReminderEnabled(false)
        #expect(!settings.recordingLimitReminderEnabled)
        #expect(model.recordingLimitCountdownPhase == .hidden)
        #expect(hudUpdates.last?.0 == .hidden)
        #expect(hudUpdates.last?.1 == CGPoint(x: 240, y: 780))

        model.setRecordingLimitReminderEnabled(true)
        #expect(settings.recordingLimitReminderEnabled)
    }

    @Test func hudLayoutDefaultClampingAndMultiMonitorSafety() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let secondary = CGRect(x: -1920, y: -200, width: 1920, height: 1055)
        let panelSize = CGSize(width: 240, height: 68)

        let defaultPoint = RecordingLimitHUDLayout.defaultOrigin(
            visibleFrame: primary,
            panelSize: panelSize
        )
        #expect(defaultPoint.x == primary.midX - panelSize.width / 2)
        #expect(defaultPoint.y == primary.maxY - panelSize.height - RecordingLimitHUDLayout.defaultTopMargin)

        let clampedLeft = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: -50, y: 400),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(clampedLeft.x == primary.minX + RecordingLimitHUDLayout.edgePadding)

        let clampedRight = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 2000, y: 400),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(clampedRight.x == primary.maxX - panelSize.width - RecordingLimitHUDLayout.edgePadding)

        let clampedBottom = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 500, y: -120),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(clampedBottom.y == primary.minY + RecordingLimitHUDLayout.edgePadding)

        let clampedTop = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 500, y: 2000),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(clampedTop.y == primary.maxY - panelSize.height - RecordingLimitHUDLayout.edgePadding)

        let clampedSecondary = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: -1900, y: -195),
            panelSize: panelSize,
            visibleFrames: [primary, secondary],
            fallbackVisibleFrame: primary
        )
        #expect(clampedSecondary.x >= secondary.minX + RecordingLimitHUDLayout.edgePadding)
        #expect(clampedSecondary.x + panelSize.width <= secondary.maxX - RecordingLimitHUDLayout.edgePadding)
        #expect(clampedSecondary.y >= secondary.minY + RecordingLimitHUDLayout.edgePadding)
        #expect(clampedSecondary.y + panelSize.height <= secondary.maxY - RecordingLimitHUDLayout.edgePadding)

        let disconnectedFallback = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 4200, y: 1200),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(disconnectedFallback.x >= primary.minX)
        #expect(disconnectedFallback.x + panelSize.width <= primary.maxX)
        #expect(disconnectedFallback.y >= primary.minY)
        #expect(disconnectedFallback.y + panelSize.height <= primary.maxY)

        let tinyScreen = CGRect(x: 10, y: 20, width: 120, height: 40)
        let oversized = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 50, y: 50),
            panelSize: panelSize,
            visibleFrames: [tinyScreen],
            fallbackVisibleFrame: tinyScreen
        )
        #expect(oversized.x == tinyScreen.minX)
        #expect(oversized.y == tinyScreen.minY)

        let nanFallback = RecordingLimitHUDLayout.resolvedOrigin(
            preferredOrigin: CGPoint(x: CGFloat.nan, y: 200),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(nanFallback == defaultPoint)

        let infFallback = RecordingLimitHUDLayout.clampedOrigin(
            CGPoint(x: 200, y: CGFloat.infinity),
            panelSize: panelSize,
            visibleFrames: [primary],
            fallbackVisibleFrame: primary
        )
        #expect(infFallback == defaultPoint)
    }

    @MainActor
    @Test func hudCopyResolutionAndHeadlessPositioningLifecycle() {
        let zhCopy = RecordingLimitHUDCopy.resolved(language: .simplifiedChinese)
        let zhSystemCopy = RecordingLimitHUDCopy.resolved(
            language: .system,
            preferredLanguages: ["zh-Hans-CN"]
        )
        let enCopy = RecordingLimitHUDCopy.resolved(language: .english)
        let enSystemCopy = RecordingLimitHUDCopy.resolved(
            language: .system,
            preferredLanguages: ["en-US"]
        )

        #expect(zhCopy == zhSystemCopy)
        #expect(enCopy == enSystemCopy)
        #expect(zhCopy != enCopy)
        #expect(zhCopy.countdownBadge(remainingSeconds: 5) == "5s")
        #expect(zhCopy.countdownBadge(remainingSeconds: -2) == "0s")
        #expect(zhCopy.title(forRemainingSeconds: 5) == zhCopy.countdownTitle)
        #expect(zhCopy.title(forRemainingSeconds: 0) == zhCopy.limitReachedTitle)

        let restrictedTerms = [
            "Siri Remote",
            "Doubao Input Method",
            "WeChat Input Method",
            "RC003",
            "ATVV",
            "HID",
            "UUID",
            "virtual transport",
        ]
        for copy in [zhCopy, enCopy] {
            let combined = [
                copy.countdownTitle,
                copy.limitReachedTitle,
                copy.positioningPrompt,
                copy.doneButtonTitle,
            ].joined(separator: " ")
            for term in restrictedTerms {
                #expect(!combined.localizedCaseInsensitiveContains(term))
            }
        }

        var logs: [String] = []
        var finishedCount = 0
        let controller = RecordingLimitHUDController(
            languageProvider: { .simplifiedChinese },
            logger: { logs.append($0) },
            canPresentPanel: { false }
        )
        #expect(!controller.isPositioningModeActive)

        controller.togglePositionAdjustmentMode(
            currentOrigin: CGPoint(x: 100, y: 200),
            onOriginChanged: { _ in },
            onFinished: { finishedCount += 1 }
        )
        #expect(controller.isPositioningModeActive)

        controller.endPositionAdjustmentMode()
        #expect(!controller.isPositioningModeActive)
        #expect(finishedCount == 1)
        #expect(logs.contains { $0.contains("phase=positioning_started headless=true") })
        #expect(logs.contains { $0.contains("phase=positioning_finished x=100 y=200") })
    }

    @MainActor
    @Test func hudHeadlessPositioningSanitizesNonFiniteOriginsWithoutTrapping() {
        var logs: [String] = []
        var finishedCount = 0
        let controller = RecordingLimitHUDController(
            languageProvider: { .english },
            logger: { logs.append($0) },
            canPresentPanel: { false }
        )

        controller.updateCountdown(
            phase: .counting(remainingSeconds: 5, elapsedSeconds: 55),
            preferredOrigin: CGPoint(x: CGFloat.infinity, y: CGFloat.nan)
        )
        controller.togglePositionAdjustmentMode(
            currentOrigin: CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
            onOriginChanged: { _ in },
            onFinished: { finishedCount += 1 }
        )
        #expect(controller.isPositioningModeActive)

        controller.endPositionAdjustmentMode()
        #expect(!controller.isPositioningModeActive)
        #expect(finishedCount == 1)
        #expect(logs.contains { $0.contains("phase=positioning_started headless=true") })
        #expect(logs.contains { $0.contains("phase=positioning_finished headless=true") })

        logs.removeAll()
        let extremeOrigin = CGPoint(
            x: CGFloat.greatestFiniteMagnitude,
            y: -CGFloat.greatestFiniteMagnitude
        )
        controller.updateCountdown(
            phase: .counting(remainingSeconds: 4, elapsedSeconds: 56),
            preferredOrigin: extremeOrigin
        )
        controller.togglePositionAdjustmentMode(
            currentOrigin: extremeOrigin,
            onOriginChanged: { _ in },
            onFinished: { finishedCount += 1 }
        )
        #expect(controller.isPositioningModeActive)

        controller.endPositionAdjustmentMode()
        #expect(!controller.isPositioningModeActive)
        #expect(finishedCount == 2)
        #expect(logs.contains { $0.contains("phase=positioning_finished headless=true") })
        #expect(!logs.contains { $0.contains("phase=positioning_finished x=") })

        controller.hide(reason: "test_cleanup")
        #expect(!controller.isPositioningModeActive)
    }

    @Test func virtualAudioOutputScopedDrainCancellationPreservesVoiceDrainWaiters() {
        var logs: [String] = []
        var audioReleaseOutcome: VirtualAudioDrainOutcome?
        var voiceStopOutcome: VirtualAudioDrainOutcome?
        let output = VirtualAudioOutput(logger: { logs.append($0) })
        output.registerPendingVoiceBuffer()

        output.endSessionAfterDraining(
            source: "audio_release",
            operationID: 11,
            maximumDelay: 60
        ) { outcome in
            audioReleaseOutcome = outcome
        }
        output.endSessionAfterDraining(
            source: "bluetooth_voice_stop",
            operationID: 12,
            maximumDelay: 60
        ) { outcome in
            voiceStopOutcome = outcome
        }

        output.cancelPendingDrain(source: "audio_release")
        output.stop()

        #expect(audioReleaseOutcome == nil)
        #expect(voiceStopOutcome == .forced)
        #expect(logs.contains {
            $0.contains("AUDIO DRAIN operation_id=11 source=audio_release") &&
                $0.contains("phase=cancelled result=cancelled reason=explicit_cancel")
        })
        #expect(logs.contains {
            $0.contains("AUDIO DRAIN operation_id=12 source=bluetooth_voice_stop") &&
                $0.contains("phase=completed result=forced reason=output_stop")
        })
    }

    @Test func virtualAudioOutputScopedDrainCancellationCancelsRemovedDeadlineTimer() async throws {
        final class DrainCapture: @unchecked Sendable {
            private let lock = NSLock()
            private var logs: [String] = []
            private var audioReleaseOutcome: VirtualAudioDrainOutcome?
            private var voiceStopOutcome: VirtualAudioDrainOutcome?

            func appendLog(_ line: String) {
                lock.lock()
                logs.append(line)
                lock.unlock()
            }

            func setAudioReleaseOutcome(_ outcome: VirtualAudioDrainOutcome) {
                lock.lock()
                audioReleaseOutcome = outcome
                lock.unlock()
            }

            func setVoiceStopOutcome(_ outcome: VirtualAudioDrainOutcome) {
                lock.lock()
                voiceStopOutcome = outcome
                lock.unlock()
            }

            func snapshot() -> (
                audioRelease: VirtualAudioDrainOutcome?,
                voiceStop: VirtualAudioDrainOutcome?,
                logs: [String]
            ) {
                lock.lock()
                defer { lock.unlock() }
                return (audioReleaseOutcome, voiceStopOutcome, logs)
            }
        }

        let capture = DrainCapture()
        let output = VirtualAudioOutput(logger: { capture.appendLog($0) })
        output.registerPendingVoiceBuffer()

        output.endSessionAfterDraining(
            source: "bluetooth_voice_stop",
            operationID: 21,
            maximumDelay: nil
        ) { outcome in
            capture.setVoiceStopOutcome(outcome)
        }
        output.endSessionAfterDraining(
            source: "audio_release",
            operationID: 22,
            maximumDelay: 0.05
        ) { outcome in
            capture.setAudioReleaseOutcome(outcome)
        }

        output.cancelPendingDrain(source: "audio_release")
        try await Task.sleep(nanoseconds: 150_000_000)

        let midSnapshot = capture.snapshot()
        #expect(midSnapshot.audioRelease == nil)
        #expect(midSnapshot.voiceStop == nil)
        #expect(output.pendingVoiceBufferCountForDiagnostics == 1)

        output.stop()

        let finalSnapshot = capture.snapshot()
        #expect(finalSnapshot.audioRelease == nil)
        #expect(finalSnapshot.voiceStop == .forced)
        #expect(finalSnapshot.logs.contains {
            $0.contains("AUDIO DRAIN operation_id=22 source=audio_release") &&
                $0.contains("phase=cancelled result=cancelled reason=explicit_cancel")
        })
        #expect(finalSnapshot.logs.contains {
            $0.contains("AUDIO DRAIN operation_id=21 source=bluetooth_voice_stop") &&
                $0.contains("phase=completed result=forced reason=output_stop")
        })
        #expect(!finalSnapshot.logs.contains {
            $0.contains("AUDIO DRAIN operation_id=21 source=bluetooth_voice_stop") &&
                $0.contains("reason=deadline")
        })
    }

    @MainActor
    @Test func hudPositionResetDuringPositioningDoesNotOverwriteOrigin() throws {
        _ = NSApplication.shared
        let suiteName = "RemoteMicTests.HUDResetPositioning.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.recordingLimitHUDOrigin = CGPoint(x: 120, y: 300)

        let doubaoDevice = AudioDeviceInfo(
            id: 42,
            uid: DoubaoAudioDevicePolicy.deviceUID,
            name: DoubaoAudioDevicePolicy.deviceName
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [doubaoDevice]
        )
        model.recordingLimitHUDController.hide(reason: "test_setup")
        defer { model.recordingLimitHUDController.hide(reason: "test_cleanup") }

        let viewModel = RemoteControlPopoverViewModel(model: model)
        viewModel.toggleRecordingLimitHUDPosition()
        #expect(model.recordingLimitHUDController.isPositioningModeActive)
        #expect(viewModel.isAdjustingRecordingLimitHUDPosition)

        viewModel.resetRecordingLimitHUDPosition()
        #expect(settings.recordingLimitHUDOrigin == nil)
        #expect(!model.recordingLimitHUDController.isPositioningModeActive)
        #expect(!viewModel.isAdjustingRecordingLimitHUDPosition)
        #expect(model.recordingLimitHUDController.latestPreferredOrigin == nil)

        var emittedOrigins: [CGPoint] = []
        var finishedCount = 0
        var logs: [String] = []
        let isolatedController = RecordingLimitHUDController(
            languageProvider: { .simplifiedChinese },
            logger: { logs.append($0) },
            canPresentPanel: { NSApp != nil }
        )
        defer { isolatedController.hide(reason: "test_cleanup") }

        isolatedController.togglePositionAdjustmentMode(
            currentOrigin: nil,
            onOriginChanged: { emittedOrigins.append($0) },
            onFinished: { finishedCount += 1 }
        )
        #expect(isolatedController.isPositioningModeActive)
        isolatedController.endPositionAdjustmentMode()
        #expect(!isolatedController.isPositioningModeActive)
        #expect(finishedCount == 1)
        #expect(emittedOrigins.isEmpty)
        #expect(isolatedController.latestPreferredOrigin == nil)

        isolatedController.togglePositionAdjustmentMode(
            currentOrigin: CGPoint(x: 120, y: 300),
            onOriginChanged: { emittedOrigins.append($0) },
            onFinished: { finishedCount += 1 }
        )
        #expect(isolatedController.isPositioningModeActive)
        #expect(isolatedController.latestPreferredOrigin == CGPoint(x: 120, y: 300))
        isolatedController.endPositionAdjustmentMode(persistOrigin: false)
        #expect(!isolatedController.isPositioningModeActive)
        #expect(finishedCount == 2)
        #expect(emittedOrigins.isEmpty)
        #expect(isolatedController.latestPreferredOrigin == nil)

        settings.recordingLimitHUDOrigin = CGPoint(x: 180, y: 260)
        model.recordingLimitHUDController.updateCountdown(
            phase: .counting(remainingSeconds: 5, elapsedSeconds: 55),
            preferredOrigin: settings.recordingLimitHUDOrigin
        )
        #expect(model.recordingLimitHUDController.latestPreferredOrigin == CGPoint(x: 180, y: 260))

        viewModel.resetRecordingLimitHUDPosition()
        #expect(settings.recordingLimitHUDOrigin == nil)
        #expect(model.recordingLimitHUDController.latestPreferredOrigin == nil)
        #expect(logs.contains { $0.contains("RECORDING LIMIT HUD phase=positioning_finished") })
    }

    @MainActor
    @Test func popoverViewModelAttachDetachAndProjectionLifecycle() throws {
        let suiteName = "RemoteMicTests.PopoverViewModelLifecycle.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.deviceUID
        let doubaoDevice = AudioDeviceInfo(
            id: 42,
            uid: DoubaoAudioDevicePolicy.deviceUID,
            name: DoubaoAudioDevicePolicy.deviceName
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [doubaoDevice]
        )
        let viewModel = RemoteControlPopoverViewModel(model: model)
        defer { viewModel.detach() }

        #expect(!viewModel.isAttached)
        #expect(viewModel.activeSubscriptionCount == 0)
        #expect(viewModel.isMasterControlEnabled)
        #expect(viewModel.isVoiceAudioRoutingEnabled)
        #expect(viewModel.isRecordingLimitReminderEnabled)
        #expect(viewModel.isVirtualMicReady)
        #expect(viewModel.virtualMicBadgeState == .ready)
        #expect(viewModel.okButtonAction == .returnKey)
        #expect(viewModel.backButtonAction == .deleteBackward)
        #expect(viewModel.isDPadDefault)
        #expect(viewModel.activeDPadPreset == .arrows)
        #expect(!settings.customMappingEnabled)

        viewModel.attach()
        #expect(viewModel.isAttached)
        let attachedSubscriptions = viewModel.activeSubscriptionCount
        #expect(attachedSubscriptions > 0)
        viewModel.attach()
        #expect(viewModel.activeSubscriptionCount == attachedSubscriptions)

        viewModel.setMasterControlEnabled(false)
        #expect(!settings.masterControlEnabled)
        #expect(!viewModel.isMasterControlEnabled)
        #expect(viewModel.headerConnectionState == .paused)

        viewModel.setMasterControlEnabled(true)
        #expect(settings.masterControlEnabled)
        #expect(viewModel.isMasterControlEnabled)

        viewModel.setVoiceAudioRoutingEnabled(false)
        #expect(!settings.voiceAudioRoutingEnabled)
        #expect(!viewModel.isVoiceAudioRoutingEnabled)
        #expect(viewModel.virtualMicBadgeState == .paused)
        #expect(settings.selectedAudioDeviceUID == DoubaoAudioDevicePolicy.deviceUID)

        viewModel.setVoiceAudioRoutingEnabled(true)
        #expect(settings.voiceAudioRoutingEnabled)
        #expect(viewModel.isVoiceAudioRoutingEnabled)
        #expect(viewModel.virtualMicBadgeState == .ready)

        viewModel.setRecordingLimitReminderEnabled(false)
        #expect(!settings.recordingLimitReminderEnabled)
        #expect(!viewModel.isRecordingLimitReminderEnabled)

        viewModel.setRecordingLimitReminderEnabled(true)
        #expect(settings.recordingLimitReminderEnabled)
        #expect(viewModel.isRecordingLimitReminderEnabled)

        viewModel.updateButtonAction(.commandReturn, for: .ok)
        #expect(viewModel.okButtonAction == .commandReturn)
        #expect(settings.customMappingEnabled)

        viewModel.applyDPadPreset(.scrollAndHistory)
        #expect(viewModel.dPadUpAction == .scrollUp)
        #expect(viewModel.dPadDownAction == .scrollDown)
        #expect(viewModel.dPadLeftAction == .previousCommandLeft)
        #expect(viewModel.dPadRightAction == .nextCommandRight)
        #expect(viewModel.activeDPadPreset == .scrollAndHistory)
        #expect(!viewModel.isDPadDefault)

        viewModel.resetDPadToDefault()
        #expect(viewModel.dPadUpAction == .arrowUp)
        #expect(viewModel.dPadDownAction == .arrowDown)
        #expect(viewModel.dPadLeftAction == .arrowLeft)
        #expect(viewModel.dPadRightAction == .arrowRight)
        #expect(viewModel.activeDPadPreset == .arrows)
        #expect(viewModel.isDPadDefault)

        viewModel.detach()
        #expect(!viewModel.isAttached)
        #expect(viewModel.activeSubscriptionCount == 0)
    }

    @MainActor
    @Test func popoverBadgeReportsMissingWhenNonEmptySelectedDeviceIsUnavailable() throws {
        let suiteName = "RemoteMicTests.PopoverMissingBadge.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let misayDevice = AudioDeviceInfo(
            id: 52,
            uid: DoubaoAudioDevicePolicy.misayDeviceUID,
            name: DoubaoAudioDevicePolicy.misayDeviceName
        )

        let staleSettings = AppSettings(defaults: defaults)
        staleSettings.selectedAudioDeviceUID = "MissingDevice_UID"
        let staleModel = BridgeAppModel(
            settings: staleSettings,
            initialAudioDevices: [misayDevice]
        )
        let staleViewModel = RemoteControlPopoverViewModel(model: staleModel)
        defer { staleViewModel.detach() }
        #expect(!staleViewModel.isVirtualMicReady)
        #expect(staleViewModel.virtualMicBadgeState == .missing)

        let emptySettings = AppSettings(defaults: defaults)
        emptySettings.selectedAudioDeviceUID = ""
        let emptyModel = BridgeAppModel(
            settings: emptySettings,
            initialAudioDevices: [misayDevice]
        )
        let emptyViewModel = RemoteControlPopoverViewModel(model: emptyModel)
        defer { emptyViewModel.detach() }
        #expect(emptyViewModel.isVirtualMicReady)
        #expect(emptyViewModel.virtualMicBadgeState == .ready)
    }

    @MainActor
    @Test func popoverReportsSystemDefaultInputMismatchOnlyWhenRemoteConnectedAndNotUsingVirtualMic() async throws {
        let suiteName = "RemoteMicTests.PopoverInputMismatch.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.selectedAudioDeviceUID = DoubaoAudioDevicePolicy.misayDeviceUID
        let bleID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: bleID)

        let misayMic = AudioDeviceInfo(
            id: 52,
            uid: DoubaoAudioDevicePolicy.misayDeviceUID,
            name: DoubaoAudioDevicePolicy.misayDeviceName
        )
        let macMic = AudioDeviceInfo(
            id: 117,
            uid: "BuiltInMicrophoneDevice",
            name: "MacBook Pro麦克风"
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [misayMic, macMic],
            initialSystemDefaultInputDevice: macMic
        )
        model.selectRemoteProfile(profileID)
        let viewModel = RemoteControlPopoverViewModel(model: model)
        defer { viewModel.detach() }
        viewModel.attach()

        // Disconnected remote should not alarm the user about using their Mac microphone.
        #expect(!viewModel.isSystemDefaultInputMismatched)
        #expect(viewModel.systemDefaultInputName == "MacBook Pro麦克风")

        // Once the remote connects while macOS default input is still on MacBook Pro mic,
        // surface the mismatch so the user can switch back in one click.
        let bridge = XiaomiBluetoothBridge(delegate: model, targetIdentifier: bleID)
        model.bluetoothBridge(bridge, didChange: .ready("Xiaomi Bluetooth Remote 2"))
        // Drain Combine `.receive(on: DispatchQueue.main)` delivery hop cleanly.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
        #expect(viewModel.isConnected)
        #expect(viewModel.isSystemDefaultInputMismatched)

        // When macOS default input is already MIsay, there is no mismatch.
        let matchedModel = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [misayMic, macMic],
            initialSystemDefaultInputDevice: misayMic
        )
        matchedModel.selectRemoteProfile(profileID)
        let matchedBridge = XiaomiBluetoothBridge(delegate: matchedModel, targetIdentifier: bleID)
        matchedModel.bluetoothBridge(matchedBridge, didChange: .ready("Xiaomi Bluetooth Remote 2"))
        let matchedVM = RemoteControlPopoverViewModel(model: matchedModel)
        defer { matchedVM.detach() }
        #expect(!matchedVM.isSystemDefaultInputMismatched)
    }

    @Test func brandLocalizationSubstitutesLegacyBrandNameForMIsayOnly() throws {
        let suiteName = "RemoteMicTests.BrandText.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.applicationLanguage = .simplifiedChinese
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let misayText = localization.brandText("about.preferences.show_dock_icon_help", brand: .misay)
        #expect(misayText.contains("MIsay"))
        #expect(!misayText.contains("SayAll"))

        let sayAllText = localization.brandText("about.preferences.show_dock_icon_help", brand: .sayAll)
        #expect(sayAllText.contains("SayAll"))
    }

    @MainActor
    @Test func popoverControllerHeadlessContainerLifecycle() throws {
        let suiteName = "RemoteMicTests.PopoverControllerLifecycle.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(
            settings: settings,
            resourceBundle: RemoteMicResourceBundle.mainOrDevelopment
        )
        let doubaoDevice = AudioDeviceInfo(
            id: 42,
            uid: DoubaoAudioDevicePolicy.deviceUID,
            name: DoubaoAudioDevicePolicy.deviceName
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [doubaoDevice]
        )
        let actions = RemoteControlPopoverActions(
            reconnect: {},
            openFullSettings: {},
            openMappingSettings: {},
            openPermissionsSettings: {},
            openDoubaoSetup: {},
            refreshAudioDevices: {},
            sendTestTone: {},
            toggleMacMicrophone: {},
            openOnboarding: {},
            openLogFolder: {},
            selectLanguage: { _ in },
            toggleDockIcon: {},
            quit: {}
        )
        var logs: [String] = []
        let controller = RemoteControlPopoverController(
            model: model,
            localization: localization,
            actions: actions,
            canPresentUI: { false },
            logger: { logs.append($0) }
        )
        defer { controller.tearDown(reason: "test_defer") }

        let anchorButton = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        #expect(!controller.isPopoverShown)
        #expect(!controller.isFloatingPanelShown)
        #expect(!controller.isAnySurfaceVisible)
        #expect(!controller.viewModel.isAttached)
        #expect(controller.viewModel.activeSubscriptionCount == 0)

        controller.showPopover(relativeTo: anchorButton, reason: "test_show")
        #expect(controller.isPopoverShown)
        #expect(!controller.isFloatingPanelShown)
        #expect(controller.isAnySurfaceVisible)
        #expect(!controller.viewModel.isDetached)
        #expect(controller.viewModel.isAttached)
        #expect(controller.viewModel.activeSubscriptionCount > 0)

        controller.detachToFloatingPanel(reason: "test_detach")
        #expect(!controller.isPopoverShown)
        #expect(controller.isFloatingPanelShown)
        #expect(controller.isAnySurfaceVisible)
        #expect(controller.viewModel.isDetached)
        #expect(controller.viewModel.isAttached)

        controller.dockBackToPopover(reason: "test_dock")
        #expect(controller.isPopoverShown)
        #expect(!controller.isFloatingPanelShown)
        #expect(controller.isAnySurfaceVisible)
        #expect(!controller.viewModel.isDetached)
        #expect(controller.viewModel.isAttached)

        controller.clearAnchorButton()
        controller.detachToFloatingPanel(reason: "test_detach_no_anchor")
        #expect(controller.isFloatingPanelShown)
        #expect(controller.viewModel.isDetached)

        controller.dockBackToPopover(reason: "test_dock_no_anchor")
        #expect(!controller.isPopoverShown)
        #expect(!controller.isFloatingPanelShown)
        #expect(!controller.isAnySurfaceVisible)
        #expect(!controller.viewModel.isDetached)
        #expect(!controller.viewModel.isAttached)
        #expect(controller.viewModel.activeSubscriptionCount == 0)

        controller.showPopover(relativeTo: anchorButton, reason: "test_reopen")
        #expect(controller.isPopoverShown)
        #expect(controller.viewModel.isAttached)

        controller.tearDown(reason: "test_teardown")
        #expect(!controller.isPopoverShown)
        #expect(!controller.isFloatingPanelShown)
        #expect(!controller.isAnySurfaceVisible)
        #expect(!controller.viewModel.isAttached)
        #expect(controller.viewModel.activeSubscriptionCount == 0)
        #expect(logs.contains { $0.contains("UI POPOVER phase=teardown reason=test_teardown") })
    }
}
