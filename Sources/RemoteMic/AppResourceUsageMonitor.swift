import Darwin
import Foundation
import SwiftUI

struct AppResourceUsageSnapshot: Equatable {
    let memoryBytes: UInt64
    let cpuPercent: Double?

    var formattedMemory: String {
        AppResourceUsageSampler.formatMemoryBytes(memoryBytes)
    }

    var formattedCPU: String {
        AppResourceUsageSampler.formatCPUPercent(cpuPercent)
    }
}

enum AppResourceUsageSampler {
    private static let bytesPerMegabyte: Double = 1_048_576
    private static let bytesPerGigabyte: Double = 1_073_741_824

    static func formatMemoryBytes(_ bytes: UInt64) -> String {
        guard bytes > 0 else { return "--" }
        if Double(bytes) >= bytesPerGigabyte {
            return String(format: "%.1f GB", Double(bytes) / bytesPerGigabyte)
        }
        let megabytes = max(1, Int((Double(bytes) / bytesPerMegabyte).rounded()))
        return "\(megabytes) MB"
    }

    static func formatCPUPercent(_ percent: Double?) -> String {
        guard let percent, percent.isFinite else { return "--" }
        return String(format: "%.1f%%", max(0, percent))
    }

    static func cpuPercentage(
        previousCPUTime: Double,
        currentCPUTime: Double,
        elapsedWallSeconds: Double
    ) -> Double? {
        guard elapsedWallSeconds > 0.05,
              previousCPUTime.isFinite,
              currentCPUTime.isFinite
        else { return nil }
        let deltaCPU = currentCPUTime - previousCPUTime
        guard deltaCPU >= 0 else { return 0 }
        return (deltaCPU / elapsedWallSeconds) * 100.0
    }

    static func readMemoryBytes() -> UInt64 {
        var vmInfo = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let vmStatus = withUnsafeMutablePointer(to: &vmInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &vmCount)
            }
        }
        if vmStatus == KERN_SUCCESS, vmInfo.phys_footprint > 0 {
            return vmInfo.phys_footprint
        }

        var basicInfo = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size
        )
        let basicStatus = withUnsafeMutablePointer(to: &basicInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &basicCount)
            }
        }
        return basicStatus == KERN_SUCCESS ? basicInfo.resident_size : 0
    }

    static func readProcessCPUTimeSeconds() -> Double? {
        var threadTimes = task_thread_times_info_data_t()
        var threadCount = mach_msg_type_number_t(
            MemoryLayout<task_thread_times_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let threadStatus = withUnsafeMutablePointer(to: &threadTimes) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(threadCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_THREAD_TIMES_INFO), intPtr, &threadCount)
            }
        }

        var basicInfo = mach_task_basic_info()
        var basicCount = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size
        )
        let basicStatus = withUnsafeMutablePointer(to: &basicInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &basicCount)
            }
        }

        guard threadStatus == KERN_SUCCESS, basicStatus == KERN_SUCCESS else { return nil }
        return seconds(from: threadTimes.user_time)
            + seconds(from: threadTimes.system_time)
            + seconds(from: basicInfo.user_time)
            + seconds(from: basicInfo.system_time)
    }

    private static func seconds(from timeValue: time_value_t) -> Double {
        Double(timeValue.seconds) + Double(timeValue.microseconds) / 1_000_000.0
    }
}

/// Samples current-process memory (`phys_footprint`) and CPU percentage only while at
/// least one visible UI view retains it, so background menu-bar operation incurs zero
/// extra timer wakeups.
@MainActor
final class AppResourceUsageMonitor: ObservableObject {
    static let shared = AppResourceUsageMonitor()

    @Published private(set) var snapshot: AppResourceUsageSnapshot

    private var activeObserverCount = 0
    private var lastCPUTimeSeconds: Double?
    private var lastSampleUptime: TimeInterval?
    private var initialBurstWorkItem: DispatchWorkItem?
    private var pollingTimer: Timer?

    init() {
        snapshot = AppResourceUsageSnapshot(
            memoryBytes: AppResourceUsageSampler.readMemoryBytes(),
            cpuPercent: nil
        )
    }

