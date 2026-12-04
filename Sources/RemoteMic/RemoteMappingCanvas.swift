import AppKit
import SwiftUI

enum RemoteMappingSide: Equatable {
    case left
    case right
}

/// 画布按键卡的共享视觉规格。
///
/// 三种遥控器的画布由三份代码绘制：宿主的小米画布、私有包的 Siri 与 Chromecast 画布。
/// 按住胶囊以前各自写死样式——2026-10-31 只把宿主侧改成与三个动作格子一致的灰底，
/// 另外两处仍是浅橙底，于是同一页面切到不同遥控器，「按住」长得不一样。
/// 规格集中在这里，私有画布必须按 `Testing/HardwareCompatibilityContract.md`
/// 的「按键设置页共享合同」给出同样的数值，不得各自另写一套。
enum RemoteMappingCardChrome {
    enum HoldChip {
        static let fontSize: CGFloat = 12
        static let fontWeight = Font.Weight.semibold
        static let horizontalPadding: CGFloat = 6
        static let verticalPadding: CGFloat = 2
        static let cornerRadius: CGFloat = 5
        /// 与单击/双击/长按三个动作格子同底：中性灰，不用强调色。
        static let background = AnyShapeStyle(.quaternary)
    }
}

struct RemoteMappingPlacement: Identifiable {
    let button: RemoteButton
    let side: RemoteMappingSide
    let anchor: UnitPoint
    let targetY: CGFloat

    var id: RemoteButton { button }
}

enum RemoteMappingLayout {
    static let canvasHeight: CGFloat = 570
    static let remoteSize = CGSize(width: 251, height: 510)
    static let arrowCardGap: CGFloat = 7

    static let buttonPlacements: [RemoteMappingPlacement] = [
        RemoteMappingPlacement(button: .power, side: .left, anchor: UnitPoint(x: 0.386, y: 0.099), targetY: 0.08),
        RemoteMappingPlacement(button: .up, side: .left, anchor: UnitPoint(x: 0.502, y: 0.179), targetY: 0.23),
        RemoteMappingPlacement(button: .left, side: .left, anchor: UnitPoint(x: 0.362, y: 0.246), targetY: 0.38),
        RemoteMappingPlacement(button: .back, side: .left, anchor: UnitPoint(x: 0.406, y: 0.389), targetY: 0.53),
        RemoteMappingPlacement(button: .home, side: .left, anchor: UnitPoint(x: 0.406, y: 0.479), targetY: 0.68),
        RemoteMappingPlacement(button: .menu, side: .left, anchor: UnitPoint(x: 0.406, y: 0.569), targetY: 0.83),
        RemoteMappingPlacement(button: .right, side: .right, anchor: UnitPoint(x: 0.638, y: 0.246), targetY: 0.215),
        RemoteMappingPlacement(button: .ok, side: .right, anchor: UnitPoint(x: 0.502, y: 0.246), targetY: 0.36),
        RemoteMappingPlacement(button: .down, side: .right, anchor: UnitPoint(x: 0.502, y: 0.317), targetY: 0.505),
        RemoteMappingPlacement(button: .volumeUp, side: .right, anchor: UnitPoint(x: 0.604, y: 0.390), targetY: 0.65),
        RemoteMappingPlacement(button: .volumeDown, side: .right, anchor: UnitPoint(x: 0.604, y: 0.480), targetY: 0.795),
        RemoteMappingPlacement(button: .tv, side: .right, anchor: UnitPoint(x: 0.604, y: 0.569), targetY: 0.94),
    ]

    static let voiceAnchor = UnitPoint(x: 0.630, y: 0.099)
    static let voiceTargetY: CGFloat = 0.07

    static func remotePoint(for anchor: UnitPoint, canvasWidth: CGFloat) -> CGPoint {
        let remoteOrigin = CGPoint(
            x: canvasWidth / 2 - remoteSize.width / 2,
            y: (canvasHeight - remoteSize.height) / 2
        )
        return CGPoint(
            x: remoteOrigin.x + remoteSize.width * anchor.x,
            y: remoteOrigin.y + remoteSize.height * anchor.y
        )
    }

