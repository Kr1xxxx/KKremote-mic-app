import AppKit
import CoreGraphics
import SwiftUI

enum RecordingLimitHUDLayout: Sendable {
    static let contentPadding: CGFloat = 16
    static let defaultTopMargin: CGFloat = 20
    static let edgePadding: CGFloat = 8

    static func defaultOrigin(
        visibleFrame: CGRect,
        panelSize: CGSize
    ) -> CGPoint {
        let safeWidth = sanitizedLength(panelSize.width)
        let safeHeight = sanitizedLength(panelSize.height)
        guard isValidRect(visibleFrame) else {
            return .zero
        }
        let proposed = CGPoint(
            x: visibleFrame.midX - safeWidth / 2,
            y: visibleFrame.maxY - safeHeight - defaultTopMargin
        )
        return clamp(
            proposed,
            panelSize: CGSize(width: safeWidth, height: safeHeight),
            inside: visibleFrame
        )
    }

    static func targetVisibleFrame(
        for proposed: CGPoint,
        panelSize: CGSize,
        visibleFrames: [CGRect],
        fallbackVisibleFrame: CGRect
    ) -> CGRect {
        let validFrames = visibleFrames.filter(isValidRect)
        let resolvedFallback = isValidRect(fallbackVisibleFrame)
            ? fallbackVisibleFrame
            : (validFrames.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900))
        guard !validFrames.isEmpty else {
            return resolvedFallback
        }
        guard proposed.x.isFinite, proposed.y.isFinite else {
            return resolvedFallback
        }

        let safeSize = CGSize(
            width: max(1, sanitizedLength(panelSize.width)),
            height: max(1, sanitizedLength(panelSize.height))
        )
        let proposedRect = CGRect(origin: proposed, size: safeSize)

        var bestIntersectionFrame: CGRect?
        var bestIntersectionArea: CGFloat = 0
        for frame in validFrames {
            let intersection = frame.intersection(proposedRect)
            if !intersection.isNull, !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > bestIntersectionArea {
                    bestIntersectionArea = area
                    bestIntersectionFrame = frame
                }
            }
        }
        if let bestIntersectionFrame {
            return bestIntersectionFrame
        }

        let center = CGPoint(x: proposedRect.midX, y: proposedRect.midY)
        var nearestFrame = validFrames[0]
        var nearestDistanceSquared = CGFloat.greatestFiniteMagnitude
        for frame in validFrames {
            let clampedX = min(max(center.x, frame.minX), frame.maxX)
            let clampedY = min(max(center.y, frame.minY), frame.maxY)
            let dx = center.x - clampedX
            let dy = center.y - clampedY
            let distanceSquared = dx * dx + dy * dy
            if distanceSquared < nearestDistanceSquared {
                nearestDistanceSquared = distanceSquared
                nearestFrame = frame
            }
        }
        return nearestFrame
    }

    static func clampedOrigin(
        _ proposed: CGPoint,
        panelSize: CGSize,
        visibleFrames: [CGRect],
        fallbackVisibleFrame: CGRect
    ) -> CGPoint {
        let target = targetVisibleFrame(
            for: proposed,
            panelSize: panelSize,
            visibleFrames: visibleFrames,
            fallbackVisibleFrame: fallbackVisibleFrame
        )
        guard proposed.x.isFinite, proposed.y.isFinite else {
            return defaultOrigin(visibleFrame: target, panelSize: panelSize)
        }
        return clamp(
            proposed,
            panelSize: CGSize(
                width: sanitizedLength(panelSize.width),
                height: sanitizedLength(panelSize.height)
            ),
            inside: target
        )
    }

    static func resolvedOrigin(
        preferredOrigin: CGPoint?,
        panelSize: CGSize,
        visibleFrames: [CGRect],
        fallbackVisibleFrame: CGRect
    ) -> CGPoint {
        if let preferredOrigin, preferredOrigin.x.isFinite, preferredOrigin.y.isFinite {
            return clampedOrigin(
                preferredOrigin,
                panelSize: panelSize,
                visibleFrames: visibleFrames,
                fallbackVisibleFrame: fallbackVisibleFrame
            )
        }
        let target = isValidRect(fallbackVisibleFrame)
            ? fallbackVisibleFrame
            : (visibleFrames.first(where: isValidRect) ?? CGRect(x: 0, y: 0, width: 1440, height: 900))
        return defaultOrigin(visibleFrame: target, panelSize: panelSize)
    }

    private static func clamp(
        _ proposed: CGPoint,
        panelSize: CGSize,
        inside visibleFrame: CGRect
    ) -> CGPoint {
        let horizontalInset: CGFloat = panelSize.width + edgePadding * 2 <= visibleFrame.width
            ? edgePadding
            : 0
        let verticalInset: CGFloat = panelSize.height + edgePadding * 2 <= visibleFrame.height
            ? edgePadding
            : 0
        let minX = visibleFrame.minX + horizontalInset
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - horizontalInset)
        let minY = visibleFrame.minY + verticalInset
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - verticalInset)
        return CGPoint(
            x: min(max(proposed.x, minX), maxX),
            y: min(max(proposed.y, minY), maxY)
        )
    }

    private static func sanitizedLength(_ value: CGFloat) -> CGFloat {
        value.isFinite && value > 0 ? value : 0
    }

    private static func isValidRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite &&
            rect.minY.isFinite &&
            rect.width.isFinite &&
            rect.height.isFinite &&
            rect.width > 0 &&
            rect.height > 0
    }
}

