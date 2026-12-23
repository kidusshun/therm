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

/// A trend without axes. Gaps in the data stay gaps in the line.
struct Sparkline: View {
    let values: [Double?]
    let color: Color
    var fill = true
    var minimumSpan: Double = 10

    var body: some View {
        Canvas { context, size in
            let present = values.compactMap { $0 }
            guard present.count > 1, var low = present.min(), var high = present.max() else { return }
            if high - low < minimumSpan { let middle = (high + low) / 2; low = middle - minimumSpan / 2; high = middle + minimumSpan / 2 }
            let inset: CGFloat = 3
            let step = (size.width - inset * 2) / CGFloat(max(1, values.count - 1))
            func point(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(x: inset + CGFloat(index) * step,
                        y: size.height - inset - CGFloat((value - low) / (high - low)) * (size.height - inset * 2))
            }
            var runs: [[CGPoint]] = [[]]
            for (index, value) in values.enumerated() {
                if let value { runs[runs.count - 1].append(point(index, value)) } else if !runs[runs.count - 1].isEmpty { runs.append([]) }
            }
            for run in runs where run.count > 1 {
                var line = Path(); line.addLines(run)
                if fill {
                    var area = line
                    area.addLine(to: CGPoint(x: run[run.count - 1].x, y: size.height))
                    area.addLine(to: CGPoint(x: run[0].x, y: size.height)); area.closeSubpath()
                    context.fill(area, with: .color(color.opacity(0.12)))
                }
                context.stroke(line, with: .color(color), style: .init(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
            if let index = values.indices.last, let value = values[index] {
                let end = point(index, value)
                context.fill(Path(ellipseIn: CGRect(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5)), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The state macOS reports. Always a symbol and a word; color only reinforces it.
struct ThermalBadge: View {
    let model: SummaryModel
    var prefix = "macOS thermal state: "
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: model.thermalState.symbol).foregroundStyle(model.thermalState.color)
            Text(prefix.isEmpty ? model.thermalText : prefix + model.thermalText.lowercased())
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

/// Text buttons for the two destinations every style must reach.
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

/// Active incidents appear in every style, whether or not notifications are allowed.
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