    static func cardEdgePoint(
        side: RemoteMappingSide,
        targetY: CGFloat,
        canvasWidth: CGFloat,
        cardWidth: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: side == .left ? cardWidth : canvasWidth - cardWidth,
            y: canvasHeight * targetY
        )
    }

    static func cardWidth(for canvasWidth: CGFloat) -> CGFloat {
        min(300, max(206, (canvasWidth - 196) / 2))
    }

    static func canvasScale(
        for availableWidth: CGFloat,
        isMIsay: Bool = AppBrandIdentity.current.isMIsay
    ) -> CGFloat {
        guard isMIsay else { return 1.0 }
        let referenceWidth: CGFloat = 866
        return min(0.80, max(0.66, availableWidth / referenceWidth))
    }

    static func connectionControlPoints(
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide
    ) -> (start: CGPoint, end: CGPoint) {
        let direction: CGFloat = side == .left ? -1 : 1
        let distance = min(70, max(34, abs(end.x - start.x) * 0.58))
        let endpointDistance = min(42, max(24, distance * 0.6))
        return (
            CGPoint(x: start.x + direction * distance, y: start.y),
            CGPoint(x: end.x - direction * endpointDistance, y: end.y)
        )
    }

    static func arrowTip(cardEdge: CGPoint, side: RemoteMappingSide) -> CGPoint {
        let direction: CGFloat = side == .left ? -1 : 1
        return CGPoint(
            x: cardEdge.x - direction * arrowCardGap,
            y: cardEdge.y
        )
    }
}

/// 卡片动作的来源。只有继承项在窄卡片上加链接图标；显式动作的来源
/// 在编辑区和悬停帮助里完整呈现，避免图标占用动作名宽度。
enum RemoteMappingActionSource {
    case base
    case inherited
    case explicit
    case unavailable
}

struct RemoteMappingCanvas: View {
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var measuredWidth: CGFloat = 676

    @Binding var selectedButton: RemoteButton
    let activeButtons: Set<RemoteButton>
    let voiceActive: Bool
    /// 画布真机图跟随所选型号；目录里没有的型号仍回退 RC003 旧图。
    var remoteModel: XiaomiRemoteModel? = nil
    let actionSummary: (RemoteButton, ButtonTrigger) -> String
    let holdSummary: (RemoteButton) -> String
    /// 悬停时显示的完整形态（例如 `⌘ Command + ⇧ Shift + H`）；卡片正文用 `actionSummary`。
    var actionDetail: ((RemoteButton, ButtonTrigger) -> String)? = nil
    /// 方案编辑时的动作来源；继承项在窄卡片上用链接图标标记。
    var actionSource: ((RemoteButton, ButtonTrigger) -> RemoteMappingActionSource)? = nil
    /// 已配置动作的文字使用系统主题色；未配置的“无动作”保持次要文字色。
    var actionConfigured: ((RemoteButton, ButtonTrigger) -> Bool)? = nil
    let onEdit: (RemoteButton, ButtonTrigger) -> Void
    let onEditHold: (RemoteButton) -> Void
    var onVoiceSettings: () -> Void = {}
    /// 方案作用域只覆盖 10 个普通按键；不在范围内的按键置灰且不可点。
    var reservedButtons: Set<RemoteButton> = []

    var body: some View {
        let isMIsay = AppBrandIdentity.current.isMIsay
        let containerScale = RemoteMappingLayout.canvasScale(
            for: measuredWidth,
            isMIsay: isMIsay
        )
        GeometryReader { geometry in
            let availableWidth = max(1, geometry.size.width)
            let scale = RemoteMappingLayout.canvasScale(
                for: availableWidth,
                isMIsay: isMIsay
            )
            let logicalWidth = scale < 1 ? availableWidth / scale : availableWidth
            let metrics = Metrics(width: logicalWidth)
            ZStack {
                MappingRemotePhoto(model: remoteModel)
                    .frame(
                        width: RemoteMappingLayout.remoteSize.width,
                        height: RemoteMappingLayout.remoteSize.height
                    )
                    .position(x: metrics.remoteCenterX, y: RemoteMappingLayout.canvasHeight / 2)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                connectionLines(metrics: metrics)

                ForEach(RemoteMappingLayout.buttonPlacements) { placement in
                    mappingCard(placement.button)
                        .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                        .position(
                            x: metrics.cardCenterX(for: placement.side),
                            y: RemoteMappingLayout.canvasHeight * placement.targetY
                        )
                }

                voiceCard
                    .frame(width: metrics.cardWidth, height: metrics.cardHeight)
                    .position(
                        x: metrics.cardCenterX(for: .right),
                        y: RemoteMappingLayout.canvasHeight * RemoteMappingLayout.voiceTargetY
                    )
            }
            .frame(width: logicalWidth, height: RemoteMappingLayout.canvasHeight)
            .scaleEffect(scale, anchor: .top)
            .frame(
                width: availableWidth,
                height: RemoteMappingLayout.canvasHeight * scale,
                alignment: .top
            )
            .onAppear {
                if abs(measuredWidth - availableWidth) > 0.5 {
                    measuredWidth = availableWidth
                }
            }
            .onChange(of: availableWidth) { _, newWidth in
                if abs(measuredWidth - newWidth) > 0.5 {
                    measuredWidth = newWidth
                }
            }
        }
        .frame(height: RemoteMappingLayout.canvasHeight * containerScale)
    }

