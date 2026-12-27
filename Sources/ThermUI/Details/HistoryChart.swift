import Charts
import SwiftUI
import ThermMonitoring

/// How a series is measured and drawn. The scale is the same for every range, so switching ranges never exaggerates a change.
enum ChartScale: Equatable {
    case percent
    case temperature(TemperatureUnit, ClosedRange<Double>)
    case revolutions
    case rate

    func display(_ value: Double) -> Double {
        if case .temperature(let unit, _) = self { return Format.display(value, unit: unit) }
        return value
    }

    func text(_ value: Double?) -> String {
        switch self {
        case .percent: Format.percent(value)
        case .temperature(let unit, _): Format.temperature(value, unit: unit)
        case .revolutions: value.map { $0 < 1 ? "Off" : "\(Int($0).formatted()) rpm" } ?? Format.missing
        case .rate: Format.rate(value)
        }
    }

    /// Amounts are bars that grow from zero. Temperatures and fan speeds stay lines, because their distance from zero means little.
    var barred: Bool { self == .percent || self == .rate }

    /// Axis limits in the stored unit, stretched only when a reading would fall outside them.
    func limits(_ highest: Double?, _ lowest: Double?) -> ClosedRange<Double> {
        switch self {
        case .percent: return 0...100
        case .temperature(_, let usual):
            let low = min(usual.lowerBound, ((lowest ?? usual.lowerBound) / 10).rounded(.down) * 10)
            return low...max(usual.upperBound, ((highest ?? usual.upperBound) / 10).rounded(.up) * 10)
        case .revolutions: return 0...max(5_000, ((highest ?? 0) / 1_000).rounded(.up) * 1_000)
        case .rate:
            // 10 KB, 20 KB, 50 KB … 1 MB, 2 MB: round labels in the same units as the readings.
            let steps = [1.0, 2, 5, 10, 20, 50, 100, 200, 500]
            var index = steps.count + 3
            func value(_ index: Int) -> Double { steps[index % steps.count] * pow(1_024, Double(index / steps.count)) }
            while value(index) < (highest ?? 0) { index += 1 }
            let top = value(index)
            return 0...top
        }
    }
}

struct HistoryChart: View {
    let title: String
    let now: SummaryModel.Reading?
    let key: String
    let scale: ChartScale
    let color: Color
    let details: DetailsModel
    let tokens: StyleTokens
    var height: CGFloat = 170
    /// A second series that is part of the first, drawn on top of the rest in its own color.
    var part: (key: String, title: String, rest: String)?
    @State private var hovered: Date?

