import SwiftUI

enum PopoverMetrics {
    static let width: CGFloat = 364
    static let outerCornerRadius: CGFloat = 16
    static let cardCornerRadius: CGFloat = 12
    static let pillCornerRadius: CGFloat = 7
    static let pinstripePitch: CGFloat = 4
    static let pinstripeWidth: CGFloat = 1
    static let micBadgeSize: CGFloat = 44
    static let micBadgeStatusDotSize: CGFloat = 10
    static let toggleWidth: CGFloat = 42
    static let toggleHeight: CGFloat = 24
    static let toggleThumbSize: CGFloat = 18
    static let toggleDotSize: CGFloat = 5
    static let rowIconColumnWidth: CGFloat = 22
    static let pillMinHeight: CGFloat = 26
    static let overflowButtonWidth: CGFloat = 30
    static let overflowButtonHeight: CGFloat = 24
}

struct PopoverPalette {
    let colorScheme: ColorScheme

    let outerBorder: Color
    let headerBackground: Color
    let headerDivider: Color
    let bodyBase: Color
    let bodyStripe: Color

    let heroUpperBackground: Color
    let heroLowerBackground: Color
    let heroDivider: Color
    let heroBorder: Color
    let micBadgeBackground: Color
    let micBadgeActiveBackground: Color
    let micBadgeForeground: Color

    let cardBackground: Color
    let cardBorder: Color
    let cardShadow: Color
    let rowDivider: Color

    let pillBackground: Color
    let pillHoverBackground: Color
    let pillBorder: Color
    let pillActiveBackground: Color
    let pillActiveBorder: Color
    let pillActiveText: Color

    let footerBackground: Color
    let footerDivider: Color

    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let iconSecondary: Color

    let statusGreen: Color
    let statusAmber: Color
    let statusRed: Color
    let statusInactive: Color

    let toggleTrackOn: Color
    let toggleTrackOff: Color
    let toggleTrackBorder: Color
    let toggleAccentDot: Color
    let toggleThumbOn: Color
    let toggleThumbOff: Color
    let toggleThumbShadow: Color

    let remoteIconBody: Color
    let remoteIconCutout: Color

