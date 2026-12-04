import AppKit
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
            pillActiveText = Color(popoverHex: 0x2457D6)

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

private enum PopoverPinstripeTileCache {
    static let lightTile: NSImage = makeTile(
        baseRGB: (0xF4, 0xF3, 0xEF),
        stripeRGB: (0xEC, 0xEB, 0xE6)
    )
    static let darkTile: NSImage = makeTile(
        baseRGB: (0x16, 0x17, 0x19),
        stripeRGB: (0x1E, 0x20, 0x23)
    )

    private static func makeTile(
        baseRGB: (UInt8, UInt8, UInt8),
        stripeRGB: (UInt8, UInt8, UInt8)
    ) -> NSImage {
        let width = Int(PopoverMetrics.pinstripePitch)
        let stripeWidth = Int(PopoverMetrics.pinstripeWidth)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: width * 4,
            bitsPerPixel: 32
        )!
        if let ptr = rep.bitmapData {
            for x in 0..<width {
                let rgb = x < stripeWidth ? stripeRGB : baseRGB
                let offset = x * 4
                ptr[offset] = rgb.0
                ptr[offset + 1] = rgb.1
                ptr[offset + 2] = rgb.2
                ptr[offset + 3] = 255
            }
        }
        let image = NSImage(size: NSSize(width: width, height: 1))
        image.addRepresentation(rep)
        return image
    }
}

struct PopoverPinstripeBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tile = colorScheme == .dark
            ? PopoverPinstripeTileCache.darkTile
            : PopoverPinstripeTileCache.lightTile
        Image(nsImage: tile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PopoverIndicatorToggleStyle: ToggleStyle {
    let showsLabel: Bool

    init(showsLabel: Bool = false) {
        self.showsLabel = showsLabel
    }

    func makeBody(configuration: Configuration) -> some View {
        PopoverIndicatorToggleBody(configuration: configuration, showsLabel: showsLabel)
    }
}

private struct PopoverIndicatorToggleBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let configuration: ToggleStyleConfiguration
    let showsLabel: Bool

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let isOn = configuration.isOn
        let thumbOffset: CGFloat = isOn ? 9 : -9
        let transitionAnimation: Animation? = reduceMotion
            ? nil
            : .spring(response: 0.22, dampingFraction: 0.82)

        let toggleControl = Button {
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

        if showsLabel {
            HStack(spacing: 8) {
                configuration.label
                toggleControl
            }
        } else {
            toggleControl
        }
    }
}

