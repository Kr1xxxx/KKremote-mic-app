import AppKit
import Foundation
import SwiftUI

struct RemoteControlPopoverActions {
    let reconnect: () -> Void
    let openFullSettings: () -> Void
    let openMappingSettings: () -> Void
    let openPermissionsSettings: () -> Void
    let openDoubaoSetup: () -> Void
    let switchDefaultInputToVirtualMic: () -> Void
    let refreshAudioDevices: () -> Void
    let sendTestTone: () -> Void
    let toggleMacMicrophone: () -> Void
    let openOnboarding: () -> Void
    let openLogFolder: () -> Void
    let selectLanguage: (AppLanguage) -> Void
    let toggleDockIcon: () -> Void
    let checkForUpdates: () -> Void
    let quit: () -> Void

    init(
        reconnect: @escaping () -> Void,
        openFullSettings: @escaping () -> Void,
        openMappingSettings: @escaping () -> Void,
        openPermissionsSettings: @escaping () -> Void,
        openDoubaoSetup: @escaping () -> Void,
        switchDefaultInputToVirtualMic: @escaping () -> Void = {},
        refreshAudioDevices: @escaping () -> Void,
        sendTestTone: @escaping () -> Void,
        toggleMacMicrophone: @escaping () -> Void,
        openOnboarding: @escaping () -> Void,
        openLogFolder: @escaping () -> Void,
        selectLanguage: @escaping (AppLanguage) -> Void,
        toggleDockIcon: @escaping () -> Void,
        checkForUpdates: @escaping () -> Void = {},
        quit: @escaping () -> Void
    ) {
        self.reconnect = reconnect
        self.openFullSettings = openFullSettings
        self.openMappingSettings = openMappingSettings
        self.openPermissionsSettings = openPermissionsSettings
        self.openDoubaoSetup = openDoubaoSetup
        self.switchDefaultInputToVirtualMic = switchDefaultInputToVirtualMic
        self.refreshAudioDevices = refreshAudioDevices
        self.sendTestTone = sendTestTone
        self.toggleMacMicrophone = toggleMacMicrophone
        self.openOnboarding = openOnboarding
        self.openLogFolder = openLogFolder
        self.selectLanguage = selectLanguage
        self.toggleDockIcon = toggleDockIcon
        self.checkForUpdates = checkForUpdates
        self.quit = quit
    }
}

private final class PopoverFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    override func performClose(_ sender: Any?) {
        close()
    }
}