    func retainSampling() {
        activeObserverCount += 1
        guard activeObserverCount == 1 else { return }
        startSampling()
    }

    func releaseSampling() {
        activeObserverCount = max(0, activeObserverCount - 1)
        guard activeObserverCount == 0 else { return }
        stopSampling()
    }

    private func startSampling() {
        // Refresh memory immediately; seed the CPU baseline on the next runloop turn after
        // initial popover/window layout finishes so the opening render does not spike CPU%.
        snapshot = AppResourceUsageSnapshot(
            memoryBytes: AppResourceUsageSampler.readMemoryBytes(),
            cpuPercent: snapshot.cpuPercent
        )
        lastCPUTimeSeconds = nil
        lastSampleUptime = nil

        initialBurstWorkItem?.cancel()
        initialBurstWorkItem = nil
        pollingTimer?.invalidate()
        pollingTimer = nil

        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeObserverCount > 0 else { return }
            self.lastCPUTimeSeconds = AppResourceUsageSampler.readProcessCPUTimeSeconds()
            self.lastSampleUptime = ProcessInfo.processInfo.systemUptime

            let work = DispatchWorkItem { [weak self] in
                self?.sampleNow()
            }
            self.initialBurstWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)

            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sampleNow()
                }
            }
            timer.tolerance = 0.4
            RunLoop.main.add(timer, forMode: .common)
            self.pollingTimer = timer
        }
    }

    private func stopSampling() {
        initialBurstWorkItem?.cancel()
        initialBurstWorkItem = nil
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    private func sampleNow() {
        guard activeObserverCount > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let memNow = AppResourceUsageSampler.readMemoryBytes()
        let cpuNow = AppResourceUsageSampler.readProcessCPUTimeSeconds()

        var computedCPU = snapshot.cpuPercent
        if let prevCPU = lastCPUTimeSeconds,
           let prevTime = lastSampleUptime,
           let cpuNow,
           let pct = AppResourceUsageSampler.cpuPercentage(
               previousCPUTime: prevCPU,
               currentCPUTime: cpuNow,
               elapsedWallSeconds: now - prevTime
           ) {
            computedCPU = pct
        }
        lastCPUTimeSeconds = cpuNow
        lastSampleUptime = now
        snapshot = AppResourceUsageSnapshot(memoryBytes: memNow, cpuPercent: computedCPU)
    }
}

struct AppResourceUsageBadge: View {
    enum Style {
        case popoverHeader
        case settingsHeader
    }

    let style: Style

    @ObservedObject private var monitor = AppResourceUsageMonitor.shared
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        Group {
            switch style {
            case .popoverHeader:
                HStack(spacing: 5) {
                    Text(monitor.snapshot.formattedMemory)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(1)

                    Rectangle()
                        .fill(palette.headerDivider)
                        .frame(width: 1, height: 9)

                    Text("\(localization.text("resource_usage.cpu_label")) \(monitor.snapshot.formattedCPU)")
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundColor(palette.textMuted)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 2)

            case .settingsHeader:
                HStack(spacing: 8) {
                    Text("\(localization.text("resource_usage.memory_label")) \(monitor.snapshot.formattedMemory)")
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(1)

                    Rectangle()
                        .fill(palette.headerDivider)
                        .frame(width: 1, height: 10)

                    Text("\(localization.text("resource_usage.cpu_label")) \(monitor.snapshot.formattedCPU)")
                        .font(.system(size: 12, weight: .regular))
                        .monospacedDigit()
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.pillBackground.opacity(colorScheme == .dark ? 0.55 : 0.7))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 1)
                        )
                )
            }
        }
        .help(
            String(
                format: localization.text("resource_usage.tooltip_format"),
                monitor.snapshot.formattedMemory,
                monitor.snapshot.formattedCPU
            )
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(
                format: localization.text("resource_usage.tooltip_format"),
                monitor.snapshot.formattedMemory,
                monitor.snapshot.formattedCPU
            )
        )
        .onAppear {
            monitor.retainSampling()
        }
        .onDisappear {
            monitor.releaseSampling()
        }
    }
}
