import SwiftUI

/// Shared by navigation and the account entry so multi-line labels keep the same alignment.
struct SettingsSidebarRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: Text
    let systemImage: String
    var isSelected = false
    var showsUpdateBadge = false

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            title
                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsUpdateBadge && !isSelected {
                Circle()
                    .fill(palette.statusRed)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            } else if isSelected {
                Circle()
                    .fill(palette.toggleAccentDot)
                    .frame(width: PopoverMetrics.toggleDotSize, height: PopoverMetrics.toggleDotSize)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, (showsUpdateBadge || isSelected) ? 8 : 9)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct SettingsSidebarButton: View {
    let title: Text
    let systemImage: String
    let isSelected: Bool
    let showsUpdateBadge: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsSidebarRow(
                title: title,
                systemImage: systemImage,
                isSelected: isSelected,
                showsUpdateBadge: showsUpdateBadge
            )
        }
        .buttonStyle(SettingsSidebarRowButtonStyle(isSelected: isSelected))
    }
}

private struct SettingsSidebarRowButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SettingsSidebarRowButtonBody(
            configuration: configuration,
            isSelected: isSelected
        )
    }
}

private struct SettingsSidebarRowButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    let configuration: ButtonStyleConfiguration
    let isSelected: Bool

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius + 1,
            style: .continuous
        )
        let backgroundColor: Color = {
            if isSelected {
                return configuration.isPressed
                    ? palette.pillHoverBackground
                    : palette.pillBackground
            }
            if configuration.isPressed || isHovering {
                return palette.pillHoverBackground.opacity(0.65)
            }
            return Color.clear
        }()
        let borderColor: Color = {
            if isSelected {
                return palette.pillBorder
            }
            if configuration.isPressed || isHovering {
                return palette.pillBorder.opacity(0.65)
            }
            return Color.clear
        }()
        let foregroundColor: Color = {
            if isSelected || configuration.isPressed || isHovering {
                return palette.textPrimary
            }
            return palette.textSecondary
        }()

        configuration.label
            .foregroundStyle(foregroundColor)
            .background(
                shape
                    .fill(backgroundColor)
                    .shadow(
                        color: isSelected ? palette.cardShadow : Color.clear,
                        radius: 1.5,
                        x: 0,
                        y: 1
                    )
            )
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .padding(.vertical, 2)
            .contentShape(shape)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}