    init(colorScheme: ColorScheme) {
        self.colorScheme = colorScheme
        if colorScheme == .dark {
            outerBorder = Color(popoverHex: 0x2F3238)
            headerBackground = Color(popoverHex: 0x24262B)
            headerDivider = Color(popoverHex: 0x2F3238)
            bodyBase = Color(popoverHex: 0x161719)
            bodyStripe = Color(popoverHex: 0x1E2023)

            heroUpperBackground = Color(popoverHex: 0x202126)
            heroLowerBackground = Color(popoverHex: 0x1A1B1E)
            heroDivider = Color(popoverHex: 0x2A2C32)
            heroBorder = Color(popoverHex: 0x2C2E34)
            micBadgeBackground = Color(popoverHex: 0x2A2D32)
            micBadgeActiveBackground = Color(popoverHex: 0xE8554A)
            micBadgeForeground = Color(popoverHex: 0xF3F4F6)

            cardBackground = Color(popoverHex: 0x25282D)
            cardBorder = Color(popoverHex: 0x303339)
            cardShadow = Color.black.opacity(0.24)
            rowDivider = Color(popoverHex: 0x31343B)

            pillBackground = Color(popoverHex: 0x31343A)
            pillHoverBackground = Color(popoverHex: 0x3A3D45)
            pillBorder = Color(popoverHex: 0x3E4148)
            pillActiveBackground = Color(popoverHex: 0x6A96FF).opacity(0.20)
            pillActiveBorder = Color(popoverHex: 0x6A96FF).opacity(0.55)
            pillActiveText = Color(popoverHex: 0x8DB1FF)

            footerBackground = Color(popoverHex: 0x212227)
            footerDivider = Color(popoverHex: 0x2A2C31)

            textPrimary = Color(popoverHex: 0xF1F2F4)
            textSecondary = Color(popoverHex: 0x9296A2)
            textMuted = Color(popoverHex: 0x8D9096)
            iconSecondary = Color(popoverHex: 0x8E929B)

            statusGreen = Color(popoverHex: 0x3EBF74)
            statusAmber = Color(popoverHex: 0xF5A524)
            statusRed = Color(popoverHex: 0xE8554A)
            statusInactive = Color(popoverHex: 0x636770)

            toggleTrackOn = Color(popoverHex: 0x1A1B1E)
            toggleTrackOff = Color(popoverHex: 0x17181B)
            toggleTrackBorder = Color(popoverHex: 0x2E3036)
            toggleAccentDot = Color(popoverHex: 0x6A96FF)
            toggleThumbOn = Color(popoverHex: 0x484B51)
            toggleThumbOff = Color(popoverHex: 0x363940)
            toggleThumbShadow = Color.black.opacity(0.35)

            remoteIconBody = Color(popoverHex: 0xF1F1EF)
            remoteIconCutout = Color(popoverHex: 0x24262B)
        } else {
            outerBorder = Color(popoverHex: 0xE4E4E1)
            headerBackground = Color(popoverHex: 0xFFFFFF)
            headerDivider = Color(popoverHex: 0xE8E8E6)
            bodyBase = Color(popoverHex: 0xF4F3EF)
            bodyStripe = Color(popoverHex: 0xECEBE6)

            heroUpperBackground = Color(popoverHex: 0xF5F5F3)
            heroLowerBackground = Color(popoverHex: 0xECECEA)
            heroDivider = Color(popoverHex: 0xE4E4E1)
            heroBorder = Color(popoverHex: 0xE4E4E1)
            micBadgeBackground = Color(popoverHex: 0x292C31)
            micBadgeActiveBackground = Color(popoverHex: 0xE8554A)
            micBadgeForeground = Color(popoverHex: 0xFFFFFF)

            cardBackground = Color(popoverHex: 0xFFFFFF)
            cardBorder = Color(popoverHex: 0xE6E6E3)
            cardShadow = Color.black.opacity(0.045)
            rowDivider = Color(popoverHex: 0xEFEFED)

            pillBackground = Color(popoverHex: 0xF3F3F1)
            pillHoverBackground = Color(popoverHex: 0xEAEAE7)
            pillBorder = Color(popoverHex: 0xE3E4E1)
            pillActiveBackground = Color(popoverHex: 0x4C82FB).opacity(0.14)
            pillActiveBorder = Color(popoverHex: 0x4C82FB).opacity(0.45)
            pillActiveText = Color(popoverHex: 0x2F66E8)

            footerBackground = Color(popoverHex: 0xF9F9F8)
            footerDivider = Color(popoverHex: 0xEAEAE8)

            textPrimary = Color(popoverHex: 0x1F2227)
            textSecondary = Color(popoverHex: 0x6F7278)
            textMuted = Color(popoverHex: 0x86888C)
            iconSecondary = Color(popoverHex: 0x6F7278)

            statusGreen = Color(popoverHex: 0x3EBF74)
            statusAmber = Color(popoverHex: 0xD97706)
            statusRed = Color(popoverHex: 0xE8554A)
            statusInactive = Color(popoverHex: 0x9CA0A8)

            toggleTrackOn = Color(popoverHex: 0xF3F3F1)
            toggleTrackOff = Color(popoverHex: 0xE8E8E5)
            toggleTrackBorder = Color(popoverHex: 0xE3E3E0)
            toggleAccentDot = Color(popoverHex: 0x4C82FB)
            toggleThumbOn = Color(popoverHex: 0xFFFFFF)
            toggleThumbOff = Color(popoverHex: 0xFFFFFF)
            toggleThumbShadow = Color.black.opacity(0.15)

            remoteIconBody = Color(popoverHex: 0x292C31)
            remoteIconCutout = Color(popoverHex: 0xFFFFFF)
        }
    }
}