struct RecordingLimitHUDCopy: Equatable, Sendable {
    let countdownTitle: String
    let limitReachedTitle: String
    let positioningPrompt: String
    let doneButtonTitle: String

    func title(forRemainingSeconds remainingSeconds: Int) -> String {
        remainingSeconds > 0 ? countdownTitle : limitReachedTitle
    }

    func countdownBadge(remainingSeconds: Int) -> String {
        "\(max(0, remainingSeconds))s"
    }

    static func resolved(
        language: AppLanguage = .system,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> RecordingLimitHUDCopy {
        let usesChinese: Bool
        switch language {
        case .simplifiedChinese:
            usesChinese = true
        case .english:
            usesChinese = false
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? ""
            usesChinese = first.hasPrefix("zh")
        }

        if usesChinese {
            return RecordingLimitHUDCopy(
                countdownTitle: "录音即将达上限",
                limitReachedTitle: "已达建议录音时长",
                positioningPrompt: "录音上限倒计时 · 拖动调整位置",
                doneButtonTitle: "完成"
            )
        }
        return RecordingLimitHUDCopy(
            countdownTitle: "Recording Limit Soon",
            limitReachedTitle: "Suggested Limit Reached",
            positioningPrompt: "Recording Limit HUD · Drag to Move",
            doneButtonTitle: "Done"
        )
    }
}

@MainActor
final class RecordingLimitHUDController {
    static let shared = RecordingLimitHUDController()

    private enum DisplayMode: Equatable {
        case hidden
        case countdown
        case positioning
    }

    private let languageProvider: () -> AppLanguage
    private let logger: (String) -> Void
    private let canPresentPanel: @MainActor () -> Bool

    private var panel: RecordingLimitHUDPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var panelWindowDelegate: PanelWindowDelegate?
    private var displayMode: DisplayMode = .hidden
    private var latestCountdownPhase: RecordingLimitCountdownPhase = .hidden
    private(set) var latestPreferredOrigin: CGPoint?
    private var positioningOriginChanged: ((CGPoint) -> Void)?
    private var positioningFinished: (() -> Void)?
    private var lastEmittedIntegerOrigin: (Int, Int)?
    private var isUpdatingFrameProgrammatically = false
    private var didDragDuringPositioning = false

    private(set) var isPositioningModeActive: Bool = false

