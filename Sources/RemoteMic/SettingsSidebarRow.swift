import SwiftUI

/// Shared by navigation and the account entry so multi-line labels keep the same alignment.
struct SettingsSidebarRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: Text
    let systemImage: String
    var showsUpdateBadge = false

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            title
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsUpdateBadge {
                Circle()
                    .fill(palette.statusRed)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, showsUpdateBadge ? 7 : 9)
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
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let backgroundColor: Color = {
            if isSelected {
                return configuration.isPressed
                    ? palette.pillActiveBorder.opacity(colorScheme == .dark ? 0.34 : 0.24)
                    : palette.pillActiveBackground
            }
            if configuration.isPressed || isHovering {
                return palette.pillHoverBackground
            }
            return Color.clear
        }()
        let borderColor: Color = {
            if isSelected {
                return palette.pillActiveBorder
            }
            if configuration.isPressed || isHovering {
                return palette.pillBorder.opacity(0.75)
            }
            return Color.clear
        }()
        let foregroundColor: Color = {
            if isSelected {
                return palette.pillActiveText
            }
            if configuration.isPressed || isHovering {
                return palette.textPrimary
            }
            return palette.textSecondary
        }()

        configuration.label
            .foregroundStyle(foregroundColor)
            .background(shape.fill(backgroundColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .padding(.vertical, 2)
            .contentShape(shape)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}
