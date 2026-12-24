import Charts
import SwiftUI
import ThermMonitoring

/// The last fifteen minutes lead. Two aligned charts, never two scales on one.
struct TimelineSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    @State private var selected: Date?
    private let tokens = InterfaceStyle.timeline.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.explanation).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                ThermalBadge(model: model).font(.callout).foregroundStyle(.secondary)
            }
            IncidentLines(model: model, actions: actions)
            TrendChart(title: "CPU hottest zone", now: model.cpuTemperature, peak: model.peakTemperature, value: \.temperature,
                       color: tokens.temperature, height: 116, range: temperatureRange, section: .sensors,
                       trend: model.trend, actions: actions, selected: $selected)
            TrendChart(title: "CPU load", now: model.cpuLoad, peak: model.peakLoad, value: \.load,
                       color: tokens.load, height: 62, range: 0...100, section: .cpu,
                       trend: model.trend, actions: actions, selected: $selected)
            Divider()
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    if let note = model.processNote { Text(note).foregroundStyle(.secondary) }
                    ForEach(model.processes) { process in
                        HStack(spacing: 8) {
                            Text(process.text).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                            Text(process.name).lineLimit(1).truncationMode(.middle)
                        }
                        .spoken(process.name, process.text)
                    }
                }
                .help(coreShareHelp)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    fact("Memory", model.memory, .memory)
                    fact("Battery", model.battery, .battery)
                    fact("GPU", model.gpuTemperature, .sensors)
                    fact("Down", model.networkDown, .network)
                    fact("Disk free", model.diskFree, .disk)
                }
                .frame(width: 150)
            }
            FooterLinks(actions: actions).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 410)
    }

    private var temperatureRange: ClosedRange<Double> {
        let values = model.trend.compactMap(\.temperature)
        guard let low = values.min(), let high = values.max() else { return 30...100 }
        let floor = (low / 10).rounded(.down) * 10
        return floor...max((high / 10).rounded(.up) * 10, floor + 20)
    }

    private func fact(_ title: String, _ reading: SummaryModel.Reading, _ section: DetailSection) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(reading.text).monospacedDigit() }
            .spoken(title, reading.spoken).opens(section, actions)
    }
}

/// One series over the trend window. Both charts share a selection, so hovering reads the same moment in each.
private struct TrendChart: View {
    let title: String
    let now, peak: SummaryModel.Reading
    let value: KeyPath<SummaryModel.TrendPoint, Double?>
    let color: Color
    let height: CGFloat
    let range: ClosedRange<Double>
    let section: DetailSection
    let trend: [SummaryModel.TrendPoint]
    let actions: SummaryActions
    @Binding var selected: Date?
    private let tokens = InterfaceStyle.timeline.tokens

    private var isTemperature: Bool { section == .sensors }
    private var domain: ClosedRange<Date> {
        let end = trend.last?.date ?? Date()
        return end.addingTimeInterval(-RecentHistory.span)...end
    }
    private var point: SummaryModel.TrendPoint? {
        guard let selected else { return nil }
        return trend.filter { $0[keyPath: value] != nil }
            .min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }
    private var hovered: String? {
        point?[keyPath: value].map { isTemperature ? "\(Int($0.rounded()))°" : Format.percent($0) }
    }
    private var note: String {
        if let point { return point.date.formatted(date: .omitted, time: .shortened) }
        return now.note ?? (peak.isAvailable ? "Peak \(peak.text)" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(hovered ?? now.text).font(.system(size: isTemperature ? 34 : 22, weight: .semibold)).monospacedDigit()
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(note).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .spoken(title, "\(now.spoken), peak \(peak.spoken)")
            .opens(section, actions)
            if trend.compactMap({ $0[keyPath: value] }).count < 2 {
                Text(now.isAvailable ? "The chart fills in as readings arrive" : "No readings to chart").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height).background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
            } else {
                chart
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(Array(runs.enumerated()), id: \.offset) { index, run in
                ForEach(run, id: \.0) { date, amount in
                    AreaMark(x: .value("Time", date), yStart: .value("Base", range.lowerBound), yEnd: .value(title, amount), series: .value("Run", index))
                        .foregroundStyle(color.opacity(0.12))
                    LineMark(x: .value("Time", date), y: .value(title, amount), series: .value("Run", index))
                        .foregroundStyle(color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            if let point { RuleMark(x: .value("Time", point.date)).foregroundStyle(Color.primary.opacity(0.3)).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: domain).chartYScale(domain: range)
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: Format.clockMarks(domain, every: 300)) { mark in
                AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
                // A label this close to the edge would be cut off.
                if !isTemperature, let date = mark.as(Date.self), domain.upperBound.timeIntervalSince(date) > 100 {
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: [range.lowerBound, range.upperBound]) { mark in
                AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
                AxisValueLabel {
                    Text("\(Int(mark.as(Double.self) ?? 0))\(isTemperature ? "°" : "%")").monospacedDigit().frame(width: 32, alignment: .leading)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    /// Unbroken stretches, so a pause in sampling is not drawn as a line.
    private var runs: [[(Date, Double)]] {
        trend.split { $0[keyPath: value] == nil }.map { run in run.compactMap { point in point[keyPath: value].map { (point.date, $0) } } }
    }
}
