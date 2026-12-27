import SwiftUI
import ThermMonitoring

extension EnvironmentValues {
    @Entry var tokens = InterfaceStyle.standard.tokens
}

/// The bordered surface that every group sits on.
struct CardSurface: ViewModifier {
    @Environment(\.tokens) private var tokens
    var padding: CGFloat
    func body(content: Content) -> some View {
        content.padding(padding)
            .background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
            .overlay { RoundedRectangle(cornerRadius: tokens.corner).strokeBorder(tokens.hairline, lineWidth: 1).allowsHitTesting(false) }
    }
}

extension View {
    func card(padding: CGFloat = 11) -> some View { modifier(CardSurface(padding: padding)) }
}

/// A card's name in the accent color, with one short reading opposite.
struct CardTitle: View {
    @Environment(\.tokens) private var tokens
    let title: String
    var value: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).fontWeight(.medium).foregroundStyle(tokens.load).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let value { Text(value).monospacedDigit().lineLimit(1) }
        }
    }
}

/// A colored dot, a name and its value.
struct Legend: View {
    let color: Color
    let title: String
    var value: String?
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            if let value {
                Spacer(minLength: 4)
                Text(value).monospacedDigit().lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Rings

struct RingPart: Equatable { let fraction: Double; let color: Color }

/// A gauge made of one or more parts, starting at the top.
struct Ring<Center: View>: View {
    @Environment(\.tokens) private var tokens
    let parts: [RingPart]
    var size: CGFloat = 78
    var width: CGFloat = 6
    @ViewBuilder let center: Center

    var body: some View {
        ZStack {
            Canvas { context, box in
                let radius = min(box.width, box.height) / 2 - width / 2, middle = CGPoint(x: box.width / 2, y: box.height / 2)
                func arc(_ from: Double, _ to: Double) -> Path {
                    Path { $0.addArc(center: middle, radius: radius, startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90), clockwise: false) }
                }
                context.stroke(arc(0, 1), with: .color(.primary.opacity(0.13)), lineWidth: width)
                var start = 0.0
                for part in parts where part.fraction > 0 {
                    let end = min(1, start + part.fraction)
                    context.stroke(arc(start, end), with: .color(part.color), lineWidth: width)
                    start = end
                }
            }
            .accessibilityHidden(true)
            center
        }
        .frame(width: size, height: size)
    }
}

/// A large reading over its name, sized to sit inside a ring.
struct RingLabel: View {
    let value: String
    let name: String
    var size: CGFloat = 21
    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: size, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 8)
    }
}

/// One small ring per core, efficiency cores in the second color.
struct CoreRings: View {
    @Environment(\.tokens) private var tokens
    let cores: [Double]
    let kinds: [CoreKind]
    var size: CGFloat = 17

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 0) {
                ForEach(Array(cores.enumerated()), id: \.offset) { index, load in
                    Ring(parts: [.init(fraction: load / 100, color: color(index))], size: size, width: size > 24 ? 4 : 3) { EmptyView() }
                        .help("Core \(index + 1): \(Format.percent(load))")
                    if index < cores.count - 1 { Spacer(minLength: 2) }
                }
            }
            if !kinds.isEmpty {
                HStack(spacing: 18) {
                    ForEach([CoreKind.efficiency, .performance], id: \.self) { kind in
                        Legend(color: kind == .efficiency ? tokens.second : tokens.load, title: kind == .efficiency ? "Efficiency" : "Performance",
                               value: Format.percent(average(kind)))
                    }
                }
            }
        }
        .spoken("Load per core", cores.enumerated().map { "core \($0.offset + 1), \(Format.percent($0.element))" }.joined(separator: "; "))
    }

    private func color(_ index: Int) -> Color { kinds.indices.contains(index) && kinds[index] == .efficiency ? tokens.second : tokens.load }
    private func average(_ kind: CoreKind) -> Double? {
        let loads = zip(cores, kinds).filter { $0.1 == kind }.map(\.0)
        return loads.isEmpty ? nil : loads.reduce(0, +) / Double(loads.count)
    }
}

// MARK: Bars

