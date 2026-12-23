import AppKit
import SwiftUI
import ThermMonitoring

/// Owns the menu-bar item, the summary popover, and the one collector behind them.
@MainActor
public final class ThermController: NSObject, NSPopoverDelegate {
    public let model: AppModel
    let store = SnapshotStore()
    let collector: MonitoringCollector
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    /// Off only in the acceptance runner, so checks never interrupt whoever is using the Mac.
    var takesFocus = true
    private var updates: Task<Void, Never>?
    private var lifecycle: Task<Void, Never>?
    private var lifecycleRevision: UInt = 0
    private var started = false, asleep = false, needsGapReset = false

    public init(model: AppModel, providers: [any MetricProvider] = NativeProviders.make()) {
        self.model = model
        collector = MonitoringCollector(providers: providers, store: store)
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
        popover.hasFullSizeContent = true
        popover.delegate = self
        refreshStatusItem()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        model.preferencesChanged = { [weak self] in self?.refreshStatusItem(); self?.synchronize() }

        updates = Task { [weak self, store] in
            await self?.model.openHistory()
            for await snapshot in await store.updates() {
                guard let self, !Task.isCancelled else { return }
                model.apply(snapshot)
                refreshStatusItem()
                await model.history.record(snapshot, at: .now)
                // Ten providers finish at slightly different moments. The stream keeps only the newest, so one pause folds them together.
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        synchronize()
    }

    public func stop() async {
        updates?.cancel()
        lifecycle?.cancel()
        await collector.stop()
        await model.history.flush()
        await model.history.store.close()
    }

    // MARK: Menu bar

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        let title = model.menuBar()
        if button.title != title.text {
            button.title = title.text
            button.setAccessibilityLabel("Therm")
            button.setAccessibilityValue(title.spoken)
            button.toolTip = title.spoken
        }
        let symbol = title.text.isEmpty ? NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: "Therm") : nil
        if (button.image == nil) != (symbol == nil) { button.image = symbol }
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showMenu() } else { toggleSummary() }
    }

    private func showMenu() {
        let menu = NSMenu()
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
        setVisible(true)
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let host = NSHostingController(rootView: SummaryPanel(model: model, actions: .init()))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        if takesFocus { NSApp.activate() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if takesFocus { host.view.window?.makeKey() }
    }

    public func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        setVisible(false)
    }

    private func setVisible(_ visible: Bool) {
        guard model.visible != visible else { return }
        model.visible = visible
        synchronize()
    }

    // MARK: Sampling

    /// One coalescing task: rapid open, close and settings changes never queue sampling work.
    private func synchronize() {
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

/// Reads the live model, so the hosting view itself never has to be replaced.
struct SummaryPanel: View {
    let model: AppModel
    let actions: SummaryActions
    var body: some View {
        if let summary = model.summary {
            SummaryView(style: model.style, model: summary, actions: actions)
                .background { (model.style.tokens.background ?? .clear).ignoresSafeArea() }
        }
    }
}