    private func connectionLines(metrics: Metrics) -> some View {
        Canvas { context, _ in
            for placement in RemoteMappingLayout.buttonPlacements {
                drawConnection(
                    context: &context,
                    start: metrics.remotePoint(for: placement.anchor),
                    end: metrics.cardEdgePoint(side: placement.side, targetY: placement.targetY),
                    side: placement.side,
                    selected: selectedButton == placement.button,
                    showsAnchor: activeButtons.contains(placement.button)
                )
            }
            drawConnection(
                context: &context,
                start: metrics.remotePoint(for: RemoteMappingLayout.voiceAnchor),
                end: metrics.cardEdgePoint(side: .right, targetY: RemoteMappingLayout.voiceTargetY),
                side: .right,
                selected: voiceActive,
                showsAnchor: voiceActive
            )
        }
        .allowsHitTesting(false)
    }

    private func drawConnection(
        context: inout GraphicsContext,
        start: CGPoint,
        end: CGPoint,
        side: RemoteMappingSide,
        selected: Bool,
        showsAnchor: Bool
    ) {
        let arrowTip = RemoteMappingLayout.arrowTip(cardEdge: end, side: side)
        let controls = RemoteMappingLayout.connectionControlPoints(
            start: start,
            end: arrowTip,
            side: side
        )
        var path = Path()
        path.move(to: start)
        path.addCurve(to: arrowTip, control1: controls.start, control2: controls.end)

        let color = selected ? Color.accentColor : Color.secondary.opacity(0.42)
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(
                lineWidth: selected ? 1.6 : 1.0,
                lineCap: .round,
                lineJoin: .round
            )
        )
        if showsAnchor {
            context.fill(
                Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)),
                with: .color(Color.orange)
            )
        }

        let direction: CGFloat = side == .left ? -1 : 1
        var arrow = Path()
        arrow.move(to: arrowTip)
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y - 4))
        arrow.addLine(to: CGPoint(x: arrowTip.x - direction * 6, y: arrowTip.y + 4))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
    }

    /// 卡片正文是紧凑形态，完整形态只在悬停时出现。
    private func actionHelp(button: RemoteButton, trigger: ButtonTrigger) -> String {
        let prefix =
            "\(button.displayName(using: localization)) · \(trigger.displayName(using: localization))"
        guard let detail = actionDetail?(button, trigger), !detail.isEmpty else { return prefix }
        return "\(prefix) — \(detail)"
    }

    private func mappingCard(_ button: RemoteButton) -> some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let selected = selectedButton == button
        let active = activeButtons.contains(button)
        let reserved = reservedButtons.contains(button)
        let cardShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let slotShape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let cardFill: Color = {
            if active { return palette.statusAmber.opacity(colorScheme == .dark ? 0.18 : 0.14) }
            if selected { return palette.pillActiveBackground }
            return palette.cardBackground
        }()
        let cardBorder: Color = {
            if active { return palette.statusAmber.opacity(0.68) }
            if selected { return palette.pillActiveBorder }
            return palette.cardBorder
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: button.systemImage)
                    .foregroundStyle(selected ? palette.pillActiveText : palette.iconSecondary)
                    .frame(width: 14)
                Text(button.displayName(using: localization))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? palette.pillActiveText : palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    selectedButton = button
                    onEditHold(button)
                } label: {
                    Text(holdSummary(button))
                        .font(.system(
                            size: RemoteMappingCardChrome.HoldChip.fontSize,
                            weight: RemoteMappingCardChrome.HoldChip.fontWeight
                        ))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, RemoteMappingCardChrome.HoldChip.horizontalPadding)
                        .padding(.vertical, RemoteMappingCardChrome.HoldChip.verticalPadding)
                        .background(
                            RemoteMappingCardChrome.HoldChip.background,
                            in: RoundedRectangle(
                                cornerRadius: RemoteMappingCardChrome.HoldChip.cornerRadius
                            )
                        )
                }
                .buttonStyle(.plain)
                .help("\(button.displayName(using: localization)) · \(holdSummary(button))")
            }

            HStack(spacing: 4) {
                ForEach(ButtonTrigger.allCases) { trigger in
                    let source = actionSource?(button, trigger)
                    let isConfigured = actionConfigured?(button, trigger) == true
                    Button {
                        selectedButton = button
                        onEdit(button, trigger)
                    } label: {
                        VStack(spacing: 1) {
                            Text(trigger.displayName(using: localization))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.textMuted)
                            HStack(spacing: 2) {
                                if source == .inherited {
                                    Image(systemName: "link")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(palette.textSecondary)
                                        .accessibilityLabel(
                                            Text(localization.text("button_mapping.binding.inherited"))
                                        )
                                } else if source == .unavailable {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(palette.statusAmber)
                                        .accessibilityLabel(
                                            Text(localization.text("button_mapping.binding.unavailable_short"))
                                        )
                                }
                                Text(actionSummary(button, trigger))
                                    .font(.system(
                                        size: 12,
                                        weight: trigger == .singleClick ? .semibold : .regular
                                    ))
                                    .foregroundStyle(
                                        isConfigured
                                            ? palette.pillActiveText
                                            : palette.textSecondary
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            slotShape.fill(
                                selected
                                    ? palette.cardBackground.opacity(colorScheme == .dark ? 0.72 : 0.88)
                                    : palette.pillBackground
                            )
                        )
                        .overlay(
                            slotShape.strokeBorder(palette.pillBorder.opacity(0.7), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(actionHelp(button: button, trigger: trigger))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .contentShape(cardShape)
        .onTapGesture { selectedButton = button }
        .background(
            cardShape
                .fill(cardFill)
                .shadow(color: palette.cardShadow, radius: 1.5, x: 0, y: 1)
        )
        .overlay {
            cardShape
                .strokeBorder(cardBorder, lineWidth: (selected || active) ? 1.25 : 1)
        }
        .opacity(reserved ? 0.5 : 1)
        .allowsHitTesting(!reserved)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(button.displayName(using: localization)))
    }

    private var voiceCard: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let cardShape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button(action: onVoiceSettings) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                        .foregroundStyle(voiceActive ? palette.statusAmber : palette.statusRed)
                        .frame(width: 14)
                    Text("button_mapping.voice_button.title")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Spacer(minLength: 0)
                    Text("button_mapping.voice_button.fixed")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(voiceActive ? palette.statusAmber : palette.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    voiceActive
                                        ? palette.statusAmber.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                        : palette.pillBackground
                                )
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    voiceActive ? palette.statusAmber.opacity(0.45) : palette.pillBorder,
                                    lineWidth: 0.75
                                )
                        )
                }
                Text("button_mapping.voice_button.detail")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                cardShape
                    .fill(
                        voiceActive
                            ? palette.statusAmber.opacity(colorScheme == .dark ? 0.18 : 0.14)
                            : palette.cardBackground
                    )
                    .shadow(color: palette.cardShadow, radius: 1.5, x: 0, y: 1)
            )
            .overlay {
                cardShape
                    .strokeBorder(
                        voiceActive ? palette.statusAmber.opacity(0.68) : palette.cardBorder,
                        lineWidth: voiceActive ? 1.25 : 1
                    )
            }
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }

    private struct Metrics {
        let width: CGFloat
        let cardWidth: CGFloat
        let cardHeight: CGFloat = 72

        init(width: CGFloat) {
            self.width = width
            cardWidth = RemoteMappingLayout.cardWidth(for: width)
        }

        var remoteCenterX: CGFloat { width / 2 }

        func cardCenterX(for side: RemoteMappingSide) -> CGFloat {
            side == .left ? cardWidth / 2 : width - cardWidth / 2
        }

        func cardEdgePoint(side: RemoteMappingSide, targetY: CGFloat) -> CGPoint {
            RemoteMappingLayout.cardEdgePoint(
                side: side,
                targetY: targetY,
                canvasWidth: width,
                cardWidth: cardWidth
            )
        }

        func remotePoint(for anchor: UnitPoint) -> CGPoint {
            RemoteMappingLayout.remotePoint(
                for: anchor,
                canvasWidth: width
            )
        }
    }
}

private enum MappingRemoteImageResource {
    static func image(for model: XiaomiRemoteModel?) -> NSImage? {
        let resourceName = VoiceRemoteCatalog.photoResource(for: model ?? .rc003)
            ?? "RC003-remote-photo"
        guard let url = RemoteMicResourceBundle.mainOrDevelopment.url(
            forResource: resourceName,
            withExtension: "png"
        ) else { return nil }
        return ImageResourceCache.image(at: url)
    }
}

private struct MappingRemotePhoto: View {
    let model: XiaomiRemoteModel?

    var body: some View {
        Group {
            if let photo = MappingRemoteImageResource.image(for: model) {
                Image(nsImage: photo)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Text("remote.photo.missing")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
            }
        }
    }
}
