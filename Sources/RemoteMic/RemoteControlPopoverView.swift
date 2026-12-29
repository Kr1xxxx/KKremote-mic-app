import SwiftUI

private struct PopoverMeasuredHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

struct RemoteControlPopoverView: View {
    @ObservedObject var viewModel: RemoteControlPopoverViewModel
    @EnvironmentObject private var localization: LocalizationStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let actions: RemoteControlPopoverActions
    let onToggleDetach: () -> Void
    let onPreferredHeightDidChange: (CGFloat) -> Void

    @State private var isEditingDPad = false

    init(
        viewModel: RemoteControlPopoverViewModel,
        actions: RemoteControlPopoverActions,
        onToggleDetach: @escaping () -> Void,
        onPreferredHeightDidChange: @escaping (CGFloat) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.actions = actions
        self.onToggleDetach = onToggleDetach
        self.onPreferredHeightDidChange = onPreferredHeightDidChange
    }

    var body: some View {
        let palette = PopoverPalette(colorScheme: colorScheme)
        let outerShape = RoundedRectangle(
            cornerRadius: viewModel.isDetached ? PopoverMetrics.outerCornerRadius : 0,
            style: .continuous
        )

        VStack(spacing: 0) {
            headerBar(palette: palette)

            palette.headerDivider
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 0) {
                heroCard(palette: palette)

                voiceSectionHeader(palette: palette)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .padding(.horizontal, 4)

                voiceSectionCard(palette: palette)

                buttonsSectionHeader(palette: palette)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .padding(.horizontal, 4)

                buttonsSectionCard(palette: palette)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(PopoverPinstripeBackground())

            palette.footerDivider
                .frame(height: 1)

            footerBar(palette: palette)
        }
        .frame(width: PopoverMetrics.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.bodyBase)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: PopoverMeasuredHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .clipShape(outerShape)
        .overlay(
            Group {
                if viewModel.isDetached {
                    outerShape.strokeBorder(palette.outerBorder, lineWidth: 1)
                }
            }
        )
        .onPreferenceChange(PopoverMeasuredHeightPreferenceKey.self) { height in
            guard height > 100, height.isFinite else { return }
            onPreferredHeightDidChange(ceil(height))
        }
    }

    // MARK: - Header Bar