private extension Color {
    init(popoverHex hex: UInt32, opacity: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

struct PopoverPinstripeBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let fullRect = CGRect(origin: .zero, size: size)
            context.fill(Path(fullRect), with: .color(palette.bodyBase))

            let pitch = PopoverMetrics.pinstripePitch
            let stripeWidth = PopoverMetrics.pinstripeWidth
            var stripes = Path()
            var x: CGFloat = 0
            while x < size.width {
                stripes.addRect(CGRect(x: x, y: 0, width: stripeWidth, height: size.height))
                x += pitch
            }
            context.fill(stripes, with: .color(palette.bodyStripe))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct PopoverIndicatorToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        PopoverIndicatorToggleBody(configuration: configuration)
    }
}

private struct PopoverIndicatorToggleBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let configuration: ToggleStyleConfiguration

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let isOn = configuration.isOn
        let thumbOffset: CGFloat = isOn ? 9 : -9
        let transitionAnimation: Animation? = reduceMotion
            ? nil
            : .spring(response: 0.22, dampingFraction: 0.82)

        Button {
            if let transitionAnimation {
                withAnimation(transitionAnimation) {
                    configuration.isOn.toggle()
                }
            } else {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack {
                Capsule()
                    .fill(isOn ? palette.toggleTrackOn : palette.toggleTrackOff)
                Capsule()
                    .strokeBorder(palette.toggleTrackBorder, lineWidth: 1)

                Circle()
                    .fill(palette.toggleAccentDot)
                    .frame(
                        width: PopoverMetrics.toggleDotSize,
                        height: PopoverMetrics.toggleDotSize
                    )
                    .offset(x: -9)
                    .opacity(isOn ? 1.0 : 0.0)
                    .scaleEffect(isOn ? 1.0 : 0.35)

                Circle()
                    .fill(isOn ? palette.toggleThumbOn : palette.toggleThumbOff)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.6),
                                lineWidth: 0.5
                            )
                    )
                    .frame(
                        width: PopoverMetrics.toggleThumbSize,
                        height: PopoverMetrics.toggleThumbSize
                    )
                    .shadow(color: palette.toggleThumbShadow, radius: 1.5, x: 0, y: 1)
                    .offset(x: thumbOffset)
            }
            .frame(width: PopoverMetrics.toggleWidth, height: PopoverMetrics.toggleHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1.0 : 0.45)
        .animation(transitionAnimation, value: isOn)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
            .toggleStyle(.switch)
        }
    }
}

struct RemoteSilhouetteIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        Canvas { context, size in
            let bodyRect = CGRect(origin: .zero, size: size)
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: 4)
            context.fill(bodyPath, with: .color(palette.remoteIconBody))

            let centerX = size.width / 2
            let dpadDiameter: CGFloat = 7.4
            let dpadRect = CGRect(
                x: centerX - dpadDiameter / 2,
                y: 4.0,
                width: dpadDiameter,
                height: dpadDiameter
            )
            context.stroke(
                Path(ellipseIn: dpadRect),
                with: .color(palette.remoteIconCutout),
                lineWidth: 1.2
            )

            let centerDotSize: CGFloat = 2.1
            let centerDotRect = CGRect(
                x: centerX - centerDotSize / 2,
                y: dpadRect.midY - centerDotSize / 2,
                width: centerDotSize,
                height: centerDotSize
            )
            context.fill(
                Path(ellipseIn: centerDotRect),
                with: .color(palette.remoteIconCutout)
            )

            let dotSize: CGFloat = 2.0
            let leftDotX = centerX - 2.3 - dotSize / 2
            let rightDotX = centerX + 2.3 - dotSize / 2

            for rowY in [CGFloat(14.5), CGFloat(18.6)] {
                context.fill(
                    Path(ellipseIn: CGRect(x: leftDotX, y: rowY, width: dotSize, height: dotSize)),
                    with: .color(palette.remoteIconCutout)
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: rightDotX, y: rowY, width: dotSize, height: dotSize)),
                    with: .color(palette.remoteIconCutout)
                )
            }

            let pillRect = CGRect(x: centerX - 2.4, y: 22.8, width: 4.8, height: 1.7)
            context.fill(
                Path(roundedRect: pillRect, cornerRadius: 0.85),
                with: .color(palette.remoteIconCutout)
            )
        }
        .frame(width: 14, height: 28)
        .accessibilityHidden(true)
    }
}

