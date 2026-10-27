//
//  AppDelegate.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 28.05.2019.
//  Copyright © 2019 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import CPU
import RAM
import Disk
import Net
import Battery
import Sensors
import GPU
import ThermMonitoring

var modules: [Module] = []

@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    internal let monitoringPresentation = MonitoringPresentation()
    private let monitoringStore = SnapshotStore()
    private var monitoringCollector: MonitoringCollector?
    private var monitoringUpdates: Task<Void, Never>?
    private var initialCollection: Task<Void, Never>?
    internal var settingsWindow: SettingsWindow?
    internal var menuBarItem: NSStatusItem?
    internal lazy var combinedView = CombinedView()
    internal var modulesMounted = false
    internal var pauseState: Bool { Store.shared.bool(key: "pause", defaultValue: false) }

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        self.suppressStatusBarTilingConstraintUpdates()
        self.defaultValues()
        self.startMonitoringDataLayer()
        modules = [CPU(), GPU(), RAM(), Disk(), Sensors(), Network(), Battery()]
        _ = self.combinedView
        modules.reversed().forEach { $0.mount() }
        self.modulesMounted = true
        self.icon()
        NotificationCenter.default.addObserver(self, selector: #selector(listenForAppPause), name: .pause, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleToggleSettings), name: .toggleSettings, object: nil)
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            self?.handleKeyEvent(event)
            return event
        }
        if !self.pauseState && !modules.contains(where: { $0.enabled && $0.available && $0.menuBar.widgets.contains(where: { $0.isActive }) }) {
            self.ensureSettingsWindow().setIsVisible(true)
        }
        info("Therm started in local, read-only mode")
    }

    func applicationWillTerminate(_ notification: Notification) {
        self.monitoringUpdates?.cancel()
        self.initialCollection?.cancel()
        modules.forEach { $0.terminate() }
        DB.shared.flush()
    }

    deinit {
        self.monitoringUpdates?.cancel()
        self.initialCollection?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func startMonitoringDataLayer() {
        let store = self.monitoringStore
        let collector = MonitoringCollector(providers: NativeProviders.make(), store: store)
        self.monitoringCollector = collector
        self.monitoringUpdates = Task { [weak self] in
            for await snapshot in await store.updates() {
                guard !Task.isCancelled else { break }
                self?.monitoringPresentation.apply(snapshot)
            }
        }
        // One explicit read proves the boundary now. Phase 6 supplies the only recurring schedule.
        self.initialCollection = Task { await collector.collectOnce() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        self.ensureSettingsWindow().open(module: nil)
        return true
    }

    @objc private func handleToggleSettings(_ notification: Notification) {
        self.ensureSettingsWindow().open(module: notification.userInfo?["module"] as? String)
    }

    internal func ensureSettingsWindow() -> SettingsWindow {
        if let window = self.settingsWindow { return window }
        let window = SettingsWindow()
        window.onClose = { [weak self] in self?.settingsWindow = nil }
        self.settingsWindow = window
        return window
    }
}
