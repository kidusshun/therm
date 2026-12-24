import AppKit
import SwiftUI

/// The app icon, drawn in code: a thermometer inside its own gauge. `swift run ThermGallery <appiconset folder> --icon` rewrites every size.
struct AppIcon: View {
    let size: CGFloat
    private var unit: CGFloat { size / 1_024 }
    /// Small sizes drop the shadow and use heavier strokes, so the shape survives at 16 points.
    private var small: Bool { size <= 64 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 186 * unit, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.19, green: 0.20, blue: 0.23), Color(red: 0.09, green: 0.09, blue: 0.11)], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(.white.opacity(0.09), lineWidth: 5 * unit)
            arc(to: 1).stroke(.white.opacity(0.14), style: stroke)
            arc(to: 0.7).stroke(AngularGradient(stops: [.init(color: Color(red: 1.0, green: 0.74, blue: 0.30), location: 0), .init(color: Color(red: 0.93, green: 0.29, blue: 0.12), location: 0.55)],
                                                center: .center, startAngle: .degrees(0), endAngle: .degrees(360)), style: stroke)
            thermometer
        }
        .frame(width: 824 * unit, height: 824 * unit)
        .compositingGroup()
        .shadow(color: .black.opacity(small ? 0 : 0.28), radius: 14 * unit, y: 10 * unit)
        .frame(width: size, height: size)
    }

    private var stroke: StrokeStyle { .init(lineWidth: (small ? 92 : 68) * unit, lineCap: .round) }

    private func arc(to fraction: CGFloat) -> some Shape {
        Circle().inset(by: 150 * unit).trim(from: 0, to: 0.75 * fraction).rotation(.degrees(135))
    }

    private var thermometer: some View {
        VStack(spacing: -34 * unit) {
            Capsule().fill(.white).frame(width: (small ? 84 : 66) * unit, height: 250 * unit)
            Circle().fill(.white).frame(width: (small ? 170 : 150) * unit, height: (small ? 170 : 150) * unit)
        }
        .offset(y: 6 * unit)
    }

    @MainActor static func write(to folder: URL) throws {
        let files: [(String, CGFloat)] = [
            ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128),
            ("icon_256x256 1", 256), ("icon_256x256", 256), ("icon_512x512 1", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1_024)
        ]
        for (name, size) in files {
            let renderer = ImageRenderer(content: AppIcon(size: size))
            renderer.scale = 1
            guard let image = renderer.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: folder.appending(path: "\(name).png"))
        }
    }
}