@MainActor
final class RemoteControlPopoverController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    let viewModel: RemoteControlPopoverViewModel

    private let localization: LocalizationStore
    private let actions: RemoteControlPopoverActions
    private let canPresentUI: @MainActor () -> Bool
    private let logger: (String) -> Void

    private var popover: NSPopover?
    private var floatingPanel: PopoverFloatingPanel?
    private weak var lastAnchorButton: NSStatusBarButton?
    private var isTransitioningContainer = false
    private var suppressNextToggleUntilUptime: TimeInterval = 0
    private var latestMeasuredHeight: CGFloat?

    private(set) var isPopoverShown = false
    private(set) var isFloatingPanelShown = false

    private static let preferredWidth: CGFloat = PopoverMetrics.width
    private static let fallbackHeight: CGFloat = 540
    private static let screenEdgeInset: CGFloat = 12
    private static let toggleReopenSuppressionSeconds: TimeInterval = 0.35

    var isAnySurfaceVisible: Bool {
        isPopoverShown || isFloatingPanelShown
    }

    init(
        model: BridgeAppModel,
        localization: LocalizationStore,
        actions: RemoteControlPopoverActions,
        canPresentUI: @escaping @MainActor () -> Bool = { NSApp != nil },
        logger: @escaping (String) -> Void = { AppLogger.shared.write($0) }
    ) {
        self.viewModel = RemoteControlPopoverViewModel(model: model)
        self.localization = localization
        self.actions = actions
        self.canPresentUI = canPresentUI
        self.logger = logger
        super.init()
    }

    // MARK: - Public Presentation API

    func toggle(relativeTo button: NSStatusBarButton) {
        lastAnchorButton = button

        if isFloatingPanelShown {
            activateFloatingPanel(reason: "status_item_click")
            return
        }

        if ProcessInfo.processInfo.systemUptime < suppressNextToggleUntilUptime {
            suppressNextToggleUntilUptime = 0
            return
        }

        if isPopoverShown || popover?.isShown == true {
            closePopoverIfShown(reason: "status_item_toggle")
        } else {
            showPopover(relativeTo: button, reason: "status_item_click")
        }
    }

    func showOrActivate(relativeTo button: NSStatusBarButton?, reason: String) {
        if let button {
            lastAnchorButton = button
        }
        if isFloatingPanelShown {
            activateFloatingPanel(reason: reason)
        } else if let anchor = button ?? lastAnchorButton {
            showPopover(relativeTo: anchor, reason: reason)
        }
    }

    func clearAnchorButton() {
        lastAnchorButton = nil
    }

    func closePopoverIfKeyWindow() -> Bool {
        guard isPopoverShown,
              let popoverWindow = popover?.contentViewController?.view.window,
              popoverWindow === NSApp.keyWindow
        else {
            return false
        }
        closePopoverIfShown(reason: "keyboard_close")
        return true
    }

    func showPopover(relativeTo button: NSStatusBarButton, reason: String) {
        lastAnchorButton = button

        if isFloatingPanelShown {
            dockBackToPopover(reason: reason)
            return
        }

        if isPopoverShown, let existingPopover = popover, existingPopover.isShown {
            refreshPreferredContentSizeIfVisible()
            return
        }

        let uiEnabled = canPresentUI()
        if uiEnabled && button.window == nil {
            logger("UI POPOVER phase=fallback mode=floating_panel reason=\(reason)_missing_anchor_window")
            detachToFloatingPanel(reason: "\(reason)_missing_anchor_window")
            return
        }

        viewModel.isDetached = false
        viewModel.attach()
        isPopoverShown = true

        guard uiEnabled else {
            logger("UI POPOVER phase=opened mode=popover headless=true reason=\(reason)")
            return
        }

        latestMeasuredHeight = nil
        let newPopover = NSPopover()
        newPopover.behavior = .transient
        newPopover.animates = true
        newPopover.delegate = self

        let hostingController = makeHostingController()
        newPopover.contentViewController = hostingController
        newPopover.contentSize = preferredContentSize(for: hostingController)

        popover = newPopover
        activateApplication()
        newPopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        newPopover.contentViewController?.view.window?.makeKey()
        logger("UI POPOVER phase=opened mode=popover reason=\(reason)")
    }

    func closePopoverIfShown(reason: String) {
        guard isPopoverShown || popover != nil else { return }

        if let existingPopover = popover {
            existingPopover.delegate = nil
            if existingPopover.isShown {
                existingPopover.performClose(nil)
            }
            existingPopover.contentViewController = nil
            popover = nil
        }

        latestMeasuredHeight = nil
        isPopoverShown = false
        if !isTransitioningContainer && !isFloatingPanelShown {
            viewModel.detach()
            logger("UI POPOVER phase=closed mode=popover reason=\(reason)")
        }
    }

    func toggleDetachedMode() {
        if isFloatingPanelShown {
            dockBackToPopover(reason: "header_dock")
        } else {
            detachToFloatingPanel(reason: "header_detach")
        }
    }

    func detachToFloatingPanel(reason: String = "detach") {
        guard !isFloatingPanelShown else {
            activateFloatingPanel(reason: reason)
            return
        }

        let initialFrame = popover?.contentViewController?.view.window?.frame
        isTransitioningContainer = true
        defer { isTransitioningContainer = false }

        if let existingPopover = popover {
            existingPopover.delegate = nil
            if existingPopover.isShown {
                existingPopover.performClose(nil)
            }
            existingPopover.contentViewController = nil
            popover = nil
        }
        isPopoverShown = false

        viewModel.isDetached = true
        viewModel.attach()
        isFloatingPanelShown = true

        guard canPresentUI() else {
            logger("UI POPOVER phase=detached mode=floating_panel headless=true reason=\(reason)")
            return
        }

        latestMeasuredHeight = nil
        let hostingController = makeHostingController()
        let targetSize = preferredContentSize(for: hostingController)
        let origin = clampedPanelOrigin(preferredFrame: initialFrame, size: targetSize)
        let contentRect = NSRect(origin: origin, size: targetSize)

        let panel = PopoverFloatingPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentViewController = hostingController
        panel.setContentSize(targetSize)
        panel.setFrameOrigin(origin)

        floatingPanel = panel
        activateApplication()
        panel.makeKeyAndOrderFront(nil)
        logger("UI POPOVER phase=detached mode=floating_panel reason=\(reason)")
    }

    func dockBackToPopover(reason: String = "dock") {
        guard isFloatingPanelShown || floatingPanel != nil else { return }

        isTransitioningContainer = true
        defer { isTransitioningContainer = false }

        if let panel = floatingPanel {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.contentViewController = nil
            floatingPanel = nil
        }
        latestMeasuredHeight = nil
        isFloatingPanelShown = false
        viewModel.isDetached = false

        if let anchor = lastAnchorButton, (!canPresentUI() || anchor.window != nil) {
            showPopover(relativeTo: anchor, reason: "docked_\(reason)")
            logger("UI POPOVER phase=docked mode=popover reason=\(reason)")
        } else {
            lastAnchorButton = nil
            viewModel.detach()
            logger("UI POPOVER phase=closed mode=floating_panel reason=dock_no_anchor")
        }
    }

    func closeFloatingPanel(reason: String) {
        guard isFloatingPanelShown || floatingPanel != nil else { return }

        if let panel = floatingPanel {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.contentViewController = nil
            floatingPanel = nil
        }
        latestMeasuredHeight = nil
        isFloatingPanelShown = false
        viewModel.isDetached = false

        if !isTransitioningContainer && !isPopoverShown {
            viewModel.detach()
            logger("UI POPOVER phase=closed mode=floating_panel reason=\(reason)")
        }
    }

    func updatePreferredHeight(_ measuredHeight: CGFloat) {
        guard canPresentUI(), measuredHeight > 100, measuredHeight.isFinite else { return }
        let targetHeight = ceil(measuredHeight)
        if let previous = latestMeasuredHeight, abs(previous - targetHeight) <= 1 {
            return
        }
        latestMeasuredHeight = targetHeight
        Task { @MainActor [weak self] in
            guard let self, self.latestMeasuredHeight == targetHeight else { return }
            self.applyPreferredContentSize(NSSize(width: Self.preferredWidth, height: targetHeight))
        }
    }

    func refreshPreferredContentSizeIfVisible() {
        guard canPresentUI() else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let popover = self.popover,
               popover.isShown,
               let host = popover.contentViewController {
                let targetSize = self.latestMeasuredHeight.map {
                    NSSize(width: Self.preferredWidth, height: $0)
                } ?? self.preferredContentSize(for: host)
                self.applyPreferredContentSize(targetSize)
            } else if let panel = self.floatingPanel,
                      self.isFloatingPanelShown,
                      let host = panel.contentViewController {
                let targetSize = self.latestMeasuredHeight.map {
                    NSSize(width: Self.preferredWidth, height: $0)
                } ?? self.preferredContentSize(for: host)
                self.applyPreferredContentSize(targetSize)
            }
        }
    }

    func tearDown(reason: String) {
        isTransitioningContainer = true
        defer { isTransitioningContainer = false }

        if let existingPopover = popover {
            existingPopover.delegate = nil
            if existingPopover.isShown {
                existingPopover.performClose(nil)
            }
            existingPopover.contentViewController = nil
            popover = nil
        }

        if let panel = floatingPanel {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.contentViewController = nil
            floatingPanel = nil
        }

        latestMeasuredHeight = nil
        isPopoverShown = false
        isFloatingPanelShown = false
        viewModel.isDetached = false
        viewModel.detach()
        logger("UI POPOVER phase=teardown reason=\(reason)")
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        if let button = lastAnchorButton, let buttonWindow = button.window {
            let mouseLocation = NSEvent.mouseLocation
            if buttonWindow.frame.contains(mouseLocation) {
                suppressNextToggleUntilUptime =
                    ProcessInfo.processInfo.systemUptime + Self.toggleReopenSuppressionSeconds
            }
        }

        if let existingPopover = popover {
            existingPopover.delegate = nil
            existingPopover.contentViewController = nil
            popover = nil
        }
        latestMeasuredHeight = nil
        isPopoverShown = false

        if !isTransitioningContainer && !isFloatingPanelShown {
            viewModel.detach()
            logger("UI POPOVER phase=closed mode=popover reason=dismissed")
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === floatingPanel
        else { return }

        window.delegate = nil
        window.contentViewController = nil
        floatingPanel = nil
        latestMeasuredHeight = nil
        isFloatingPanelShown = false
        viewModel.isDetached = false

        if !isTransitioningContainer && !isPopoverShown {
            viewModel.detach()
            logger("UI POPOVER phase=closed mode=floating_panel reason=window_will_close")
        }
    }

    // MARK: - Helpers

    private func activateFloatingPanel(reason: String) {
        guard canPresentUI(), let panel = floatingPanel else { return }
        activateApplication()
        panel.makeKeyAndOrderFront(nil)
        logger("UI POPOVER phase=activated mode=floating_panel reason=\(reason)")
    }

    private func activateApplication() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func applyPreferredContentSize(_ targetSize: NSSize) {
        if let popover, popover.isShown {
            if abs(popover.contentSize.height - targetSize.height) > 1
                || abs(popover.contentSize.width - targetSize.width) > 1 {
                popover.contentSize = targetSize
            }
        }
        if let panel = floatingPanel, isFloatingPanelShown {
            let currentFrame = panel.frame
            if abs(currentFrame.height - targetSize.height) > 1
                || abs(currentFrame.width - targetSize.width) > 1 {
                let newOrigin = clampedPanelOrigin(preferredFrame: currentFrame, size: targetSize)
                panel.setFrame(NSRect(origin: newOrigin, size: targetSize), display: true, animate: false)
                panel.invalidateShadow()
            }
        }
    }

    private func makeHostingController() -> NSHostingController<AnyView> {
        let rootView = RemoteControlPopoverView(
            viewModel: viewModel,
            actions: actions,
            onToggleDetach: { [weak self] in
                self?.toggleDetachedMode()
            },
            onPreferredHeightDidChange: { [weak self] height in
                self?.updatePreferredHeight(height)
            }
        )
        .environmentObject(localization)

        let controller = NSHostingController(rootView: AnyView(rootView))
        controller.sizingOptions = [.preferredContentSize]
        return controller
    }

    private func preferredContentSize(for controller: NSViewController) -> NSSize {
        controller.view.layoutSubtreeIfNeeded()
        let fitting = controller.view.fittingSize
        let height = fitting.height > 120 ? ceil(fitting.height) : Self.fallbackHeight
        return NSSize(width: Self.preferredWidth, height: height)
    }

    private func clampedPanelOrigin(preferredFrame: NSRect?, size: NSSize) -> NSPoint {
        let screen: NSScreen? = {
            if let preferredFrame {
                let center = NSPoint(x: preferredFrame.midX, y: preferredFrame.midY)
                if let matched = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                    return matched
                }
            }
            if let buttonWindow = lastAnchorButton?.window, let buttonScreen = buttonWindow.screen {
                return buttonScreen
            }
            return NSScreen.main ?? NSScreen.screens.first
        }()

        let visibleFrame = screen?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let rawOrigin: NSPoint = {
            if let preferredFrame {
                return NSPoint(
                    x: preferredFrame.midX - size.width / 2,
                    y: preferredFrame.maxY - size.height
                )
            }
            return NSPoint(
                x: visibleFrame.maxX - size.width - Self.screenEdgeInset,
                y: visibleFrame.maxY - size.height - Self.screenEdgeInset
            )
        }()

        let minX = visibleFrame.minX + Self.screenEdgeInset
        let maxX = max(minX, visibleFrame.maxX - size.width - Self.screenEdgeInset)
        let minY = visibleFrame.minY + Self.screenEdgeInset
        let maxY = max(minY, visibleFrame.maxY - size.height - Self.screenEdgeInset)

        return NSPoint(
            x: min(max(rawOrigin.x, minX), maxX),
            y: min(max(rawOrigin.y, minY), maxY)
        )
    }
}