    init(
        languageProvider: @escaping () -> AppLanguage = RecordingLimitHUDController.defaultLanguage,
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) },
        canPresentPanel: @escaping @MainActor () -> Bool = { NSApp != nil }
    ) {
        self.languageProvider = languageProvider
        self.logger = logger
        self.canPresentPanel = canPresentPanel
    }

    func updateCountdown(
        phase: RecordingLimitCountdownPhase,
        preferredOrigin: CGPoint?
    ) {
        latestCountdownPhase = phase
        let sanitizedOrigin = Self.sanitizedOrigin(preferredOrigin)
        if !isPositioningModeActive {
            latestPreferredOrigin = sanitizedOrigin
        }

        guard !isPositioningModeActive else { return }

        switch phase {
        case .hidden:
            guard panel != nil || displayMode != .hidden else { return }
            dismissPanelIfVisible(reason: "countdown_ended")
        case let .counting(remainingSeconds, elapsedSeconds):
            guard canPresentPanel() else { return }
            renderCountdown(
                remainingSeconds: remainingSeconds,
                elapsedSeconds: elapsedSeconds,
                preferredOrigin: sanitizedOrigin
            )
        }
    }

    func togglePositionAdjustmentMode(
        currentOrigin: CGPoint?,
        onOriginChanged: @escaping (CGPoint) -> Void,
        onFinished: @escaping () -> Void
    ) {
        if isPositioningModeActive {
            endPositionAdjustmentMode()
            return
        }

        let sanitizedOrigin = Self.sanitizedOrigin(currentOrigin)
        isPositioningModeActive = true
        didDragDuringPositioning = false
        positioningOriginChanged = onOriginChanged
        positioningFinished = onFinished
        latestPreferredOrigin = sanitizedOrigin
        lastEmittedIntegerOrigin = nil

        guard canPresentPanel() else {
            displayMode = .positioning
            logger("RECORDING LIMIT HUD phase=positioning_started headless=true")
            return
        }

        renderPositioningPreview(preferredOrigin: sanitizedOrigin)
    }

    func endPositionAdjustmentMode() {
        endPositionAdjustmentMode(persistOrigin: true)
    }

    func endPositionAdjustmentMode(persistOrigin: Bool) {
        guard isPositioningModeActive else { return }

        var finalOrigin: CGPoint?
        if persistOrigin {
            finalOrigin = Self.sanitizedOrigin(latestPreferredOrigin)
            if didDragDuringPositioning, let panel {
                let currentOrigin = panel.frame.origin
                let clamped = clampedOriginForCurrentScreens(
                    proposed: currentOrigin,
                    panelSize: panel.frame.size
                )
                if let validClamped = Self.sanitizedOrigin(clamped) {
                    if abs(validClamped.x - currentOrigin.x) > 0.5 || abs(validClamped.y - currentOrigin.y) > 0.5 {
                        isUpdatingFrameProgrammatically = true
                        panel.setFrameOrigin(validClamped)
                        isUpdatingFrameProgrammatically = false
                    }
                    finalOrigin = validClamped
                    latestPreferredOrigin = validClamped
                    emitOriginIfChanged(validClamped)
                }
            }
        } else {
            latestPreferredOrigin = nil
            finalOrigin = nil
        }

        isPositioningModeActive = false
        didDragDuringPositioning = false
        let finishHandler = positioningFinished
        positioningOriginChanged = nil
        positioningFinished = nil
        lastEmittedIntegerOrigin = nil

        if let safeFinalOrigin = Self.sanitizedOrigin(finalOrigin) {
            logger(
                "RECORDING LIMIT HUD phase=positioning_finished " +
                    "x=\(Int(safeFinalOrigin.x.rounded())) y=\(Int(safeFinalOrigin.y.rounded()))"
            )
        } else if !canPresentPanel() {
            logger("RECORDING LIMIT HUD phase=positioning_finished headless=true")
        } else {
            logger("RECORDING LIMIT HUD phase=positioning_finished")
        }

        finishHandler?()

        switch latestCountdownPhase {
        case .hidden:
            dismissPanelIfVisible(reason: "positioning_finished")
        case let .counting(remainingSeconds, elapsedSeconds):
            if canPresentPanel() {
                renderCountdown(
                    remainingSeconds: remainingSeconds,
                    elapsedSeconds: elapsedSeconds,
                    preferredOrigin: latestPreferredOrigin
                )
            } else {
                dismissPanelIfVisible(reason: "positioning_finished")
            }
        }
    }

    func hide(reason: String = "stopped") {
        if isPositioningModeActive {
            isPositioningModeActive = false
            didDragDuringPositioning = false
            let finishHandler = positioningFinished
            positioningOriginChanged = nil
            positioningFinished = nil
            lastEmittedIntegerOrigin = nil
            finishHandler?()
        }
        latestCountdownPhase = .hidden
        dismissPanelIfVisible(reason: reason)
    }

    private func renderCountdown(
        remainingSeconds: Int,
        elapsedSeconds: Int,
        preferredOrigin: CGPoint?
    ) {
        guard canPresentPanel() else {
            dismissPanelIfVisible(reason: "headless")
            return
        }
        let copy = RecordingLimitHUDCopy.resolved(language: languageProvider())
        let view = RecordingLimitHUDView(
            mode: .countdown(
                remainingSeconds: remainingSeconds,
                elapsedSeconds: elapsedSeconds
            ),
            copy: copy,
            onFinishPositioning: {}
        )
        let metrics = presentView(
            AnyView(view),
            preferredOrigin: preferredOrigin,
            interactive: false
        )
        guard let metrics else {
            dismissPanelIfVisible(reason: "no_screen")
            return
        }

        let previousMode = displayMode
        displayMode = .countdown
        if previousMode != .countdown {
            logger(
                "RECORDING LIMIT HUD phase=shown mode=countdown " +
                    "remaining_s=\(remainingSeconds) elapsed_s=\(elapsedSeconds) " +
                    "width=\(Int(metrics.size.width.rounded())) " +
                    "height=\(Int(metrics.size.height.rounded())) " +
                    "x=\(Int(metrics.origin.x.rounded())) " +
                    "y=\(Int(metrics.origin.y.rounded()))"
            )
        }
    }

    private func renderPositioningPreview(preferredOrigin: CGPoint?) {
        let copy = RecordingLimitHUDCopy.resolved(language: languageProvider())
        let view = RecordingLimitHUDView(
            mode: .positioning,
            copy: copy,
            onFinishPositioning: { [weak self] in
                self?.endPositionAdjustmentMode()
            }
        )
        let metrics = presentView(
            AnyView(view),
            preferredOrigin: preferredOrigin,
            interactive: true
        )
        guard let metrics else {
            displayMode = .positioning
            logger("RECORDING LIMIT HUD phase=positioning_started screen_unavailable=true")
            return
        }

        displayMode = .positioning
        logger(
            "RECORDING LIMIT HUD phase=positioning_started " +
                "width=\(Int(metrics.size.width.rounded())) " +
                "height=\(Int(metrics.size.height.rounded())) " +
                "x=\(Int(metrics.origin.x.rounded())) " +
                "y=\(Int(metrics.origin.y.rounded()))"
        )
    }

    private func presentView(
        _ rootView: AnyView,
        preferredOrigin: CGPoint?,
        interactive: Bool
    ) -> (origin: CGPoint, size: CGSize)? {
        guard let fallbackVisibleFrame = fallbackScreenVisibleFrame() else {
            return nil
        }

        let host = ensureHostingView()
        host.rootView = rootView
        host.layoutSubtreeIfNeeded()

        var size = host.fittingSize
        if !size.width.isFinite || !size.height.isFinite || size.width < 1 || size.height < 1 {
            size = NSSize(width: 240, height: 68)
        }
        size.width = min(max(size.width, 160), 460)
        size.height = min(max(size.height, 44), 120)

        let panel = ensurePanel()
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let origin = RecordingLimitHUDLayout.resolvedOrigin(
            preferredOrigin: preferredOrigin,
            panelSize: size,
            visibleFrames: visibleFrames,
            fallbackVisibleFrame: fallbackVisibleFrame
        )

        isUpdatingFrameProgrammatically = true
        panel.ignoresMouseEvents = !interactive
        panel.isMovable = interactive
        panel.isMovableByWindowBackground = interactive
        panel.setContentSize(size)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        host.frame = NSRect(origin: .zero, size: size)
        isUpdatingFrameProgrammatically = false

        panel.orderFrontRegardless()
        return (origin, size)
    }

    private func dismissPanelIfVisible(reason: String) {
        if let panel {
            panel.ignoresMouseEvents = true
            panel.isMovable = false
            panel.isMovableByWindowBackground = false
            panel.orderOut(nil)
            panel.delegate = nil
            panel.contentView = nil
        }
        panel = nil
        hostingView = nil
        panelWindowDelegate = nil
        if displayMode != .hidden {
            displayMode = .hidden
            logger("RECORDING LIMIT HUD phase=hidden reason=\(AppLogger.stableToken(reason))")
        }
    }

    private func handlePanelDidMove() {
        guard isPositioningModeActive,
              !isUpdatingFrameProgrammatically,
              let panel
        else { return }

        didDragDuringPositioning = true

        // Allow AppKit's live WindowServer drag to move freely across monitor seams;
        // persist the clamped target origin without mutating panel.frame.origin mid-drag,
        // and perform any final edge snap when positioning ends.
        let clamped = clampedOriginForCurrentScreens(
            proposed: panel.frame.origin,
            panelSize: panel.frame.size
        )
        guard let validClamped = Self.sanitizedOrigin(clamped) else { return }
        latestPreferredOrigin = validClamped
        emitOriginIfChanged(validClamped)
    }

    private func emitOriginIfChanged(_ origin: CGPoint) {
        guard let sanitized = Self.sanitizedOrigin(origin) else { return }
        let rounded = (Int(sanitized.x.rounded()), Int(sanitized.y.rounded()))
        if let last = lastEmittedIntegerOrigin, last == rounded {
            return
        }
        lastEmittedIntegerOrigin = rounded
        positioningOriginChanged?(
            CGPoint(x: CGFloat(rounded.0), y: CGFloat(rounded.1))
        )
    }

    private func clampedOriginForCurrentScreens(
        proposed: CGPoint,
        panelSize: CGSize
    ) -> CGPoint {
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let fallback = fallbackScreenVisibleFrame()
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return RecordingLimitHUDLayout.clampedOrigin(
            proposed,
            panelSize: panelSize,
            visibleFrames: visibleFrames,
            fallbackVisibleFrame: fallback
        )
    }

    private func fallbackScreenVisibleFrame() -> CGRect? {
        if let screen = ActionFeedbackScreenResolver.preferredScreen() {
            return screen.visibleFrame
        }
        return NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame
    }

    private func ensureHostingView() -> NSHostingView<AnyView> {
        if let hostingView { return hostingView }
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        host.autoresizingMask = [.width, .height]
        hostingView = host
        return host
    }

    private func ensurePanel() -> RecordingLimitHUDPanel {
        if let panel { return panel }
        let panel = RecordingLimitHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 68),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovable = false
        panel.isMovableByWindowBackground = false

        let delegate = PanelWindowDelegate { [weak self] in
            self?.handlePanelDidMove()
        }
        panelWindowDelegate = delegate
        panel.delegate = delegate

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 68))
        container.autoresizingMask = [.width, .height]
        let host = ensureHostingView()
        host.frame = container.bounds
        container.addSubview(host)
        panel.contentView = container
        self.panel = panel
        return panel
    }

    nonisolated private static func sanitizedOrigin(_ origin: CGPoint?) -> CGPoint? {
        let maximumCoordinate = CGFloat(Int.max / 2)
        guard let origin,
              origin.x.isFinite,
              origin.y.isFinite,
              abs(origin.x) < maximumCoordinate,
              abs(origin.y) < maximumCoordinate
        else { return nil }
        return origin
    }

    nonisolated private static func defaultLanguage() -> AppLanguage {
        guard let rawValue = UserDefaults.standard.string(forKey: "applicationLanguage"),
              let language = AppLanguage(rawValue: rawValue)
        else {
            return .system
        }
        return language
    }
}