    private var data: ChartData? { details.charts[key] }
    private var focus: HistoryPoint? { hovered.flatMap { data?.point(near: $0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let data {
                if data.points.isEmpty { empty } else {
                    HistoryPlot(title: title, data: data, part: part.flatMap { details.charts[$0.key] }, pin: details.pin?.date, scale: scale, color: color, tokens: tokens,
                                hovered: $hovered, investigate: investigate)
                        .equatable()
                        .frame(height: height)
                }
            } else {
                RoundedRectangle(cornerRadius: tokens.corner).fill(tokens.panel).frame(height: height)
                    .accessibilityLabel("Loading history")
            }
            if scale.barred, data?.points.isEmpty == false {
                HStack(spacing: 18) {
                    Legend(color: color, title: part?.rest ?? "Average")
                    if let part { Legend(color: tokens.second, title: part.title) }
                    Legend(color: color.opacity(0.25), title: "Highest")
                }
                .font(.callout)
            }
        }
        .card(padding: 14)
    }

    // MARK: Numbers

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(focus.map { scale.text($0.average) } ?? now?.text ?? Format.missing)
                .font(.system(size: 30, weight: .semibold)).monospacedDigit().contentTransition(.identity)
            Text(caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 12)
            if let data, let peak = data.peak {
                HStack(spacing: 14) {
                    Text("Low \(scale.text(data.low))")
                    Text("Average \(scale.text(data.average))")
                    Button("Peak \(scale.text(peak.value)) at \(Self.time(peak.date))") { investigate(peak.date) }
                        .buttonStyle(QuietButton()).foregroundStyle(.primary)
                        .help("Show what was running at the peak")
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var caption: String {
        guard let focus else { return now?.note.map { "\(title): \($0.lowercased())" } ?? title }
        let spread = scale.text(focus.minimum) == scale.text(focus.maximum) ? "" : ", \(scale.text(focus.minimum)) to \(scale.text(focus.maximum))"
        return "at \(Self.time(focus.date))\(spread)"
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Text("Nothing recorded in this range")
            Text("The chart fills in while Therm is running.").foregroundStyle(.secondary).font(.callout)
        }
        .frame(maxWidth: .infinity, minHeight: height).background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func investigate(_ date: Date) { Task { await details.investigate(key, at: date) } }
}

/// The drawing alone, apart from the live number above it, so it is redrawn only when the history changes.
private struct HistoryPlot: View, @MainActor Equatable {
    let title: String
    let data: ChartData
    let part: ChartData?
    let pin: Date?
    let scale: ChartScale
    let color: Color
    let tokens: StyleTokens
    @Binding var hovered: Date?
    let investigate: (Date) -> Void

    private var focus: HistoryPoint? { hovered.flatMap(data.point) }

    static func == (a: Self, b: Self) -> Bool {
        a.data == b.data && a.part == b.part && a.pin == b.pin && a.hovered == b.hovered && a.title == b.title && a.scale == b.scale && a.color == b.color
            && a.tokens.background == b.tokens.background
    }

    var body: some View {
        let stored = scale.limits(data.points.map(\.maximum).max(), data.low)
        let limits = scale.display(stored.lowerBound)...scale.display(stored.upperBound)
        let ceiling = scale.display(stored.upperBound)
        return Chart {
            if scale.barred {
                let parts = Dictionary((part?.bars ?? []).map { ($0.start, $0.average) }, uniquingKeysWith: { first, _ in first })
                ForEach(data.bars) { bar in
                    let pad = bar.length * 0.12
                    let (from, to) = (max(data.domain.lowerBound, bar.start.addingTimeInterval(pad)), min(data.domain.upperBound, bar.end.addingTimeInterval(-pad)))
                    if from < to {
                        let above = min(bar.average, parts[bar.start] ?? 0)
                        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to), yStart: .value("Average", bar.average), yEnd: .value("Highest", min(ceiling, bar.maximum)))
                            .foregroundStyle(color.opacity(0.25))
                        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to), yStart: .value("Zero", 0), yEnd: .value(title, bar.average - above)).foregroundStyle(color)
                        if above > 0 {
                            RectangleMark(xStart: .value("From", from), xEnd: .value("To", to), yStart: .value(title, bar.average - above), yEnd: .value("Average", bar.average)).foregroundStyle(tokens.second)
                        }
                    }
                }
            }
            ForEach(Array((scale.barred ? [] : data.runs).enumerated()), id: \.offset) { index, run in
                if run.count == 1, let point = run.first {
                    PointMark(x: .value("Time", point.date), y: .value(title, scale.display(point.average))).foregroundStyle(color).symbolSize(16)
                } else {
                    ForEach(run) { point in
                        AreaMark(x: .value("Time", point.date), yStart: .value("Lowest", scale.display(point.minimum)),
                                 yEnd: .value("Highest", scale.display(point.maximum)), series: .value("Run", index))
                            .foregroundStyle(color.opacity(0.22))
                        LineMark(x: .value("Time", point.date), y: .value(title, scale.display(point.average)), series: .value("Run", index))
                            .foregroundStyle(color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            if let peak = data.peak, !scale.barred {
                PointMark(x: .value("Time", peak.date), y: .value("Peak", scale.display(peak.value)))
                    .symbol { Circle().fill(color).stroke(tokens.background ?? Color(nsColor: .windowBackgroundColor), lineWidth: 2).frame(width: 9, height: 9) }
            }
            if let pin, data.domain.contains(pin) {
                RuleMark(x: .value("Time", pin)).foregroundStyle(Color.primary.opacity(0.7)).lineStyle(.init(lineWidth: 1.5))
            }
            if let focus { RuleMark(x: .value("Time", focus.date)).foregroundStyle(Color.primary.opacity(0.3)).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: data.domain).chartYScale(domain: limits)
        .chartXAxis { timeAxis(data) }
        .chartYAxis {
            AxisMarks(values: [limits.lowerBound, (limits.lowerBound + limits.upperBound) / 2, limits.upperBound]) { mark in
                AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
                AxisValueLabel { Text(axisText(mark.as(Double.self) ?? 0)).monospacedDigit().frame(width: 62, alignment: .leading) }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { box in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let place) = phase { hovered = date(at: place, proxy, box) } else { hovered = nil }
                    }
                    .onTapGesture { place in
                        if let date = date(at: place, proxy, box), let point = data.point(near: date) { investigate(point.date) }
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) history")
        .accessibilityValue(spoken(data))
    }

    private func date(at place: CGPoint, _ proxy: ChartProxy, _ box: GeometryProxy) -> Date? {
        guard let plot = proxy.plotFrame.map({ box[$0] }), plot.contains(place) else { return nil }
        return proxy.value(atX: place.x - plot.minX, as: Date.self)
    }

    private func axisText(_ shown: Double) -> String {
        if case .temperature = scale { return "\(Int(shown.rounded()))°" }
        if case .revolutions = scale { return Int(shown).formatted() }
        return shown == 0 && scale == .rate ? "0" : scale.text(shown)
    }

    private func timeAxis(_ data: ChartData) -> some AxisContent {
        let spacing: TimeInterval = switch data.range {
        case .quarterHour: 300
        case .hour: 900
        case .sixHours: 3_600
        case .day: 14_400
        }
        return AxisMarks(values: Format.clockMarks(data.domain, every: spacing)) { mark in
            AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
            // A label starting this close to the end would be cut off.
            if let date = mark.as(Date.self), data.domain.upperBound.timeIntervalSince(date) > data.range.seconds / 16 {
                AxisValueLabel(format: spacing < 3_600 ? .dateTime.hour().minute() : .dateTime.hour())
            }
        }
    }

    private func spoken(_ data: ChartData) -> String {
        guard let peak = data.peak else { return "No history" }
        return "\(data.range.spoken): lowest \(scale.text(data.low)), average \(scale.text(data.average)), peak \(scale.text(peak.value)) at \(HistoryChart.time(peak.date))"
    }
}

extension HistoryRange {
    var title: String {
        switch self {
        case .quarterHour: "15 min"
        case .hour: "1 hour"
        case .sixHours: "6 hours"
        case .day: "24 hours"
        }
    }
    var spoken: String {
        switch self {
        case .quarterHour: "Last 15 minutes"
        case .hour: "Last hour"
        case .sixHours: "Last 6 hours"
        case .day: "Last 24 hours"
        }
    }
}