/// Bars stacked upward from a baseline and, optionally, one series mirrored below it. Each half has its own scale, named by the labels around it.
struct BarStrip: View {
    struct Column: Equatable { var up: [Double?]; var down: Double? }
    let columns: [Column]
    let colors: [Color]
    var downColor = Color.clear
    var top: Double
    var bottom: Double?
    @Binding var hovered: Int?

    var body: some View {
        GeometryReader { box in
            Canvas { context, size in
                guard !columns.isEmpty else { return }
                let step = size.width / CGFloat(columns.count), gap = min(1.5, step * 0.3)
                let base = bottom == nil ? size.height : size.height / 2
                for (index, column) in columns.enumerated() {
                    let x = CGFloat(index) * step + gap / 2, width = step - gap
                    let strength = hovered == nil || hovered == index ? 1 : 0.45
                    var y = base
                    for (value, color) in zip(column.up, colors) {
                        guard let value else { continue }
                        let height = max(value > 0 ? 1 : 0, CGFloat(min(1, value / max(top, .leastNonzeroMagnitude))) * base)
                        context.fill(Path(CGRect(x: x, y: max(0, y - height), width: width, height: min(y, height))), with: .color(color.opacity(strength)))
                        y -= height
                    }
                    if let value = column.down, let bottom {
                        let height = max(1, CGFloat(min(1, value / max(bottom, .leastNonzeroMagnitude))) * (size.height - base))
                        context.fill(Path(CGRect(x: x, y: base, width: width, height: height)), with: .color(downColor.opacity(strength)))
                    }
                }
                context.fill(Path(CGRect(x: 0, y: base - (bottom == nil ? 1 : 0.5), width: size.width, height: 1)), with: .color(.primary.opacity(0.13)))
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                guard case .active(let place) = phase, !columns.isEmpty else { hovered = nil; return }
                hovered = min(columns.count - 1, max(0, Int(place.x / max(1, box.size.width) * CGFloat(columns.count))))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Readings arrive every second, but a finished bar never changes.
extension BarStrip: @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.columns == b.columns && a.top == b.top && a.bottom == b.bottom && a.hovered == b.hovered && a.colors == b.colors && a.downColor == b.downColor
    }
}

// MARK: Battery

/// Charge over time: one color while on battery, another while connected, and a strip below for the time spent connected.
struct BatteryBars: View {
    @Environment(\.tokens) private var tokens
    let history: BatteryHistory
    var height: CGFloat = 46
    var scale = false
    @Binding var hovered: BatteryHistory.Slot?
    var choose: (BatteryHistory.Slot) -> Void = { _ in }
    private static let strip: CGFloat = 12, labels: CGFloat = 16

    var body: some View {
        let lead: CGFloat = scale ? 40 : 0
        GeometryReader { box in
            Canvas { context, size in draw(context, size, lead) }
                .contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let place) = phase { hovered = slot(at: place.x - lead, width: box.size.width - lead) } else { hovered = nil }
                }
                .modifier(OptionalTap(enabled: scale) { place in
                    if let slot = slot(at: place.x - lead, width: box.size.width - lead), slot.charge != nil { choose(slot) }
                })
        }
        .frame(height: height + Self.strip + Self.labels)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery history")
        .accessibilityValue(spoken)
    }

