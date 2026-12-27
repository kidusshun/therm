import AppKit
import SwiftUI
import ThermMonitoring
import UserNotifications

/// Owns the menu-bar item, the summary popover, the windows, and the one collector behind them.
@MainActor
public final class ThermController: NSObject, NSPopoverDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    public let model: AppModel
    let store = SnapshotStore()
    let collector: MonitoringCollector
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    let details: DetailsModel
    let settingsRoute = SettingsRoute()
    private(set) var windows: [WindowKind: NSWindow] = [:]
    /// Off only in the acceptance runner, so checks never interrupt whoever is using the Mac.
    var takesFocus = true
    private var updates: Task<Void, Never>?
    private var lifecycle: Task<Void, Never>?
    private var lifecycleRevision: UInt = 0
    private var shownItems: [AppModel.MenuBarItem]?, shownLabels = false, menuBarDrawnAt: TimeInterval = 0
    private var started = false, asleep = false, needsGapReset = false

    public init(model: AppModel, providers: [any MetricProvider] = NativeProviders.make()) {
        self.model = model
        collector = MonitoringCollector(providers: providers, store: store)
        details = DetailsModel(app: model)
        super.init()
    }

    public func start() {
        statusItem.autosaveName = "Therm"
        if let button = statusItem.button {
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.delegate = self
        refreshStatusItem()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        model.preferencesChanged = { [weak self] in self?.refreshStatusItem(); self?.synchronize() }
        if Bundle.main.bundleURL.pathExtension == "app" { UNUserNotificationCenter.current().delegate = self }

        updates = Task { [weak self, store] in
            await self?.model.openHistory()
            for await snapshot in await store.updates() {
                guard let self, !Task.isCancelled else { return }
                let events = model.apply(snapshot)
                // Redrawing the menu bar costs macOS more than everything else in a round. It keeps the closed pace while a window shows the same numbers live.
                let now = ProcessInfo.processInfo.systemUptime
                // A dash gives way as soon as there is a number.
                let arrived = zip(shownItems ?? [], model.menuBarItems()).contains { $0.text == Format.missing && $1.text != Format.missing }
                if arrived || now - menuBarDrawnAt >= SamplingConfiguration().tick * 0.8 { menuBarDrawnAt = now; refreshStatusItem() }
                await model.handle(events)
                await model.record(snapshot)
            }
        }
        synchronize()
        if !model.welcomed { show(.welcome) }
    }

    public func stop() async {
        updates?.cancel()
        lifecycle?.cancel()
        await collector.stop()
        await model.finish()
        await model.history.flush()
        await model.history.store.close()
    }

    // MARK: Menu bar

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        let items = model.menuBarItems(), labels = model.preferences.menuBarLabels
        guard items != shownItems || labels != shownLabels else { return }
        (shownItems, shownLabels) = (items, labels)
        let title = labels ? "" : model.menuBar().text
        if button.title != title { button.title = title }
        button.image = items.isEmpty ? NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: "Therm") : labels ? MenuBarImage.draw(items) : nil
        let position: NSControl.ImagePosition = button.image == nil ? .noImage : .imageOnly
        if button.imagePosition != position { button.imagePosition = position }
        let spoken = items.map(\.spoken).joined(separator: ", ")
        button.setAccessibilityLabel("Therm")
        button.setAccessibilityValue(spoken)
        button.toolTip = items.isEmpty ? "Therm" : spoken
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showMenu() } else { toggleSummary() }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Details", action: #selector(showDetails), keyEquivalent: "d").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Therm", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        guard let button = statusItem.button else { return }
        menu.popUp(positioning: nil, at: .init(x: 0, y: button.bounds.maxY + 5), in: button)
    }

    // MARK: Summary

    public func toggleSummary() {
        if popover.isShown { popover.performClose(nil) } else { showSummary() }
    }

    public func showSummary() {
        guard !popover.isShown, let button = statusItem.button else { return }
        model.surfaces.insert(.summary)
        synchronize()
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let room = (button.window?.screen ?? .main)?.visibleFrame.height ?? 800
        let host = NSHostingController(rootView: SummaryPanel(model: model, actions: actions, room: room))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        if takesFocus { NSApp.activate() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        PopoverBackdrop.place(behind: host.view)
        if takesFocus { host.view.window?.makeKey() }
    }

    public func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        model.openCard = nil
        model.surfaces.remove(.summary)
        synchronize()
    }

    private var actions: SummaryActions {
        .init(openDetail: { [weak self] section in self?.openDetails(section) }, openSettings: { [weak self] in self?.showSettings() })
    }

    // MARK: Windows

    enum WindowKind: String { case details, settings, welcome }

    func openDetails(_ section: DetailSection) {
        details.section = section
        show(.details)
    }

    @objc public func showDetails() { show(.details) }
    @objc public func showSettings() { show(.settings) }

    func show(_ kind: WindowKind) {
        if popover.isShown { popover.performClose(nil) }
        let window = windows[kind] ?? makeWindow(kind)
        windows[kind] = window
        updateSurface(kind, shown: true)
        if takesFocus {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else { window.orderFrontRegardless() }
    }

    private func makeWindow(_ kind: WindowKind) -> NSWindow {
        let root: AnyView, size: NSSize, title: String
        switch kind {
        case .details:
            root = AnyView(DetailsView(details: details) { [weak self] in self?.settingsRoute.pane = .incidents; self?.showSettings() })
            (size, title) = (.init(width: 940, height: 680), "Therm details")
        case .settings:
            root = AnyView(SettingsView(app: model, route: settingsRoute))
            (size, title) = (.init(width: 820, height: 640), "Therm settings")
        case .welcome:
            root = AnyView(WelcomeView(app: model) { [weak self] in self?.windows[.welcome]?.close(); self?.showSummary() })
            (size, title) = (.init(width: 500, height: 520), "Welcome to Therm")
        }
        let host = NSHostingController(rootView: root)
        host.sizingOptions = kind == .welcome ? .preferredContentSize : .minSize
        let window = NSWindow(contentViewController: host)
        window.styleMask = kind == .welcome ? [.titled, .closable, .fullSizeContentView] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.identifier = .init("Therm.\(kind.rawValue)")
        if kind != .welcome { window.setContentSize(size) }
        window.center()
        if kind != .welcome { window.setFrameAutosaveName("Therm.\(kind.rawValue)") }
        return window
    }

    private func updateSurface(_ kind: WindowKind, shown: Bool) {
        let surface: AppModel.Surface
        switch kind {
        case .details: surface = .details
        case .settings: surface = .settings
        case .welcome: return
        }
        if shown { model.surfaces.insert(surface) } else { model.surfaces.remove(surface) }
        synchronize()
    }

    private func kind(of notification: Notification) -> WindowKind? {
        windows.first { $0.value === notification.object as? NSWindow }?.key
    }

    /// A covered or minimized window goes back to the slower sampling rate.
    public func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let kind = kind(of: notification), let window = windows[kind] else { return }
        updateSurface(kind, shown: window.occlusionState.contains(.visible))
    }

    public func windowWillClose(_ notification: Notification) {
        guard let kind = kind(of: notification) else { return }
        windows[kind] = nil
        updateSurface(kind, shown: false)
        if kind == .welcome { model.welcomed = true }
    }

    // MARK: Notifications

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await openDetails(.incidents)
    }

    // MARK: Sampling

    /// One coalescing task: rapid open, close and settings changes never queue sampling work.
    private func synchronize() {
        if !model.visible {
            // Closed windows leave their memory half used. This hands the empty part back to macOS.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                if self?.model.visible == false { malloc_zone_pressure_relief(nil, 0) }
            }
        }
        lifecycleRevision &+= 1
        guard lifecycle == nil else { return }
        lifecycle = Task { [weak self] in
            while let self, !Task.isCancelled {
                let revision = lifecycleRevision
                let configuration = SamplingConfiguration(profile: model.preferences.samplingProfile, popoverVisible: model.visible)
                let suspended = asleep
                if needsGapReset { needsGapReset = false; await collector.setSuspended(true); await model.history.flush() }
                await collector.configure(configuration)
                await collector.setSuspended(suspended)
                if !started { started = true; await collector.start(configuration: configuration) }
                if revision == lifecycleRevision { lifecycle = nil; return }
            }
        }
    }

    @objc private func willSleep() { asleep = true; needsGapReset = true; synchronize() }
    @objc private func didWake() { asleep = false; needsGapReset = true; synchronize() }
}

