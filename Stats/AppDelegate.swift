//
//  AppDelegate.swift
//  Therm
//
//  Based on Stats by Serhiy Mytrovtsiy, under the MIT license.
//

import Cocoa
import ThermUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = ThermController(model: AppModel(access: .live))

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        suppressStatusBarTilingConstraintUpdates()
        NSApp.mainMenu = controller.makeMainMenu()
        controller.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await controller.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.showSummary()
        return false
    }

    // Workaround from Stats for WindowServer "Invalid window" log spam on macOS 26 and later (exelban/stats #3212, #2829).
    // A status bar window can never be tiled, so its tiling-constraint sync is never needed.
    private func suppressStatusBarTilingConstraintUpdates() {
        guard #available(macOS 26.0, *) else { return }
        let selector = NSSelectorFromString("_needsTilingConstraintUpdate")
        guard let cls = NSClassFromString("NSStatusBarWindow"),
              let method = class_getInstanceMethod(cls, selector) else { return }
        let block: @convention(block) (AnyObject) -> Bool = { _ in false }
        class_addMethod(cls, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
    }
}
