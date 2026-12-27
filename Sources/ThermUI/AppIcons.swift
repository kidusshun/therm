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
    /// Helpers of one app share its icon.
    private var byBundle: [String: NSImage] = [:]
    /// Lets a past moment, which stores names only, show an icon seen earlier.
    private var byName: [String: NSImage] = [:]
    private let plain = AppIcons.small(NSWorkspace.shared.icon(for: .unixExecutable))

    func icon(_ process: SummaryModel.Process) -> NSImage {
        if let known = byProcess[process.id] { return known }
        if byProcess.count > 200 { byProcess = [:] }
        let found = bundle(process.pid).map { path in
            if let known = byBundle[path] { return known }
            let icon = Self.small(NSWorkspace.shared.icon(forFile: path))
            byBundle[path] = icon
            return icon
        }
        byProcess[process.id] = found ?? plain
        if let found { byName[process.name] = found }
        return found ?? plain
    }

    /// Drawn once at the size it is shown. The original holds pictures up to a thousand pixels wide.
    private static func small(_ icon: NSImage) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return icon }
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        icon.draw(in: .init(origin: .zero, size: size))
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    func icon(named name: String) -> NSImage { byName[name] ?? plain }
}

struct AppIcon: View {
    let image: NSImage
    var body: some View { Image(nsImage: image).frame(width: 16, height: 16).accessibilityHidden(true) }
}
