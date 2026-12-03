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
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    let title: Text
    let systemImage: String
    let isSelected: Bool
    let showsUpdateBadge: Bool
    let action: () -> Void

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.pillCornerRadius,
            style: .continuous
        )
        let backgroundColor: Color = {
            if isSelected {
                return palette.pillActiveBackground
            }
            if isHovering {
                return palette.pillHoverBackground
            }
            return Color.clear
        }()
        let borderColor: Color = isSelected ? palette.pillActiveBorder : Color.clear
        let foregroundColor: Color = {
            if isSelected {
                return palette.pillActiveText
            }
            if isHovering {
                return palette.textPrimary
            }
            return palette.textSecondary
        }()

        Button(action: action) {
            SettingsSidebarRow(
                title: title,
                systemImage: systemImage,
                showsUpdateBadge: showsUpdateBadge
            )
            .background(shape.fill(backgroundColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(foregroundColor)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
