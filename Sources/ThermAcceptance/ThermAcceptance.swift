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

    /// The window as macOS draws it, with its arrow, corners and clipping. An app may always photograph its own windows.
    func capture(_ window: NSWindow?, _ name: String) throws {
        typealias Photograph = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // Swift hides this function in favor of ScreenCaptureKit, which asks for permission to record the whole screen.
        guard let window, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Photograph.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 | 1 << 3)?.takeRetainedValue(), image.width > 1 else {
            return check(false, "\(name) has a window to capture")
        }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output.appending(path: "\(name).png"))
    }

    /// The panel must fill exactly the part of the popover that can be seen. The window is larger than that, so its size alone proves nothing.
    func checkPlacement(_ name: String) {
        guard let view = controller.popover.contentViewController?.view, let window = view.window, let outline = Self.outline(of: window) else {
            return check(false, "\(name) has a visible outline to measure")
        }
        let panel = view.convert(view.bounds, to: nil), wanted = controller.popover.contentSize
        // The arrow sticks out at the top, so only the other three edges have to meet.
        let gaps = [panel.minX - outline.minX, outline.maxX - panel.maxX, panel.minY - outline.minY]
        check(gaps.allSatisfy { abs($0) < 1 } && abs(panel.width - wanted.width) < 1 && panel.width == 330,
              "\(name) meets the popover's edges (\(gaps.map { Int($0) }), panel \(Int(panel.width))×\(Int(panel.height)), visible \(Int(outline.width))×\(Int(outline.height)))")
    }

    /// The shape macOS cuts the popover to. There is no public way to ask, and this tool is not part of the app.
    static func outline(of window: NSWindow) -> CGRect? {
        let selector = NSSelectorFromString("_copyFrameMaskPathInRect:")
        guard let frame = window.contentView?.superview, frame.responds(to: selector), let method = class_getInstanceMethod(type(of: frame), selector) else { return nil }
        typealias Copy = @convention(c) (AnyObject, Selector, CGRect) -> Unmanaged<CGPath>?
        return unsafeBitCast(method_getImplementation(method), to: Copy.self)(frame, selector, frame.bounds)?.takeRetainedValue().boundingBoxOfPath
    }

    func run() async throws {
        if CommandLine.arguments.contains("--providers") { return try await measureProviders() }
        if CommandLine.arguments.contains("--redraws") { return try await measureRedraws() }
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
        if CommandLine.arguments.contains("--panel") { return try await checkPanel() }
        try await checkMenuBar()
        try await checkPanel()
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

    private func checkPanel() async throws {
        controller.showSummary()
        try await wait(2)
        check(controller.model.summary?.batteryHistory != nil, "the panel has battery history")
        check(controller.model.summary?.coreKinds.count == controller.model.summary?.cores.count, "every core has a known kind")
        for card in [nil] + SummaryCard.allCases.filter({ $0 != .apps }) {
            let name = card.map { "\($0.rawValue) graph" } ?? "plain summary"
            controller.model.openCard = card
            try await wait(1.2)
            let window = controller.popover.contentViewController?.view.window
            checkPlacement(name)
            if let frame = window?.frame, let screen = window?.screen?.visibleFrame {
                let fits = frame.height <= screen.height && frame.minX >= screen.minX && frame.maxX <= screen.maxX
                check(fits, "\(name) fits the screen (\(Int(frame.width))×\(Int(frame.height)))")
            }
            try capture(window, "live-panel-\(card?.rawValue ?? "summary")")
        }
        controller.popover.performClose(nil)
        try await wait(1)
        check(controller.model.openCard == nil, "the panel opens on the plain summary next time")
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
