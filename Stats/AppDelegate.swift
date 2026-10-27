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
    private var monitoringLifecycle: Task<Void, Never>?
    private var lifecycleRevision: UInt = 0
    private var monitoringStarted = false
    private var systemAsleep = false
    private var needsGapReset = false
    private var visiblePopovers: Set<ObjectIdentifier> = []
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
        modules = [CPU(), RAM(), Disk(), Sensors(), Network(), Battery()]
        _ = self.combinedView
        modules.reversed().forEach { $0.mount() }
        self.modulesMounted = true
        self.startMonitoringDataLayer()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(monitoringWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(monitoringDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(monitoringVisibilityChanged), name: .popupVisibilityChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(monitoringPreferencesChanged), name: Notification.Name("ThermSamplingPreferencesChanged"), object: nil)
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
        self.monitoringLifecycle?.cancel()
        if let collector = monitoringCollector { Task { await collector.stop() } }
        modules.forEach { $0.terminate() }
        DB.shared.flush()
    }

    deinit {
        self.monitoringUpdates?.cancel()
        self.monitoringLifecycle?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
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
                modules.forEach { $0.updateSnapshot(snapshot) }
            }
        }
        self.synchronizeMonitoring()
    }

    // One coalescing lifecycle task; rapid visibility/settings events never queue sampling work.
    internal func synchronizeMonitoring() {
        lifecycleRevision &+= 1
        guard monitoringLifecycle == nil, let collector = monitoringCollector else { return }
        monitoringLifecycle = Task { [weak self] in
            while let self, !Task.isCancelled {
                let revision = self.lifecycleRevision
                let profile = SamplingProfile(rawValue: Store.shared.string(key: "Therm_samplingProfile", defaultValue: "normal")) ?? .normal
                let configuration = SamplingConfiguration(profile: profile, popoverVisible: !self.visiblePopovers.isEmpty)
                let suspended = self.systemAsleep || self.pauseState
                if self.needsGapReset {
                    self.needsGapReset = false
                    await collector.setSuspended(true)
                }
                await collector.configure(configuration)
                guard !Task.isCancelled else { break }
                await collector.setSuspended(suspended)
                guard !Task.isCancelled else { break }
                if self.monitoringStarted { await collector.configure(configuration) }
                else { await collector.start(configuration: configuration); self.monitoringStarted = true }
                if revision == self.lifecycleRevision { self.monitoringLifecycle = nil; return }
            }
            self?.monitoringLifecycle = nil
        }
    }

    @objc private func monitoringWillSleep() {
        systemAsleep = true; needsGapReset = true; synchronizeMonitoring()
    }
    @objc private func monitoringDidWake() {
        systemAsleep = false; needsGapReset = true; synchronizeMonitoring()
    }
    @objc private func monitoringPreferencesChanged() { synchronizeMonitoring() }
    @objc private func monitoringVisibilityChanged(_ notification: Notification) {
        guard let controller = notification.object as? NSViewController, let visible = notification.userInfo?["state"] as? Bool else { return }
        let id = ObjectIdentifier(controller)
        if visible { visiblePopovers.insert(id) } else { visiblePopovers.remove(id) }
        synchronizeMonitoring()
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
