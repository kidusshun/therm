import AppKit

/// Readings with their names above them, drawn as a template so macOS colors them to suit the menu bar.
enum MenuBarImage {
    @MainActor static func draw(_ items: [AppModel.MenuBarItem]) -> NSImage {
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8, weight: .medium), .foregroundColor: NSColor.black]
        let value: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.black]
        let columns = items.map { item in
            let texts = (NSAttributedString(string: item.label, attributes: label), NSAttributedString(string: item.text, attributes: value))
            // Room for two digits, so the item keeps its width, and macOS its layout, through ordinary changes.
            return (texts, width: ceil(max(texts.0.size().width, texts.1.size().width, NSAttributedString(string: "88%", attributes: value).size().width)))
        }
        let gap: CGFloat = 8, height: CGFloat = 22
        let size = NSSize(width: columns.map(\.width).reduce(0, +) + gap * CGFloat(max(0, columns.count - 1)), height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for (texts, width) in columns {
                texts.0.draw(at: .init(x: x + (width - texts.0.size().width) / 2, y: 12))
                texts.1.draw(at: .init(x: x + (width - texts.1.size().width) / 2, y: 0))
                x += width + gap
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