struct MIsayBrandMark: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let tileGradient = Gradient(
            colors: isDark
                ? [Color(red: 0.19, green: 0.22, blue: 0.28), Color(red: 0.10, green: 0.12, blue: 0.16)]
                : [Color(red: 0.16, green: 0.19, blue: 0.25), Color(red: 0.08, green: 0.10, blue: 0.14)]
        )
        let borderColor = isDark
            ? Color.white.opacity(0.18)
            : Color.black.opacity(0.16)
        let archColor = Color.white.opacity(0.95)
        let accentBlue = Color(red: 0.23, green: 0.51, blue: 0.96)
        let accentSky = Color(red: 0.49, green: 0.83, blue: 0.99)

        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let tilePath = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6.5)
            context.fill(tilePath, with: .linearGradient(tileGradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(tilePath, with: .color(borderColor), lineWidth: 0.8)

            let scale = size.width / 36.0
            var mPath = Path()
            mPath.move(to: CGPoint(x: 8.6 * scale, y: 26.2 * scale))
            mPath.addLine(to: CGPoint(x: 8.6 * scale, y: 14.2 * scale))
            mPath.addCurve(
                to: CGPoint(x: 12.1 * scale, y: 12.8 * scale),
                control1: CGPoint(x: 8.6 * scale, y: 12.2 * scale),
                control2: CGPoint(x: 10.8 * scale, y: 11.4 * scale)
            )
            mPath.addLine(to: CGPoint(x: 18.0 * scale, y: 18.9 * scale))
            mPath.addLine(to: CGPoint(x: 23.9 * scale, y: 12.8 * scale))
            mPath.addCurve(
                to: CGPoint(x: 27.4 * scale, y: 14.2 * scale),
                control1: CGPoint(x: 25.2 * scale, y: 11.4 * scale),
                control2: CGPoint(x: 27.4 * scale, y: 12.2 * scale)
            )
            mPath.addLine(to: CGPoint(x: 27.4 * scale, y: 26.2 * scale))

            context.stroke(
                mPath,
                with: .color(archColor),
                style: StrokeStyle(lineWidth: 3.2 * scale, lineCap: .round, lineJoin: .round)
            )

            let pillRect = CGRect(
                x: 16.35 * scale,
                y: 21.8 * scale,
                width: 3.3 * scale,
                height: 6.0 * scale
            )
            context.fill(
                Path(roundedRect: pillRect, cornerRadius: 1.65 * scale),
                with: .linearGradient(
                    Gradient(colors: [accentSky, accentBlue]),
                    startPoint: CGPoint(x: pillRect.midX, y: pillRect.minY),
                    endPoint: CGPoint(x: pillRect.midX, y: pillRect.maxY)
                )
            )

            let dotRect = CGRect(
                x: 15.8 * scale,
                y: 7.4 * scale,
                width: 4.4 * scale,
                height: 4.4 * scale
            )
            context.fill(
                Path(ellipseIn: dotRect),
                with: .radialGradient(
                    Gradient(colors: [accentSky, accentBlue]),
                    center: CGPoint(x: dotRect.midX - 0.4 * scale, y: dotRect.midY - 0.4 * scale),
                    startRadius: 0,
                    endRadius: 2.6 * scale
                )
            )
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

struct PopoverGroupedCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.cardCornerRadius,
            style: .continuous
        )
        VStack(spacing: 0) {
            content
        }
        .background(shape.fill(palette.cardBackground))
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.cardBorder, lineWidth: 1))
        .shadow(
            color: palette.cardShadow,
            radius: colorScheme == .dark ? 4 : 3,
            x: 0,
            y: 1
        )
    }
}

