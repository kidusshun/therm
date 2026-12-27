import AppKit
import SwiftUI
import ThermMonitoring
import UniformTypeIdentifiers

/// Icons for the apps in a list. Looked up from the running process, kept in memory only.
@MainActor final class AppIcons {
    static let shared = AppIcons()
    /// Replaced by the gallery, whose apps aren't running.
    var bundle: (Int32) -> String? = NativeProcessAccess.appBundle
    private var byProcess: [String: NSImage] = [:]
    /// Lets a past moment, which stores names only, show an icon seen earlier.
    private var byName: [String: NSImage] = [:]
    private let plain = NSWorkspace.shared.icon(for: .unixExecutable)

    func icon(_ process: SummaryModel.Process) -> NSImage {
        if let known = byProcess[process.id] { return known }
        if byProcess.count > 200 { byProcess = [:] }
        let found = bundle(process.pid).map { NSWorkspace.shared.icon(forFile: $0) }
        byProcess[process.id] = found ?? plain
        if let found { byName[process.name] = found }
        return found ?? plain
    }

    func icon(named name: String) -> NSImage { byName[name] ?? plain }
}

struct AppIcon: View {
    let image: NSImage
    var body: some View { Image(nsImage: image).resizable().interpolation(.high).frame(width: 16, height: 16).accessibilityHidden(true) }
}