struct SettingsRowIconBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(cornerRadius: PopoverMetrics.pillCornerRadius, style: .continuous)
        Image(systemName: systemImage)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundColor(palette.iconSecondary)
            .frame(width: 28, height: 28)
            .background(shape.fill(palette.pillBackground))
            .overlay(shape.strokeBorder(palette.pillBorder, lineWidth: 0.75))
            .accessibilityHidden(true)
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
    var size: CGFloat = 26

    var body: some View {
        let isDark = colorScheme == .dark
        let tileGradient = Gradient(
            colors: [
                Color(popoverHex: 0xF7F6F1),
                Color(popoverHex: 0xEFECE4),
                Color(popoverHex: 0xE7E4DA)
            ]
        )
        let borderColor = isDark
            ? Color.white.opacity(0.24)
            : Color.black.opacity(0.14)
        let topRimHighlight = Color.white.opacity(0.75)
        let stripeColor = Color.black.opacity(0.035)
        let ringColor = Color.black.opacity(0.09)
        let archGradient = Gradient(colors: [
            Color(popoverHex: 0x2B2F37),
            Color(popoverHex: 0x15171C)
        ])
        let accentGlow = Color(red: 0.20, green: 0.58, blue: 1.0)
        let accentBlue = Color(red: 0.16, green: 0.45, blue: 0.98)
        let accentCyan = Color(red: 0.36, green: 0.84, blue: 1.0)
        let accentSpec = Color(red: 0.85, green: 0.97, blue: 1.0)

        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let cornerRadius = canvasSize.width * (7.0 / 26.0)
            let tilePath = Path(roundedRect: insetRect, cornerRadius: cornerRadius)

            context.fill(
                tilePath,
                with: .linearGradient(
                    tileGradient,
                    startPoint: CGPoint(x: canvasSize.width * 0.5, y: 0),
                    endPoint: CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height)
                )
            )

            // Subtle warm vertical pinstripes matching the MIsay AppIcon surface.
            context.drawLayer { layer in
                layer.clip(to: tilePath)
                let pitch = max(2.2, canvasSize.width / 10.5)
                var stripes = Path()
                var x = pitch * 0.5
                while x < canvasSize.width {
                    stripes.addRect(CGRect(x: x, y: 0, width: 0.6, height: canvasSize.height))
                    x += pitch
                }
                layer.fill(stripes, with: .color(stripeColor))

                let rimRect = CGRect(x: 1, y: 0.6, width: canvasSize.width - 2, height: canvasSize.height * 0.16)
                layer.fill(
                    Path(rimRect),
                    with: .linearGradient(
                        Gradient(colors: [topRimHighlight, Color.clear]),
                        startPoint: CGPoint(x: canvasSize.width * 0.5, y: 0.6),
                        endPoint: CGPoint(x: canvasSize.width * 0.5, y: rimRect.maxY)
                    )
                )
            }

            context.stroke(tilePath, with: .color(borderColor), lineWidth: 0.8)

            let scale = canvasSize.width / 36.0

            // Delicate debossed concentric acoustic ring.
            let ringInset = 4.6 * scale
            let ringRect = CGRect(
                x: ringInset,
                y: ringInset,
                width: canvasSize.width - ringInset * 2,
                height: canvasSize.height - ringInset * 2
            )
            context.stroke(Path(ellipseIn: ringRect), with: .color(ringColor), lineWidth: 0.7 * scale)

            // Ambient cyan-cobalt glow behind the top orb.
            let topGlowRect = CGRect(x: 12.4 * scale, y: 4.1 * scale, width: 11.2 * scale, height: 11.2 * scale)
            context.fill(
                Path(ellipseIn: topGlowRect),
                with: .radialGradient(
                    Gradient(colors: [accentGlow.opacity(0.42), accentGlow.opacity(0.0)]),
                    center: CGPoint(x: topGlowRect.midX, y: topGlowRect.midY),
                    startRadius: 0,
                    endRadius: 5.6 * scale
                )
            )

            // Larger sculpted matte-obsidian `M`.
            var mPath = Path()
            mPath.move(to: CGPoint(x: 7.4 * scale, y: 27.6 * scale))
            mPath.addLine(to: CGPoint(x: 7.4 * scale, y: 14.3 * scale))
            mPath.addCurve(
                to: CGPoint(x: 11.5 * scale, y: 12.6 * scale),
                control1: CGPoint(x: 7.4 * scale, y: 11.9 * scale),
                control2: CGPoint(x: 9.9 * scale, y: 11.0 * scale)
            )
            mPath.addLine(to: CGPoint(x: 18.0 * scale, y: 19.6 * scale))
            mPath.addLine(to: CGPoint(x: 24.5 * scale, y: 12.6 * scale))
            mPath.addCurve(
                to: CGPoint(x: 28.6 * scale, y: 14.3 * scale),
                control1: CGPoint(x: 26.1 * scale, y: 11.0 * scale),
                control2: CGPoint(x: 28.6 * scale, y: 11.9 * scale)
            )
            mPath.addLine(to: CGPoint(x: 28.6 * scale, y: 27.6 * scale))

            context.stroke(
                mPath,
                with: .linearGradient(
                    archGradient,
                    startPoint: CGPoint(x: canvasSize.width * 0.5, y: 11.0 * scale),
                    endPoint: CGPoint(x: canvasSize.width * 0.5, y: 29.0 * scale)
                ),
                style: StrokeStyle(lineWidth: 3.7 * scale, lineCap: .round, lineJoin: .round)
            )

            // Luminous upper blue orb cleanly centered above the M V-notch.
            let dotRect = CGRect(
                x: 15.65 * scale,
                y: 7.25 * scale,
                width: 4.7 * scale,
                height: 4.7 * scale
            )
            context.fill(
                Path(ellipseIn: dotRect),
                with: .radialGradient(
                    Gradient(colors: [accentSpec, accentCyan, accentBlue]),
                    center: CGPoint(x: dotRect.midX, y: dotRect.midY - 0.55 * scale),
                    startRadius: 0,
                    endRadius: 2.65 * scale
                )
            )
        }
        .frame(width: size, height: size)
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
        .background(shape.fill((isEnabled && isHovering) ? palette.pillHoverBackground : palette.pillBackground))
        .overlay(shape.strokeBorder(palette.pillBorder, lineWidth: 1))
        .contentShape(shape)
        .opacity(isEnabled ? 1.0 : 0.45)
        .onHover { hovering in
            isHovering = isEnabled && hovering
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
            if isEnabled && (configuration.isPressed || isHovering) {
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
                isHovering = isEnabled && hovering
            }
    }
}