struct PopoverRowDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        palette.rowDivider
            .frame(height: 1)
            .padding(.horizontal, 12)
    }
}

struct PopoverPillButtonStyle: ButtonStyle {
    let isHighlighted: Bool
    let horizontalPadding: CGFloat
    let minHeight: CGFloat

    init(
        isHighlighted: Bool = false,
        horizontalPadding: CGFloat = 9,
        minHeight: CGFloat = PopoverMetrics.pillMinHeight
    ) {
        self.isHighlighted = isHighlighted
        self.horizontalPadding = horizontalPadding
        self.minHeight = minHeight
    }

    func makeBody(configuration: Configuration) -> some View {
        PopoverPillButtonBody(
            configuration: configuration,
            isHighlighted: isHighlighted,
            horizontalPadding: horizontalPadding,
            minHeight: minHeight
        )
    }
}

private struct PopoverPillButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let configuration: ButtonStyleConfiguration
    let isHighlighted: Bool
    let horizontalPadding: CGFloat
    let minHeight: CGFloat

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let backgroundColor: Color = {
            if isHighlighted {
                return palette.pillActiveBackground
            }
            if configuration.isPressed || isHovering {
                return palette.pillHoverBackground
            }
            return palette.pillBackground
        }()
        let borderColor = isHighlighted ? palette.pillActiveBorder : palette.pillBorder
        let foregroundColor = isHighlighted ? palette.pillActiveText : palette.textPrimary

        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: minHeight)
            .background(shape.fill(backgroundColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? 1.0 : 0.45)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

struct PopoverPillMenuLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let symbolName: String?
    let title: String

    init(symbolName: String? = nil, title: String) {
        self.symbolName = symbolName
        self.title = title
    }

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )

        HStack(spacing: 5) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.textSecondary)
            }
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(palette.textMuted)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: PopoverMetrics.pillMinHeight)
        .background(shape.fill(isHovering ? palette.pillHoverBackground : palette.pillBackground))
        .overlay(shape.strokeBorder(palette.pillBorder, lineWidth: 1))
        .contentShape(shape)
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

struct PopoverIconButtonStyle: ButtonStyle {
    let isActive: Bool

    init(isActive: Bool = false) {
        self.isActive = isActive
    }

    func makeBody(configuration: Configuration) -> some View {
        PopoverIconButtonBody(configuration: configuration, isActive: isActive)
    }
}

private struct PopoverIconButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let configuration: ButtonStyleConfiguration
    let isActive: Bool

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let backgroundColor: Color = {
            if isActive {
                return palette.pillActiveBackground
            }
            if configuration.isPressed || isHovering {
                return palette.pillHoverBackground
            }
            return Color.clear
        }()
        let borderColor = isActive ? palette.pillActiveBorder : Color.clear

        configuration.label
            .foregroundColor(isActive ? palette.pillActiveText : palette.iconSecondary)
            .frame(width: 28, height: 26)
            .background(shape.fill(backgroundColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? 1.0 : 0.45)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

struct PopoverOverflowPillLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(palette.textPrimary)
            .frame(
                width: PopoverMetrics.overflowButtonWidth,
                height: PopoverMetrics.overflowButtonHeight
            )
            .background(shape.fill(isHovering ? palette.pillHoverBackground : palette.pillBackground))
            .overlay(shape.strokeBorder(palette.pillBorder, lineWidth: 1))
            .contentShape(shape)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}
