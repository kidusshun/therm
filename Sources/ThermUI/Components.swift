import SwiftUI
import ThermMonitoring

struct Meter: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.1))
                Capsule().fill(color).frame(width: max(fraction > 0 ? height : 0, box.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A trend without axes, placed by time. Gaps in the data stay gaps in the line.
struct Sparkline: View {
    let points: [SummaryModel.TrendPoint]
    let color: Color

    var body: some View {
        Drawing(value: points) { pen, size in
            let present = points.compactMap(\.temperature)
            guard present.count > 1, let start = points.first?.date, let end = points.last?.date, end > start, var low = present.min(), var high = present.max() else { return }
            // At least ten degrees tall, so ordinary wobble doesn't fill the whole height.
            if high - low < 10 { let middle = (high + low) / 2; low = middle - 5; high = middle + 5 }
            let inset: CGFloat = 3
            let plot = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            pen.trend(points, in: plot, start...end, low...high, floor: size.height, color)
        }
        .accessibilityHidden(true)
    }
}

extension Pen {
    /// The line, broken at gaps, with a dot on the newest reading.
    func trend(_ points: [SummaryModel.TrendPoint], in plot: CGRect, _ time: ClosedRange<Date>, _ values: ClosedRange<Double>, floor: CGFloat, _ color: Color) {
        let span = time.upperBound.timeIntervalSince(time.lowerBound), height = values.upperBound - values.lowerBound
        var run: [CGPoint] = []
        for point in points where time.contains(point.date) {
            if let value = point.temperature {
                run.append(.init(x: plot.minX + plot.width * CGFloat(point.date.timeIntervalSince(time.lowerBound) / span), y: plot.maxY - plot.height * CGFloat((value - values.lowerBound) / height)))
            } else { trend(run, floor: floor, color); run = [] }
        }
        trend(run, floor: floor, color)
        if let last = run.last, points.last?.temperature != nil { dot(last, 2.5, color) }
    }
}

/// The state macOS reports. Always a symbol and a word; color only reinforces it.
struct ThermalBadge: View {
    let model: SummaryModel
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: model.thermalState.symbol).foregroundStyle(model.thermalState.color)
            Text(model.thermalText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("macOS thermal state")
        .accessibilityValue(model.thermalText)
    }
}

extension ThermalState? {
    var symbol: String {
        switch self {
        case .nominal: "checkmark.circle.fill"
        case .fair: "circle.bottomhalf.filled"
        case .serious: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.octagon.fill"
        case .unknown, nil: "questionmark.circle"
        }
    }
    var color: Color {
        switch self {
        case .nominal: .pair(0x0C8A3E, 0x34C46A)
        case .fair: .pair(0xB77900, 0xF0B429)
        case .serious: .pair(0xD9580F, 0xFF8A4C)
        case .critical: .pair(0xC92A2A, 0xFF6B6B)
        case .unknown, nil: .secondary
        }
    }
}

/// Text buttons for the two other windows.
struct FooterLinks: View {
    let actions: SummaryActions
    var body: some View {
        HStack {
            Button("Details") { actions.openDetail(.cpu) }.keyboardShortcut("d")
            Spacer()
            Button("Settings") { actions.openSettings() }.keyboardShortcut(",")
        }
        .buttonStyle(QuietButton())
    }
}

struct QuietButton: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.09 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
            .onHover { hovering = $0 }
            .padding(.horizontal, -7)
    }
}

/// A tile or row that opens a detail section, without changing how it looks at rest.
struct OpensDetail: ViewModifier {
    let section: DetailSection
    let actions: SummaryActions
    func body(content: Content) -> some View {
        Button { actions.openDetail(section) } label: { content.contentShape(.rect) }
            .buttonStyle(.plain)
            .help("Open \(section.title.lowercased() == "cpu" ? "CPU" : section.title.lowercased()) details")
    }
}

extension View {
    func opens(_ section: DetailSection, _ actions: SummaryActions) -> some View { modifier(OpensDetail(section: section, actions: actions)) }

    /// One spoken element: “Memory, 62 percent, 15 of 24 GB”.
    func spoken(_ label: String, _ value: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue(value)
    }
}

let coreShareHelp = "100% means one CPU core is fully busy, so an app can pass 100%."

/// Active incidents appear whether or not notifications are allowed.
struct IncidentLines: View {
    let model: SummaryModel
    let actions: SummaryActions
    var body: some View {
        if !model.activeIncidents.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(model.activeIncidents, id: \.self) { text in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "bell.badge.fill").foregroundStyle(ThermalState?.some(.serious).color)
                        Text(text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
            .font(.callout.weight(.medium))
            .opens(.incidents, actions)
        }
    }
}
