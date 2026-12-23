import Charts
import SwiftUI

/// The last fifteen minutes lead. Two aligned charts, never two scales on one.
struct TimelineSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    @State private var selected: Date?
    private let tokens = InterfaceStyle.timeline.tokens

    private var point: SummaryModel.TrendPoint? {
        guard let selected else { return nil }
        return model.trend.filter { $0.temperature != nil || $0.load != nil }
            .min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
    }
    private var domain: ClosedRange<Date> {
        let end = model.trend.last?.date ?? Date()
        return end.addingTimeInterval(-900)...end
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.explanation).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                ThermalBadge(model: model).font(.callout).foregroundStyle(.secondary)
            }
            IncidentLines(model: model, actions: actions)
            chart("CPU hottest zone", model.cpuTemperature, model.peakTemperature, \.temperature, tokens.temperature, height: 116,
                  range: temperatureRange, section: .sensors, hovered: point?.temperature.map { "\(Int($0.rounded()))°" })
            chart("CPU load", model.cpuLoad, model.peakLoad, \.load, tokens.load, height: 62,
                  range: 0...100, section: .cpu, hovered: point?.load.map { Format.percent($0) })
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
        return (low / 10).rounded(.down) * 10...max((high / 10).rounded(.up) * 10, (low / 10).rounded(.down) * 10 + 20)
    }

    private func fact(_ title: String, _ reading: SummaryModel.Reading, _ section: DetailSection) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(reading.text).monospacedDigit() }
            .spoken(title, reading.spoken).opens(section, actions)
    }

    @ViewBuilder
    private func chart(_ title: String, _ now: SummaryModel.Reading, _ peak: SummaryModel.Reading,
                       _ value: KeyPath<SummaryModel.TrendPoint, Double?>, _ color: Color, height: CGFloat,
                       range: ClosedRange<Double>, section: DetailSection, hovered: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(hovered ?? now.text).font(.system(size: height > 100 ? 34 : 22, weight: .semibold)).monospacedDigit()
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(hovered != nil ? point!.date.formatted(date: .omitted, time: .shortened) : now.note ?? (peak.isAvailable ? "Peak \(peak.text)" : ""))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .spoken(title, "\(now.spoken), peak \(peak.spoken)")
            .opens(section, actions)
            if model.trend.compactMap({ $0[keyPath: value] }).count < 2 {
                Text(now.isAvailable ? "The chart fills in as readings arrive" : "No readings to chart").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: height).background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
            } else {
                Chart {
                    ForEach(Array(Self.runs(model.trend, value).enumerated()), id: \.offset) { index, run in
                        ForEach(run, id: \.0) { date, amount in
                            AreaMark(x: .value("Time", date), yStart: .value("Base", range.lowerBound), yEnd: .value(title, amount), series: .value("Run", index))
                                .foregroundStyle(color.opacity(0.12))
                            LineMark(x: .value("Time", date), y: .value(title, amount), series: .value("Run", index))
                                .foregroundStyle(color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                    if let point { RuleMark(x: .value("Time", point.date)).foregroundStyle(.primary.opacity(0.3)).lineStyle(.init(lineWidth: 1)) }
                }
                .chartXScale(domain: domain).chartYScale(domain: range)
                .chartXSelection(value: $selected)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .minute, count: 5)) { mark in
                        AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
                        // A label this close to the edge would be cut off.
                        if height < 100, let date = mark.as(Date.self), domain.upperBound.timeIntervalSince(date) > 100 {
                            AxisValueLabel(format: .dateTime.hour().minute())
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: [range.lowerBound, range.upperBound]) { mark in
                        AxisGridLine(stroke: .init(lineWidth: 1)).foregroundStyle(tokens.hairline)
                        AxisValueLabel { Text("\(Int(mark.as(Double.self) ?? 0))\(height > 100 ? "°" : "%")").monospacedDigit().frame(width: 32, alignment: .leading) }
                    }
                }
                .frame(height: height)
                .accessibilityHidden(true)
            }
        }
    }

    /// Unbroken stretches, so a pause in sampling is not drawn as a line.
    static func runs(_ trend: [SummaryModel.TrendPoint], _ value: KeyPath<SummaryModel.TrendPoint, Double?>) -> [[(Date, Double)]] {
        trend.reduce(into: [[]]) { runs, point in
            if let amount = point[keyPath: value] { runs[runs.count - 1].append((point.date, amount)) } else if !runs[runs.count - 1].isEmpty { runs.append([]) }
        }.filter { !$0.isEmpty }
    }
}