private final class RecordingLimitHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PanelWindowDelegate: NSObject, NSWindowDelegate {
    private let onDidMove: @MainActor () -> Void

    init(onDidMove: @escaping @MainActor () -> Void) {
        self.onDidMove = onDidMove
    }

    func windowDidMove(_ notification: Notification) {
        onDidMove()
    }
}

private struct RecordingLimitHUDView: View {
    enum Mode {
        case countdown(remainingSeconds: Int, elapsedSeconds: Int)
        case positioning
    }

    let mode: Mode
    let copy: RecordingLimitHUDCopy
    let onFinishPositioning: @MainActor () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHoveringDone = false

    private var isDark: Bool { colorScheme == .dark }
    private var palette: PopoverPalette { PopoverPalette(colorScheme: colorScheme) }

    var body: some View {
        let pillShape = Capsule(style: .continuous)
        Group {
            switch mode {
            case let .countdown(remainingSeconds, _):
                countdownContent(remainingSeconds: remainingSeconds)
            case .positioning:
                positioningContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            pillShape
                .fill(backgroundColor)
        )
        .overlay(
            pillShape
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .overlay(
            pillShape
                .inset(by: 1)
                .strokeBorder(
                    Color.white.opacity(isDark ? 0.06 : 0.65),
                    lineWidth: 0.75
                )
        )
        .shadow(
            color: Color.black.opacity(isDark ? 0.42 : 0.12),
            radius: 12,
            x: 0,
            y: 5
        )
        .padding(RecordingLimitHUDLayout.contentPadding)
        .fixedSize()
    }

    private func countdownContent(remainingSeconds: Int) -> some View {
        let isCritical = remainingSeconds <= 3
        let accent = countdownAccentColor(isCritical: isCritical)
        return HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(accent.opacity(isDark ? 0.24 : 0.14))
                    .frame(width: 24, height: 24)
                Image(systemName: isCritical ? "exclamationmark.circle.fill" : "mic.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(accent)
            }

            Text(copy.title(forRemainingSeconds: remainingSeconds))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)

            Text(copy.countdownBadge(remainingSeconds: remainingSeconds))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(accent)
                )
        }
    }

    private var positioningContent: some View {
        let buttonFill: Color = {
            if isDark {
                return isHoveringDone ? Color(hex: 0x2B5FD6) : Color(hex: 0x336BE6)
            }
            return isHoveringDone ? Color(hex: 0x2355C8) : Color(hex: 0x2B62DE)
        }()
        return HStack(spacing: 10) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(positioningAccentColor)

            Text(copy.positioningPrompt)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)

            Button {
                onFinishPositioning()
            } label: {
                Text(copy.doneButtonTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(buttonFill)
                    )
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHoveringDone = hovering
            }
        }
    }

    private var backgroundColor: Color {
        palette.cardBackground.opacity(isDark ? 0.96 : 0.98)
    }

    private var positioningAccentColor: Color {
        palette.toggleAccentDot
    }

    private func countdownAccentColor(isCritical: Bool) -> Color {
        isCritical ? palette.statusRed : palette.statusAmber
    }

    private var borderColor: Color {
        switch mode {
        case let .countdown(remainingSeconds, _):
            return countdownAccentColor(isCritical: remainingSeconds <= 3)
                .opacity(isDark ? 0.55 : 0.38)
        case .positioning:
            return palette.pillActiveBorder
        }
    }
}
