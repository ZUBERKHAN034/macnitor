import AppKit
import Observation
import SwiftUI

/// Settings closes with Escape like a native preferences window.
private final class SettingsWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

/// Owns the Settings window and its fixed, task-based sidebar navigation.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    enum Pane: Int, CaseIterable, Identifiable {
        case general = 0
        case modules = 1
        case alerts = 2
        case privacy = 3
        case advanced = 4

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .general:
                String(localized: "settings.tab.general", defaultValue: "General")
            case .modules:
                String(localized: "settings.tab.modules", defaultValue: "Menu Bar")
            case .alerts:
                String(localized: "settings.tab.alerts", defaultValue: "Alerts")
            case .privacy:
                String(localized: "settings.tab.privacy", defaultValue: "Privacy")
            case .advanced:
                String(localized: "settings.tab.advanced", defaultValue: "Advanced")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .modules: "menubar.rectangle"
            case .alerts: "bell.badge"
            case .privacy: "hand.raised"
            case .advanced: "slider.horizontal.3"
            }
        }

        var subtitle: String {
            switch self {
            case .general: String(localized: "Make Macnitor feel at home on your Mac.")
            case .modules: String(localized: "Choose what you see at a glance.")
            case .alerts: String(localized: "Know when your Mac needs attention.")
            case .privacy: String(localized: "Your readings stay on your Mac.")
            case .advanced: String(localized: "Monitoring, automation, and maintenance.")
            }
        }
    }

    private let model: AppModel
    private let dock: DockPresence
    private let defaults = UserDefaults.standard
    private var window: NSWindow?
    private var navigation: SettingsNavigationState?

    private static let initialContentSize = NSSize(width: 860, height: 640)
    private static let minimumContentSize = NSSize(width: 780, height: 560)
    private static let frameAutosaveName = "mectrics.settings"
    private static let selectedPaneKey = "settings.selectedPane"

    init(model: AppModel, dock: DockPresence) {
        self.model = model
        self.dock = dock
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func show(pane: Pane? = nil) {
        dock.windowDidOpen(self)
        if window == nil {
            window = makeWindow()
        }
        if let pane {
            navigation?.selectedPane = pane
            defaults.set(pane.rawValue, forKey: Self.selectedPaneKey)
        }
        clampToVisibleScreen()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.clearInitialFocus()
    }

    func windowWillClose(_ notification: Notification) {
        dock.windowWillClose(self)
        // Drop the SwiftUI tree so settings stops observing the model while closed.
        window = nil
        navigation = nil
    }

    private func makeWindow() -> NSWindow {
        let savedIndex = defaults.integer(forKey: Self.selectedPaneKey)
        let initialPane = Pane(rawValue: savedIndex) ?? .general
        let navigation = SettingsNavigationState(selectedPane: initialPane)
        self.navigation = navigation

        let host = NSHostingController(
            rootView: SettingsNavigationView(navigation: navigation, model: model) { [weak self] pane in
                self?.selectionDidChange(to: pane)
            }
            .quietFocusRing()
        )
        host.sizingOptions = []

        let window = SettingsWindow(
            contentRect: NSRect(origin: .zero, size: Self.initialContentSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = host
        window.title = String(localized: "Settings")
        window.isReleasedWhenClosed = false
        window.contentMinSize = Self.minimumContentSize
        window.delegate = self
        window.titleVisibility = .visible
        window.titlebarSeparatorStyle = .none
        window.toolbarStyle = .unified
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
        window.standardWindowButton(.zoomButton)?.isEnabled = false

        let restored = window.setFrameUsingName(Self.frameAutosaveName)
        window.setFrameAutosaveName(Self.frameAutosaveName)
        if !restored {
            window.center()
        }
        return window
    }

    private func selectionDidChange(to pane: Pane) {
        defaults.set(pane.rawValue, forKey: Self.selectedPaneKey)
    }

    @objc private func screenParametersDidChange() {
        clampToVisibleScreen()
    }

    /// Keeps a restored window fully reachable after a display is removed or changed.
    private func clampToVisibleScreen() {
        guard let window else { return }
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let target = screens.max { lhs, rhs in
            lhs.visibleFrame.intersection(window.frame).area
                < rhs.visibleFrame.intersection(window.frame).area
        } ?? NSScreen.main ?? screens[0]
        let visible = target.visibleFrame
        var frame = window.frame
        frame.size.width = min(max(frame.width, Self.minimumContentSize.width), visible.width)
        frame.size.height = min(max(frame.height, Self.minimumContentSize.height), visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        window.setFrame(frame, display: window.isVisible)
    }
}

@MainActor
@Observable
private final class SettingsNavigationState {
    var selectedPane: SettingsWindowController.Pane

    init(selectedPane: SettingsWindowController.Pane) {
        self.selectedPane = selectedPane
    }
}

@MainActor
private struct SettingsNavigationView: View {
    @Bindable var navigation: SettingsNavigationState
    let model: AppModel
    let onSelectionChanged: (SettingsWindowController.Pane) -> Void

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.selectedPane) {
                Section {
                    ForEach([SettingsWindowController.Pane.general, .modules, .alerts]) { pane in
                        sidebarRow(pane)
                    }
                }
                Section {
                    ForEach([SettingsWindowController.Pane.privacy, .advanced]) { pane in
                        sidebarRow(pane)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 220)
            .accessibilityLabel(
                Text(String(localized: "settings.accessibility.sections", defaultValue: "Settings sections"))
            )
            .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                SettingsPageHeader(
                    title: navigation.selectedPane.title,
                    subtitle: navigation.selectedPane.subtitle
                )
                paneContent(for: navigation.selectedPane)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scrollContentBackground(.hidden)
                    .controlSize(.regular)
            }
            .frame(maxWidth: 700, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle(Text("Settings"))
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: navigation.selectedPane) { _, pane in
            onSelectionChanged(pane)
        }
    }

    private func sidebarRow(_ pane: SettingsWindowController.Pane) -> some View {
        Label {
            Text(pane.title).font(.system(size: 13, weight: .medium))
        } icon: {
            Image(systemName: pane.symbol)
                .font(.system(size: 15, weight: .regular))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
        .tag(pane)
    }

    private func paneContent(for pane: SettingsWindowController.Pane) -> AnyView {
        switch pane {
        case .general:
            AnyView(GeneralSettingsTab(model: model))
        case .modules:
            AnyView(MenuBarBuilderView(model: model))
        case .alerts:
            AnyView(AlertsSettingsTab(model: model))
        case .privacy:
            AnyView(PrivacySettingsTab(model: model))
        case .advanced:
            AnyView(AdvancedSettingsTab(model: model))
        }
    }
}

private extension NSRect {
    var area: CGFloat {
        isNull ? 0 : width * height
    }
}