struct PopoverFooterActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PopoverFooterActionButtonBody(configuration: configuration)
    }
}

private struct PopoverFooterActionButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let configuration: ButtonStyleConfiguration

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let isHighlighted = isEnabled && (configuration.isPressed || isHovering)

        configuration.label
            .foregroundColor(isHighlighted ? palette.textPrimary : palette.textSecondary)
            .padding(.vertical, 4)
            .padding(.horizontal, 7)
            .background(shape.fill(isHighlighted ? palette.pillHoverBackground : Color.clear))
            .overlay(
                shape.strokeBorder(
                    isHighlighted ? palette.pillBorder.opacity(0.85) : Color.clear,
                    lineWidth: 1
                )
            )
            .contentShape(shape)
            .opacity(isEnabled ? 1.0 : 0.45)
            .onHover { hovering in
                isHovering = isEnabled && hovering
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

struct PopoverSettingsButtonStyle: ButtonStyle {
    let isProminent: Bool

    init(isProminent: Bool = false) {
        self.isProminent = isProminent
    }

    func makeBody(configuration: Configuration) -> some View {
        PopoverSettingsButtonBody(configuration: configuration, isProminent: isProminent)
    }
}

private struct PopoverSettingsButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let configuration: ButtonStyleConfiguration
    let isProminent: Bool

    private var horizontalPadding: CGFloat {
        switch controlSize {
        case .mini: return 7
        case .small: return 9
        case .large: return 14
        default: return 11
        }
    }

    private var minHeight: CGFloat {
        switch controlSize {
        case .mini: return 20
        case .small: return 24
        case .large: return 32
        default: return 27
        }
    }

    private var fontSize: CGFloat {
        switch controlSize {
        case .mini: return 11
        case .small: return 12
        case .large: return 14
        default: return 12.5
        }
    }

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let isActiveHover = isEnabled && isHovering
        let isActivePress = isEnabled && configuration.isPressed
        let backgroundColor: Color = {
            if isProminent {
                if colorScheme == .dark {
                    if isActivePress { return Color(popoverHex: 0x2351BE) }
                    if isActiveHover { return Color(popoverHex: 0x2B5FD6) }
                    return Color(popoverHex: 0x336BE6)
                } else {
                    if isActivePress { return Color(popoverHex: 0x1C48B0) }
                    if isActiveHover { return Color(popoverHex: 0x2355C8) }
                    return Color(popoverHex: 0x2B62DE)
                }
            }
            if isActivePress || isActiveHover {
                return palette.pillHoverBackground
            }
            return palette.pillBackground
        }()
        let borderColor: Color = isProminent
            ? Color.white.opacity(colorScheme == .dark ? 0.16 : 0.22)
            : palette.pillBorder
        let foregroundColor: Color = isProminent ? Color.white : palette.textPrimary

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundColor(foregroundColor)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: minHeight)
            .background(shape.fill(backgroundColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .contentShape(shape)
            .opacity(isEnabled ? 1.0 : 0.45)
            .onHover { hovering in
                isHovering = isEnabled && hovering
            }
    }
}