/// Gives the arrow the panel's color. `hasFullSizeContent` would too, but on macOS 27 it can size the popover
/// 26 points too small or place the panel 13 points off, and either one cuts off the panel's edges.
private final class PopoverBackdrop: NSView {
    static func place(behind panel: NSView) {
        guard let frame = panel.superview, !frame.subviews.contains(where: { $0 is PopoverBackdrop }) else { return }
        let backdrop = PopoverBackdrop(frame: frame.bounds)
        backdrop.autoresizingMask = [.width, .height]
        backdrop.wantsLayer = true
        frame.addSubview(backdrop, positioned: .below, relativeTo: panel)
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor(Theme.background).cgColor }
}

/// Reads the live model, so the hosting view itself never has to be replaced.
struct SummaryPanel: View {
    @Bindable var model: AppModel
    let actions: SummaryActions
    /// Height of the screen under the menu bar.
    let room: CGFloat
    @State private var height: CGFloat = 0
    /// Leaves space for the popover's arrow and edge.
    private var limit: CGFloat { room - 24 }

    var body: some View {
        if let summary = model.summary {
            // Scrolls only when an open graph would push the footer off a small screen.
            Group { if height > limit { ScrollView { panel(summary) }.frame(height: limit) } else { panel(summary) } }
                .fixedSize()
        }
    }

    private func panel(_ summary: SummaryModel) -> some View {
        SummaryView(model: summary, actions: actions, open: $model.openCard)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}
