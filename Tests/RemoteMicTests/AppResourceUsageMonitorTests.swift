import Foundation
import Testing
@testable import RemoteMic

@Suite("App resource usage telemetry")
struct AppResourceUsageMonitorTests {
    @Test func memoryFormattingUsesMegabytesAndGigabytes() {
        #expect(AppResourceUsageSampler.formatMemoryBytes(0) == "--")
        #expect(AppResourceUsageSampler.formatMemoryBytes(512 * 1024) == "1 MB")
        #expect(AppResourceUsageSampler.formatMemoryBytes(42 * 1_048_576) == "42 MB")
        #expect(AppResourceUsageSampler.formatMemoryBytes(1_073_741_824) == "1.0 GB")
        #expect(AppResourceUsageSampler.formatMemoryBytes(1_610_612_736) == "1.5 GB")
    }

    @Test func cpuFormattingAndDeltaCalculationHandleEdgeCases() {
        #expect(AppResourceUsageSampler.formatCPUPercent(nil) == "--")
        #expect(AppResourceUsageSampler.formatCPUPercent(.nan) == "--")
        #expect(AppResourceUsageSampler.formatCPUPercent(-0.3) == "0.0%")
        #expect(AppResourceUsageSampler.formatCPUPercent(0.42) == "0.4%")
        #expect(AppResourceUsageSampler.formatCPUPercent(12.34) == "12.3%")

        #expect(AppResourceUsageSampler.cpuPercentage(
            previousCPUTime: 1.0,
            currentCPUTime: 1.5,
            elapsedWallSeconds: 2.0
        ) == 25.0)
        #expect(AppResourceUsageSampler.cpuPercentage(
            previousCPUTime: 1.0,
            currentCPUTime: 1.2,
            elapsedWallSeconds: 0.01
        ) == nil)
        #expect(AppResourceUsageSampler.cpuPercentage(
            previousCPUTime: 2.0,
            currentCPUTime: 1.8,
            elapsedWallSeconds: 1.0
        ) == 0)
    }

    @Test func liveProcessSamplerReadsRealMemoryAndCPUTime() {
        let memoryBytes = AppResourceUsageSampler.readMemoryBytes()
        #expect(memoryBytes > 1_048_576)
        let cpuTime = AppResourceUsageSampler.readProcessCPUTimeSeconds()
        #expect(cpuTime != nil)
        #expect((cpuTime ?? -1) >= 0)
    }

    @Test func resourceUsageBadgeIsWiredInPopoverAndSettingsHeaders() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let popoverSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/RemoteControlPopoverView.swift"),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"),
            encoding: .utf8
        )

        #expect(popoverSource.contains("AppResourceUsageBadge(style: .popoverHeader)"))
        #expect(settingsSource.contains("AppResourceUsageBadge(style: .settingsHeader)"))
    }
}