    private func headerBar(palette: PopoverPalette) -> some View {
        let brand = AppBrandIdentity.current
        return HStack(alignment: .center, spacing: 10) {
            if brand.isMIsay {
                MIsayBrandMark(size: 28)
            } else {
                RemoteSilhouetteIcon()
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Text(brand.isMIsay ? brand.displayName : localization.text("app.name"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: 4)

                    AppResourceUsageBadge(style: .popoverHeader)

                    Button(action: onToggleDetach) {
                        Image(systemName: viewModel.isDetached ? "pip.exit" : "pip.enter")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(PopoverIconButtonStyle(isActive: false))
                    .help(
                        localization.text(
                            viewModel.isDetached
                                ? "popover.header.dock.help"
                                : "popover.header.detach.help"
                        )
                    )
                    .accessibilityLabel(
                        localization.text(
                            viewModel.isDetached
                                ? "popover.header.dock.help"
                                : "popover.header.detach.help"
                        )
                    )

                    Toggle(
                        localization.text("popover.header.master_toggle.accessibility"),
                        isOn: masterControlBinding
                    )
                    .labelsHidden()
                    .toggleStyle(PopoverIndicatorToggleStyle())
                    .accessibilityLabel(localization.text("popover.header.master_toggle.accessibility"))
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(headerStatusDotColor(palette: palette))
                        .frame(width: 6, height: 6)

                    Text(headerStatusText)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if viewModel.showBatteryBadge {
                        HStack(spacing: 3) {
                            Image(systemName: batterySymbolName)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundColor(batteryTintColor(palette: palette))

                            if let batteryLevel = viewModel.batteryLevel {
                                Text("\(batteryLevel)%")
                                    .font(.system(size: 12, weight: .regular))
                                    .monospacedDigit()
                                    .foregroundColor(palette.textSecondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.leading, 4)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.headerBackground)
    }

    // MARK: - Hero Voice Status Card

    private func heroCard(palette: PopoverPalette) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: PopoverMetrics.cardCornerRadius,
            style: .continuous
        )

        let isMissingMic = viewModel.isMasterControlEnabled && viewModel.virtualMicBadgeState == .missing
        let showsMissingMicHeroGlyph = !viewModel.isStreaming && isMissingMic

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    if viewModel.isStreaming {
                        Circle()
                            .stroke(
                                palette.micBadgeActiveBackground.opacity(
                                    colorScheme == .dark ? 0.36 : 0.24
                                ),
                                lineWidth: 3
                            )
                            .frame(
                                width: PopoverMetrics.micBadgeSize + 4,
                                height: PopoverMetrics.micBadgeSize + 4
                            )
                    }

                    Circle()
                        .fill(
                            viewModel.isStreaming
                                ? palette.micBadgeActiveBackground
                                : (showsMissingMicHeroGlyph
                                    ? palette.micBadgeWarningBackground
                                    : palette.micBadgeBackground)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    viewModel.isStreaming
                                        ? Color.clear
                                        : (showsMissingMicHeroGlyph
                                            ? palette.micBadgeWarningBorder
                                            : palette.micBadgeBorder),
                                    lineWidth: 1
                                )
                        )
                        .frame(
                            width: PopoverMetrics.micBadgeSize,
                            height: PopoverMetrics.micBadgeSize
                        )
                        .shadow(
                            color: viewModel.isStreaming
                                ? palette.micBadgeActiveBackground.opacity(
                                    colorScheme == .dark ? 0.42 : 0.28
                                )
                                : Color.clear,
                            radius: 6,
                            x: 0,
                            y: 2
                        )

                    Image(systemName: showsMissingMicHeroGlyph ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(
                            showsMissingMicHeroGlyph ? palette.statusAmber : palette.micBadgeForeground
                        )
                }
                .frame(
                    width: PopoverMetrics.micBadgeSize,
                    height: PopoverMetrics.micBadgeSize
                )
                .animation(
                    reduceMotion ? nil : .easeOut(duration: 0.20),
                    value: viewModel.isStreaming
                )
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(heroBadgeDotColor(palette: palette))
                        .frame(
                            width: PopoverMetrics.micBadgeStatusDotSize,
                            height: PopoverMetrics.micBadgeStatusDotSize
                        )
                        .overlay(
                            Circle()
                                .stroke(palette.heroUpperBackground, lineWidth: 2.25)
                        )
                        .offset(x: 2, y: -2)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(heroTitleText)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(heroSubtitleText)
                        .font(.system(size: 12, weight: isMissingMic ? .medium : .regular))
                        .foregroundColor(isMissingMic ? palette.statusAmberText : palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(palette.heroUpperBackground)

            if isMissingMic {
                palette.heroDivider
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Circle()
                        .fill(palette.statusAmber)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text(localization.text("popover.hero.install_mic_banner"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.statusAmberText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    Button(action: actions.openDoubaoSetup) {
                        Text(localization.text("popover.hero.install_mic_action"))
                    }
                    .buttonStyle(PopoverHardwareActionPillStyle())
                    .fixedSize()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.warningBannerSurface)
            } else if viewModel.isSystemDefaultInputMismatched,
                      let currentInputName = viewModel.systemDefaultInputName {
                palette.heroDivider
                    .frame(height: 1)

                HStack(spacing: 8) {
                    Circle()
                        .fill(palette.statusAmber)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text(
                        LocalizedMessage(
                            "popover.hero.default_input_mismatch",
                            arguments: [currentInputName]
                        ).text(using: localization)
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.statusAmberText)
                    .lineLimit(1)
                    .truncationMode(.middle)

                    Spacer(minLength: 6)

                    Button(action: actions.switchDefaultInputToVirtualMic) {
                        Text(
                            LocalizedMessage(
                                "popover.hero.switch_to_virtual_mic",
                                arguments: [viewModel.virtualMicName]
                            ).text(using: localization)
                        )
                    }
                    .buttonStyle(PopoverHardwareActionPillStyle())
                    .fixedSize()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.warningBannerSurface)
            }

            palette.heroDivider
                .frame(height: 1)

            HStack(spacing: 6) {
                Circle()
                    .fill(liveEventDotColor(palette: palette))
                    .frame(width: 6, height: 6)

                Text(liveEventText)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Text(heroSampleRateTelemetryText)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(palette.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.heroLowerBackground)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.heroBorder, lineWidth: 1))
        .shadow(color: palette.cardShadow, radius: 2, x: 0, y: 1)
    }

    // MARK: - Section 1: Voice & Voice Key

    private func voiceSectionHeader(palette: PopoverPalette) -> some View {
        HStack(spacing: 8) {
            Text(localization.text("popover.section.voice"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.textMuted)

            Spacer(minLength: 8)

            switch viewModel.virtualMicBadgeState {
            case .ready:
                HStack(spacing: 5) {
                    Circle()
                        .fill(
                            viewModel.isSystemDefaultInputMismatched
                                ? palette.statusAmber
                                : palette.statusGreen
                        )
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(
                        localization.text(
                            viewModel.isSystemDefaultInputMismatched
                                ? "popover.badge.virtual_mic_mismatch"
                                : "popover.badge.virtual_mic_ready"
                        )
                    )
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(
                        viewModel.isSystemDefaultInputMismatched
                            ? palette.statusAmberText
                            : palette.textMuted
                    )
                }
            case .paused:
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.statusInactive)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(localization.text("popover.badge.virtual_mic_paused"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textMuted)
                }
            case .missing:
                HStack(spacing: 5) {
                    Circle()
                        .fill(palette.statusAmber)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(localization.text("popover.badge.virtual_mic_missing"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.statusAmberText)
                }
            }
        }
    }

    private func voiceSectionCard(palette: PopoverPalette) -> some View {
        PopoverGroupedCard {
            // Row 1: Hold voice button to stream audio
            HStack(spacing: 8) {
                Image(systemName: viewModel.virtualMicBadgeState == .missing && viewModel.isVoiceAudioRoutingEnabled ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(
                        viewModel.isStreaming
                            ? palette.statusRed
                            : (viewModel.isVoiceAudioRoutingEnabled && viewModel.virtualMicBadgeState == .missing
                                ? palette.statusAmber
                                : palette.iconSecondary)
                    )
                    .frame(width: PopoverMetrics.rowIconColumnWidth)

                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("popover.voice.audio_routing.title"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(audioRoutingSubtitleText)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle(
                    localization.text("popover.voice.audio_routing.title"),
                    isOn: voiceAudioRoutingBinding
                )
                .labelsHidden()
                .toggleStyle(PopoverIndicatorToggleStyle())
                .opacity(viewModel.virtualMicBadgeState == .missing ? 0.45 : 1.0)
                .accessibilityLabel(localization.text("popover.voice.audio_routing.title"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            PopoverRowDivider()

            // Row 2: Voice Key Mapping
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.iconSecondary)
                    .frame(width: PopoverMetrics.rowIconColumnWidth)

                Text(localization.text("popover.voice.key_mapping.title"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                Menu {
                    ForEach(VoiceKeyMode.allCases) { mode in
                        Button {
                            viewModel.setVoiceKeyMode(mode)
                        } label: {
                            if viewModel.voiceKeyMode == mode {
                                Label(
                                    localization.text(mode.localizationKey),
                                    systemImage: "checkmark"
                                )
                            } else {
                                Text(localization.text(mode.localizationKey))
                            }
                        }
                    }
                } label: {
                    PopoverPillMenuLabel(title: shortVoiceKeyLabel(for: viewModel.voiceKeyMode))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(viewModel.isStreaming)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            PopoverRowDivider()

            // Row 3: 60s Recording Limit Reminder
            HStack(spacing: 8) {
                Image(systemName: "timer")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.iconSecondary)
                    .frame(width: PopoverMetrics.rowIconColumnWidth)

                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.text("popover.voice.limit_reminder.title"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(localization.text("popover.voice.limit_reminder.subtitle"))
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    Button {
                        viewModel.toggleRecordingLimitHUDPosition()
                    } label: {
                        Text(
                            localization.text(
                                viewModel.isAdjustingRecordingLimitHUDPosition
                                    ? "popover.voice.limit_reminder.position_done"
                                    : "popover.voice.limit_reminder.position"
                            )
                        )
                    }
                    .buttonStyle(
                        PopoverPillButtonStyle(
                            isHighlighted: viewModel.isAdjustingRecordingLimitHUDPosition,
                            horizontalPadding: 7
                        )
                    )
                    .fixedSize()
                    .disabled(
                        !viewModel.isRecordingLimitReminderEnabled
                            && !viewModel.isAdjustingRecordingLimitHUDPosition
                    )
                    .help(localization.text("popover.voice.limit_reminder.position_help"))

                    Toggle(
                        localization.text("popover.voice.limit_reminder.title"),
                        isOn: recordingLimitReminderBinding
                    )
                    .labelsHidden()
                    .toggleStyle(PopoverIndicatorToggleStyle())
                    .accessibilityLabel(localization.text("popover.voice.limit_reminder.title"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Section 2: Remote Buttons

    private func buttonsSectionHeader(palette: PopoverPalette) -> some View {
        HStack(spacing: 6) {
            if isEditingDPad {
                Button {
                    toggleDPadEditor(false)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text(localization.text("popover.button.dpad.back"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(palette.textSecondary)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(palette.textMuted)

                Text(localization.text("popover.button.dpad"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.textMuted)

                Spacer(minLength: 8)

                Button {
                    viewModel.resetDPadToDefault()
                } label: {
                    Text(localization.text("popover.button.dpad.reset"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(
                            viewModel.isDPadDefault
                                ? palette.textMuted
                                : palette.pillActiveText
                        )
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isDPadDefault)
            } else {
                Text(localization.text("popover.section.buttons"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.textMuted)
                Spacer(minLength: 0)
            }
        }
    }

    private func buttonsSectionCard(palette: PopoverPalette) -> some View {
        PopoverGroupedCard {
            if isEditingDPad {
                dPadEditorContent(palette: palette)
            } else {
                // Row 1: Center Button
                HStack(spacing: 10) {
                    Image(systemName: "record.circle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.iconSecondary)
                        .frame(width: PopoverMetrics.rowIconColumnWidth)

                    Text(localization.text("popover.button.center"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    buttonActionMenu(
                        for: .ok,
                        current: viewModel.okButtonAction,
                        baseOptions: RemoteControlPopoverViewModel.centerQuickActions
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                PopoverRowDivider()

                // Row 2: Back Button
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.iconSecondary)
                        .frame(width: PopoverMetrics.rowIconColumnWidth)

                    Text(localization.text("popover.button.back"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    buttonActionMenu(
                        for: .back,
                        current: viewModel.backButtonAction,
                        baseOptions: RemoteControlPopoverViewModel.backQuickActions
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                PopoverRowDivider()

                // Row 3: Direction Pad Drilldown
                Button {
                    toggleDPadEditor(true)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "dpad")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(palette.iconSecondary)
                            .frame(width: PopoverMetrics.rowIconColumnWidth)

                        Text(localization.text("popover.button.dpad"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(palette.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        HStack(spacing: 5) {
                            Text(dPadSummaryText)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(palette.textPrimary)
                                .lineLimit(1)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(palette.textMuted)
                        }
                        .padding(.horizontal, 9)
                        .frame(minHeight: PopoverMetrics.pillMinHeight)
                        .background(
                            RoundedRectangle(
                                cornerRadius: PopoverMetrics.pillCornerRadius,
                                style: .continuous
                            ).fill(palette.pillBackground)
                        )
                        .overlay(
                            RoundedRectangle(
                                cornerRadius: PopoverMetrics.pillCornerRadius,
                                style: .continuous
                            ).strokeBorder(palette.pillBorder, lineWidth: 1)
                        )
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func dPadEditorContent(palette: PopoverPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(PopoverDPadPreset.allCases) { preset in
                    Button {
                        viewModel.applyDPadPreset(preset)
                    } label: {
                        Text(localization.text(preset.localizationKey))
                    }
                    .buttonStyle(
                        PopoverPillButtonStyle(
                            isHighlighted: viewModel.activeDPadPreset == preset,
                            horizontalPadding: 8,
                            minHeight: 24
                        )
                    )
                    .fixedSize()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }

        PopoverRowDivider()

        dPadDirectionRow(
            button: .up,
            symbolName: "arrow.up",
            titleKey: "remote.button.short.up",
            current: viewModel.dPadUpAction,
            baseOptions: RemoteControlPopoverViewModel.dPadVerticalQuickActions,
            palette: palette
        )

        PopoverRowDivider()

        dPadDirectionRow(
            button: .down,
            symbolName: "arrow.down",
            titleKey: "remote.button.short.down",
            current: viewModel.dPadDownAction,
            baseOptions: RemoteControlPopoverViewModel.dPadVerticalQuickActions,
            palette: palette
        )

        PopoverRowDivider()

        dPadDirectionRow(
            button: .left,
            symbolName: "arrow.left",
            titleKey: "remote.button.short.left",
            current: viewModel.dPadLeftAction,
            baseOptions: RemoteControlPopoverViewModel.dPadHorizontalQuickActions,
            palette: palette
        )

        PopoverRowDivider()

        dPadDirectionRow(
            button: .right,
            symbolName: "arrow.right",
            titleKey: "remote.button.short.right",
            current: viewModel.dPadRightAction,
            baseOptions: RemoteControlPopoverViewModel.dPadHorizontalQuickActions,
            palette: palette
        )
    }

    private func dPadDirectionRow(
        button: RemoteButton,
        symbolName: String,
        titleKey: String,
        current: ButtonAction,
        baseOptions: [ButtonAction],
        palette: PopoverPalette
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.iconSecondary)
                .frame(width: PopoverMetrics.rowIconColumnWidth)

            Text(localization.text(titleKey))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 8)

            buttonActionMenu(
                for: button,
                current: current,
                baseOptions: baseOptions
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func buttonActionMenu(
        for button: RemoteButton,
        current: ButtonAction,
        baseOptions: [ButtonAction]
    ) -> some View {
        let options = viewModel.quickOptions(base: baseOptions, current: current)
        return Menu {
            ForEach(options) { action in
                Button {
                    viewModel.updateButtonAction(action, for: button)
                } label: {
                    if current == action {
                        Label(shortActionLabel(for: action), systemImage: "checkmark")
                    } else {
                        Text(shortActionLabel(for: action))
                    }
                }
            }

            Divider()

            Button(localization.text("popover.button.action.more_custom")) {
                actions.openMappingSettings()
            }
        } label: {
            PopoverPillMenuLabel(
                symbolName: symbolName(for: current),
                title: shortActionLabel(for: current)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    // MARK: - Footer Bar

    private func footerBar(palette: PopoverPalette) -> some View {
        HStack(spacing: 8) {
            Button(action: actions.reconnect) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                    Text(
                        localization.text(
                            viewModel.headerConnectionState == .connecting
                                ? "popover.footer.reconnecting"
                                : "popover.footer.reconnect"
                        )
                    )
                    .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(
                PopoverFooterActionButtonStyle(
                    isEmphasized: viewModel.headerConnectionState == .disconnected
                )
            )

            Spacer(minLength: 8)

            Text(viewModel.appVersionLabel)
                .font(.system(size: 12, weight: .regular))
                .monospacedDigit()
                .foregroundColor(palette.textMuted)

            Menu {
                Group {
                    Button(localization.text("popover.menu.open_full_settings")) {
                        actions.openFullSettings()
                    }

                    Menu(localization.text("popover.menu.control_source")) {
                        if !viewModel.remoteProfiles.isEmpty {
                            ForEach(viewModel.remoteProfiles) { profile in
                                let name = viewModel.displayName(for: profile, using: localization)
                                let isSelected = viewModel.selectedRemoteProfileID == profile.id
                                let isProfileConnected = viewModel.connectedRemoteProfileIDs.contains(profile.id)
                                Button {
                                    viewModel.selectRemoteProfile(profile.id)
                                } label: {
                                    let labelText = isProfileConnected ? "● \(name)" : name
                                    if isSelected {
                                        Label(labelText, systemImage: "checkmark")
                                    } else {
                                        Text(labelText)
                                    }
                                }
                            }

                            Divider()
                        }

                        Button {
                            actions.toggleMacMicrophone()
                        } label: {
                            let title = viewModel.macMicrophoneSelectedDeviceIsReady
                                ? viewModel.macMicrophoneMenuTitle(using: localization)
                                : localization.text("popover.menu.mac_mic_mode")
                            if viewModel.isMacMicrophoneEnabled {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                        .disabled(viewModel.macMicrophoneState == .stopping)
                    }
                }

                Divider()

                Group {
                    Button(localization.text("popover.menu.virtual_mic_setup")) {
                        actions.openDoubaoSetup()
                    }

                    Button(localization.text("popover.menu.refresh_audio")) {
                        actions.refreshAudioDevices()
                    }

                    Button(localization.text("popover.menu.play_test_tone")) {
                        actions.sendTestTone()
                    }
                    .disabled(!viewModel.canSendTestTone)

                    Button(localization.text("popover.menu.reset_hud_position")) {
                        viewModel.resetRecordingLimitHUDPosition()
                    }
                }

                Divider()

                Group {
                    Button(
                        localization.text(
                            viewModel.isDetached
                                ? "popover.menu.dock_window"
                                : "popover.menu.detached_window"
                        )
                    ) {
                        onToggleDetach()
                    }

                    Button(localization.text("popover.menu.onboarding")) {
                        actions.openOnboarding()
                    }

                    Button(localization.text("permissions.page.title")) {
                        actions.openPermissionsSettings()
                    }

                    Button {
                        actions.toggleDockIcon()
                    } label: {
                        if viewModel.showDockIcon {
                            Label(
                                localization.text("about.preferences.show_dock_icon"),
                                systemImage: "checkmark"
                            )
                        } else {
                            Text(localization.text("about.preferences.show_dock_icon"))
                        }
                    }

                    Menu(localization.text("menu.language")) {
                        ForEach(AppLanguage.allCases) { language in
                            Button {
                                actions.selectLanguage(language)
                            } label: {
                                let label = language == .system
                                    ? localization.text("language.system")
                                    : language.nativeDisplayName
                                if localization.language == language {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    }

                    Button(localization.text("menu.check_for_updates")) {
                        actions.checkForUpdates()
                    }

                    Button(localization.text("menu.show_logs")) {
                        actions.openLogFolder()
                    }
                }

                Divider()

                Group {
                    Button(localization.text("common.action.quit")) {
                        actions.quit()
                    }
                }
            } label: {
                PopoverOverflowPillLabel()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(localization.text("popover.footer.more.accessibility"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.footerBackground)
    }

    // MARK: - Bindings & Helpers

    private var masterControlBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isMasterControlEnabled },
            set: { viewModel.setMasterControlEnabled($0) }
        )
    }

    private var voiceAudioRoutingBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isVoiceAudioRoutingEnabled },
            set: { viewModel.setVoiceAudioRoutingEnabled($0) }
        )
    }

    private var recordingLimitReminderBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isRecordingLimitReminderEnabled },
            set: { viewModel.setRecordingLimitReminderEnabled($0) }
        )
    }

    private func toggleDPadEditor(_ expanded: Bool) {
        if reduceMotion {
            isEditingDPad = expanded
        } else {
            withAnimation(.easeInOut(duration: 0.16)) {
                isEditingDPad = expanded
            }
        }
    }

    private var headerStatusText: String {
        switch viewModel.headerConnectionState {
        case .paused:
            return localization.text("popover.header.status.paused")
        case .connected:
            return localization.text("popover.header.status.connected")
        case .macMicrophone:
            return localization.text("popover.header.status.mac_mic")
        case .connecting:
            return localization.text("popover.header.status.connecting")
        case .searching:
            return localization.text("popover.header.status.searching")
        case .disconnected:
            return localization.text("popover.header.status.disconnected")
        }
    }

    private func headerStatusDotColor(palette: PopoverPalette) -> Color {
        switch viewModel.headerConnectionState {
        case .connected, .macMicrophone:
            return palette.statusGreen
        case .connecting, .searching:
            return palette.statusAmber
        case .paused, .disconnected:
            return palette.statusInactive
        }
    }

    private var batterySymbolName: String {
        if viewModel.powerState == .charging || viewModel.powerState == .externalPower {
            return "battery.100.bolt"
        }
        guard let level = viewModel.batteryLevel else {
            return "battery.50"
        }
        switch level {
        case 88...100:
            return "battery.100"
        case 63..<88:
            return "battery.75"
        case 38..<63:
            return "battery.50"
        case 15..<38:
            return "battery.25"
        default:
            return "battery.0"
        }
    }

    private func batteryTintColor(palette: PopoverPalette) -> Color {
        if viewModel.powerState == .charging || viewModel.powerState == .externalPower {
            return palette.statusGreen
        }
        guard let level = viewModel.batteryLevel else {
            return palette.statusGreen
        }
        if level <= 15 {
            return palette.statusRed
        }
        if level <= 25 {
            return palette.statusAmber
        }
        return palette.statusGreen
    }

    private func heroBadgeDotColor(palette: PopoverPalette) -> Color {
        if !viewModel.isMasterControlEnabled {
            return palette.statusInactive
        }
        if viewModel.isStreaming {
            return palette.statusRed
        }
        if viewModel.virtualMicBadgeState == .missing {
            return palette.statusAmber
        }
        if viewModel.isConnected || viewModel.isMacMicrophoneEnabled {
            return viewModel.isSystemDefaultInputMismatched
                ? palette.statusAmber
                : palette.statusGreen
        }
        return palette.statusInactive
    }

    private var heroTitleText: String {
        if !viewModel.isMasterControlEnabled {
            return localization.text("popover.hero.title.paused")
        }
        if viewModel.isStreaming {
            return localization.text("popover.hero.title.listening")
        }
        if viewModel.isConnected || viewModel.isMacMicrophoneEnabled {
            return localization.text("popover.hero.title.ready")
        }
        return localization.text("popover.hero.title.disconnected")
    }

    private var heroSubtitleText: String {
        if !viewModel.isMasterControlEnabled {
            return localization.text("popover.hero.subtitle.paused")
        }
        if !viewModel.isVoiceAudioRoutingEnabled {
            return localization.text("popover.hero.subtitle.routing_off")
        }
        if viewModel.virtualMicBadgeState == .missing {
            return localization.text("popover.hero.subtitle.install_mic")
        }
        return LocalizedMessage(
            "popover.hero.subtitle.select_mic",
            arguments: [viewModel.virtualMicName]
        ).text(using: localization)
    }

    private func liveEventDotColor(palette: PopoverPalette) -> Color {
        if !viewModel.isMasterControlEnabled {
            return palette.statusInactive
        }
        if viewModel.isStreaming {
            return palette.statusRed
        }
        if viewModel.virtualMicBadgeState == .missing {
            return palette.statusAmber
        }
        if viewModel.lastButtonLiveEvent != nil {
            return palette.statusGreen
        }
        return palette.statusInactive
    }

    private var liveEventText: String {
        if viewModel.isStreaming {
            return localization.text("popover.hero.event.voice_active")
        }
        if let event = viewModel.lastButtonLiveEvent {
            let name = viewModel.buttonDisplayName(for: event.button, using: localization)
            let key = event.isPressed
                ? "popover.hero.event.pressed"
                : "popover.hero.event.released"
            return LocalizedMessage(key, arguments: [name]).text(using: localization)
        }
        if viewModel.isMasterControlEnabled && viewModel.virtualMicBadgeState == .missing {
            return localization.text("popover.hero.event.missing_mic")
        }
        return localization.text("popover.hero.event.waiting")
    }

    private var heroSampleRateTelemetryText: String {
        if viewModel.hasLiveSampleRate {
            return LocalizedMessage(
                "popover.hero.mic_rate",
                arguments: [viewModel.sampleRateLabel]
            ).text(using: localization)
        }
        return localization.text("popover.hero.mic_rate_standby")
    }

    private var audioRoutingSubtitleText: String {
        let key = viewModel.virtualMicBadgeState != .missing
            ? "popover.voice.audio_routing.subtitle"
            : "popover.voice.audio_routing.subtitle_missing"
        return LocalizedMessage(key, arguments: [viewModel.virtualMicName])
            .text(using: localization)
    }

    private var dPadSummaryText: String {
        if viewModel.isDPadDefault {
            return localization.text("popover.button.dpad.summary_default")
        }
        return localization.text("popover.button.dpad.summary_custom")
    }

    private func shortVoiceKeyLabel(for mode: VoiceKeyMode) -> String {
        switch mode {
        case .function:
            return localization.text("popover.voice.key_mode.short.fn")
        case .leftCommand:
            return localization.text("popover.voice.key_mode.short.left_command")
        case .rightCommand:
            return localization.text("popover.voice.key_mode.short.right_command")
        case .leftOption:
            return localization.text("popover.voice.key_mode.short.left_option")
        case .rightOption:
            return localization.text("popover.voice.key_mode.short.right_option")
        }
    }

    private func shortActionLabel(for action: ButtonAction) -> String {
        switch action {
        case .disabled:
            return localization.text("popover.button.action.disabled")
        case .playPause:
            return localization.text("popover.button.action.play_pause")
        case .arrowUp:
            return localization.text("popover.button.action.arrow_up")
        case .arrowDown:
            return localization.text("popover.button.action.arrow_down")
        case .arrowLeft:
            return localization.text("popover.button.action.arrow_left")
        case .arrowRight:
            return localization.text("popover.button.action.arrow_right")
        case .pageUp:
            return localization.text("popover.button.action.page_up")
        case .pageDown:
            return localization.text("popover.button.action.page_down")
        case .volumeUp:
            return localization.text("popover.button.action.volume_up")
        case .volumeDown:
            return localization.text("popover.button.action.volume_down")
        default:
            return action.displayName(using: localization)
        }
    }

    private func symbolName(for action: ButtonAction) -> String? {
        switch action {
        case .returnKey:
            return "return"
        case .commandReturn:
            return "command"
        case .shiftReturn:
            return "shift"
        case .deleteBackward:
            return "delete.left"
        case .escape:
            return "escape"
        case .playPause:
            return "playpause"
        case .commandUndo:
            return "arrow.uturn.backward"
        case .previousCommandLeft:
            return "chevron.left"
        case .nextCommandRight:
            return "chevron.right"
        case .commandClose:
            return "xmark"
        case .appSwitcher:
            return "square.stack"
        case .arrowUp, .scrollUp, .pageUp:
            return "arrow.up"
        case .arrowDown, .scrollDown, .pageDown:
            return "arrow.down"
        case .arrowLeft, .commandPreviousTab, .spaceLeft:
            return "arrow.left"
        case .arrowRight, .commandNextTab, .spaceRight:
            return "arrow.right"
        case .volumeUp:
            return "speaker.wave.2"
        case .volumeDown:
            return "speaker.wave.1"
        case .disabled:
            return "nosign"
        default:
            return nil
        }
    }
}