    private func slot(at x: CGFloat, width: CGFloat) -> BatteryHistory.Slot? {
        guard x >= 0, width > 0 else { return nil }
        return history.slots[min(history.slots.count - 1, Int(x / width * CGFloat(history.slots.count)))]
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ lead: CGFloat) {
        let width = size.width - lead, step = width / CGFloat(history.slots.count), gap = min(1.5, step * 0.3)
        let domain = history.domain, span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        func x(_ date: Date) -> CGFloat { lead + CGFloat(date.timeIntervalSince(domain.lowerBound) / span) * width }

        for level in scale ? [0.0, 50, 100] : [0, 100] {
            let y = height - CGFloat(level / 100) * (height - 1) - 0.5
            context.fill(Path(CGRect(x: lead, y: y, width: width, height: 1)), with: .color(tokens.hairline))
            if scale {
                context.draw(Text(Format.percent(level)).font(.caption).foregroundStyle(.secondary), at: .init(x: 0, y: max(6, min(height - 6, y))), anchor: .leading)
            }
        }
        for (index, slot) in history.slots.enumerated() {
            guard let charge = slot.charge else { continue }
            let color = slot.onPower.map { $0 ? tokens.load : tokens.second } ?? .gray
            let tall = max(1, CGFloat(charge / 100) * height)
            let bar = CGRect(x: lead + CGFloat(index) * step + gap / 2, y: height - tall, width: step - gap, height: tall)
            context.fill(Path(roundedRect: bar, cornerRadius: min(1, bar.width / 3)), with: .color(color.opacity(hovered == nil || hovered == slot ? 1 : 0.45)))
        }
        for stretch in history.connected {
            let from = max(lead, x(stretch.lowerBound)), to = min(size.width, x(stretch.upperBound))
            guard to > from else { continue }
            let bar = CGRect(x: from, y: height + 4, width: max(2, to - from), height: 7)
            context.fill(Path(roundedRect: bar, cornerRadius: min(2, bar.width / 2)), with: .color(tokens.load))
            if bar.width > 16 {
                let bolt = context.resolve(Text(Image(systemName: "bolt.fill")).font(.system(size: 9, weight: .bold)))
                let middle = CGPoint(x: bar.midX, y: bar.midY)
                context.draw(context.resolve(Text(Image(systemName: "bolt.fill")).font(.system(size: 13, weight: .black)).foregroundStyle(tokens.panel)), at: middle)
                context.draw(bolt, at: middle)
            }
        }
        for mark in Self.marks(history, wide: scale) {
            let place = x(mark.date), text = context.resolve(Text(mark.text).font(.caption).foregroundStyle(.secondary))
            let half = text.measure(in: size).width / 2
            guard place - half >= lead, place + half <= size.width else { continue }
            context.draw(text, at: .init(x: place, y: height + Self.strip + Self.labels / 2 + 1))
        }
    }

    static func marks(_ history: BatteryHistory, wide: Bool, calendar: Calendar = .current) -> [(date: Date, text: String)] {
        let domain = history.domain
        switch history.range {
        case .day:
            return Format.clockMarks(domain, every: wide ? 10_800 : 21_600, calendar: calendar).map { ($0, $0.formatted(.dateTime.hour())) }
        case .week, .month:
            // Calendar days, because a day can last 23 or 25 hours.
            var marks: [(Date, String)] = [], day = calendar.startOfDay(for: domain.lowerBound)
            while day <= domain.upperBound {
                if day >= domain.lowerBound { marks.append((day, day.formatted(history.range == .week ? .dateTime.weekday() : .dateTime.month().day()))) }
                guard let next = calendar.date(byAdding: .day, value: history.range == .week ? 1 : 5, to: day) else { break }
                day = next
            }
            return marks
        }
    }

    /// “76% on battery at 2:20 PM”.
    static func describe(_ slot: BatteryHistory.Slot, _ range: BatteryRange) -> String {
        guard let charge = slot.charge else { return "Nothing recorded \(moment(slot, range))" }
        let source = slot.onPower.map { $0 ? " on power" : " on battery" } ?? ""
        return "\(Format.percent(charge))\(source) \(moment(slot, range))"
    }

    private static func moment(_ slot: BatteryHistory.Slot, _ range: BatteryRange) -> String {
        range == .day ? "at \(slot.start.formatted(date: .omitted, time: .shortened))"
            : "on \(slot.start.formatted(.dateTime.weekday().month().day().hour()))"
    }

    private var spoken: String {
        let charges = history.slots.compactMap(\.charge)
        guard let low = charges.min(), let high = charges.max() else { return "No history yet" }
        return "\(history.range.spoken): between \(Format.percent(low)) and \(Format.percent(high)), \(Format.duration(history.secondsOnBattery)) on battery"
    }
}

extension BatteryBars: @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool { a.history == b.history && a.hovered == b.hovered && a.height == b.height && a.scale == b.scale }
}

private struct OptionalTap: ViewModifier {
    let enabled: Bool
    let action: (CGPoint) -> Void
    func body(content: Content) -> some View {
        // Inside the panel the whole card is a button; a second gesture would swallow its clicks.
        if enabled { content.onTapGesture(perform: action) } else { content }
    }
}

extension BatteryRange {
    var title: String {
        switch self {
        case .day: "24 hours"
        case .week: "7 days"
        case .month: "30 days"
        }
    }
    var spoken: String { "Last \(title)" }
}
