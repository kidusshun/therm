import AppKit
import SwiftUI
@testable import ThermMonitoring
@testable import ThermUI

/// Native checks that need no screen-recording or automation permission: this process only inspects its own windows.
/// Without `--focus`, the panel neither takes focus nor closes when another app has it, so the Mac stays usable meanwhile.
@main @MainActor final class ThermAcceptance: NSObject, NSApplicationDelegate {
    static let suite = "com.kidusshun.Therm.acceptance"
    let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? "build/acceptance/run")
    let focus = CommandLine.arguments.contains("--focus")
    var failures = 0
    lazy var defaults = UserDefaults(suiteName: Self.suite)!
    lazy var historyFile = output.appending(path: "history-\(UUID().uuidString).sqlite")
    lazy var controller = ThermController(model: AppModel(defaults: defaults, historyURL: historyFile))

    static func main() {
        let app = NSApplication.shared
        let delegate = ThermAcceptance()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await run() } catch { failures += 1; print("FAIL: \(error)") }
            await controller.stop()
            defaults.removePersistentDomain(forName: Self.suite)
            print(failures == 0 ? "All native checks passed." : "\(failures) native checks failed.")
            exit(failures == 0 ? 0 : 1)
        }
    }

    func check(_ condition: Bool, _ name: String) {
        print("\(condition ? "PASS" : "FAIL"): \(name)")
        if !condition { failures += 1 }
    }

    func wait(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    func capture(_ window: NSWindow?, _ name: String) throws {
        guard let view = window?.contentView, view.bounds.width > 0, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return check(false, "\(name) has a window to capture")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: output.appending(path: "\(name).png"))
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // `--history=file` starts from a copy of an existing history, to check upgrades against real data.
        if let option = CommandLine.arguments.first(where: { $0.hasPrefix("--history=") }) {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: String(option.dropFirst(10))), to: historyFile)
        }
        controller.takesFocus = focus
        controller.model.welcomed = true
        controller.start()
        if !focus { controller.popover.behavior = .applicationDefined }
        try await wait(4)
        if CommandLine.arguments.contains("--measure") { return try await measure() }
        try await checkMenuBar()
        try await checkStyles()
        try await checkHistory()
        try await checkWindows()
    }

    private func checkMenuBar() async throws {
        guard let button = controller.statusItem.button else { return check(false, "menu-bar item exists") }
        print("Menu bar: \(controller.model.menuBar().text) (\(controller.model.menuBar().spoken))")
        check(controller.statusItem.isVisible && button.window != nil, "one menu-bar item is on screen")
        check(button.image != nil && !controller.model.menuBar().text.isEmpty, "menu bar shows named readings")
        if let image = button.image, let data = image.tiffRepresentation, let picture = NSBitmapImageRep(data: data) {
            try picture.representation(using: .png, properties: [:])?.write(to: output.appending(path: "live-menu-bar.png"))
        }
        check(!controller.model.visible, "sampling starts at the closed-panel rate")

        for cycle in 1...3 {
            button.performClick(nil)
            try await wait(2.5)
            check(controller.popover.isShown, "click \(cycle) opens the panel")
            check(controller.model.summary != nil, "panel \(cycle) has current data")
            let first = controller.model.snapshot.cpu.sampledAt.uptime
            try await wait(2)
            check(controller.model.snapshot.cpu.sampledAt.uptime > first, "panel \(cycle) keeps updating")
            let window = controller.popover.contentViewController?.view.window
            if focus { check(window?.isKeyWindow == true, "panel \(cycle) takes keyboard focus") }
            if let window, let anchor = button.window {
                let below = window.frame.maxY <= anchor.frame.maxY + 8
                check(abs(window.frame.midX - anchor.frame.midX) < 260 && below, "panel \(cycle) sits under its menu-bar item")
            }
            button.performClick(nil)
            try await wait(1)
            check(!controller.popover.isShown && !controller.model.visible, "click \(cycle) closes the panel")
            check(controller.model.summary == nil, "closed panel \(cycle) keeps no drawing state")
        }
    }

    private func checkStyles() async throws {
        controller.showSummary()
        try await wait(2)
        check(controller.model.summary?.batteryHistory != nil, "the panel has battery history")
        check(controller.model.summary?.coreKinds.count == controller.model.summary?.cores.count, "every core has a known kind")
        for style in InterfaceStyle.allCases {
            controller.model.style = style
            try await wait(1.2)
            let window = controller.popover.contentViewController?.view.window
            if let frame = window?.frame, let screen = window?.screen?.visibleFrame {
                let fits = frame.height <= screen.height && frame.minX >= screen.minX && frame.maxX <= screen.maxX
                check(fits, "\(style.title) fits the screen (\(Int(frame.width))×\(Int(frame.height)))")
            }
            try capture(window, "live-\(style.rawValue)")
        }
        controller.popover.performClose(nil)
        try await wait(1)
    }

    private func checkHistory() async throws {
        let recorder = controller.model.history
        await recorder.flush()
        let stored = try await recorder.store.points(HistoryMetric.cpuTemperature.key, range: .quarterHour)
        check(stored.count >= 3, "history stored \(stored.count) temperature buckets")
        check(try await recorder.store.moment(at: Date().addingTimeInterval(-10))?.apps.count == 5, "history stored the five busiest apps")
        check(controller.model.historyProblem == nil, "history opened cleanly")
    }
}
