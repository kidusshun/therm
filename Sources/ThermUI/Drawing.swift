import AppKit
import SwiftUI

/// A small Core Graphics drawing that is redrawn only when `value` changes. SwiftUI's `Canvas` looks the same,
/// but loads the Metal renderer, which holds about 80 MB for as long as the drawing is on screen.
struct Drawing<Value: Equatable>: NSViewRepresentable {
    let value: Value
    let draw: @MainActor (Pen, CGSize) -> Void

    func makeNSView(context: Context) -> Surface { Surface(value: value, draw: draw) }

    func updateNSView(_ view: Surface, context: Context) {
        guard view.value != value else { return }
        (view.value, view.draw) = (value, draw)
        view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Surface, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }

    final class Surface: NSView {
        var value: Value
        var draw: @MainActor (Pen, CGSize) -> Void
        init(value: Value, draw: @escaping @MainActor (Pen, CGSize) -> Void) {
            (self.value, self.draw) = (value, draw)
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
        override func setFrameSize(_ size: NSSize) {
            if size != frame.size { needsDisplay = true }
            super.setFrameSize(size)
        }
        override func draw(_ dirtyRect: NSRect) {
            if let context = NSGraphicsContext.current?.cgContext { draw(Pen(context: context), bounds.size) }
        }
    }
}

/// Colors resolve in the appearance of the view being drawn.
@MainActor struct Pen {
    let context: CGContext

    func fill(_ rect: CGRect, _ color: Color, corner: CGFloat = 0) {
        context.setFillColor(NSColor(color).cgColor)
        if corner > 0 { context.addPath(Path(roundedRect: rect, cornerRadius: corner).cgPath); context.fillPath() } else { context.fill(rect) }
    }

    func dot(_ center: CGPoint, _ radius: CGFloat, _ color: Color) {
        context.setFillColor(NSColor(color).cgColor)
        context.fillEllipse(in: .init(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A line with a soft fill down to `floor`.
    func trend(_ points: [CGPoint], floor: CGFloat, _ color: Color) {
        guard let first = points.first, let last = points.last, points.count > 1 else { return }
        context.addLines(between: points + [.init(x: last.x, y: floor), .init(x: first.x, y: floor)])
        context.setFillColor(NSColor(color.opacity(0.13)).cgColor)
        context.fillPath()
        context.addLines(between: points)
        context.setStrokeColor(NSColor(color).cgColor)
        context.setLineWidth(1.75); context.setLineCap(.round); context.setLineJoin(.round)
        context.strokePath()
    }

    /// Part of a circle, from the top and clockwise, in turns.
    func arc(_ center: CGPoint, _ radius: CGFloat, from: Double, to: Double, width: CGFloat, _ color: Color) {
        context.addArc(center: center, radius: radius, startAngle: (from - 0.25) * 2 * .pi, endAngle: (to - 0.25) * 2 * .pi, clockwise: false)
        context.setStrokeColor(NSColor(color).cgColor)
        context.setLineWidth(width); context.setLineCap(.butt)
        context.strokePath()
    }

    func text(_ string: String, size: CGFloat = NSFont.preferredFont(forTextStyle: .caption1).pointSize) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
    }
}
