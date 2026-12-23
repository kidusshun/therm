import SwiftUI

/// Every reading in one table: name, trend, now, 15-minute peak.
struct LedgerSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.ledger.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.explanation).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            IncidentLines(model: model, actions: actions).padding(.horizontal, 14).padding(.bottom, 10)
            header("Reading", "Last 15 min", "Now", "Peak")
            row("CPU hottest zone", model.cpuTemperature, peak: model.peakTemperature.text, trend: \.temperature, color: tokens.temperature, .sensors, strong: true)
            row("CPU load", model.cpuLoad, peak: model.peakLoad.text, trend: \.load, color: tokens.load, .cpu, strong: true)
            row("GPU hottest zone", model.gpuTemperature, .sensors)
            row("Battery temperature", model.batteryTemperature, .sensors)
            HStack {
                Text("Thermal state")
                Spacer()
                ThermalBadge(model: model, prefix: "")
            }
            .ledgerRow()
            row("Memory", model.memory, note: model.memoryDetail, .memory)
            row("Battery", model.battery, note: model.batteryDetail, .battery)
            row("Disk free", model.diskFree, .disk)
            pair("Disk read, write", model.diskRead, model.diskWrite, .disk)
            pair("Network down, up", model.networkDown, model.networkUp, .network)
            ForEach(model.fans) { fan in row(fan.label, fan.reading, .sensors) }
            header("Busiest apps", "", "One core = 100%", "").help(coreShareHelp).padding(.top, 8)
            if let note = model.processNote { Text(note).foregroundStyle(.secondary).ledgerRow() }
            ForEach(model.processes) { process in
                HStack {
                    Text(process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 10)
                    Text(process.text)
                }
                .ledgerRow()
                .background(alignment: .leading) {
                    GeometryReader { box in tokens.load.opacity(0.13).frame(width: box.size.width * process.share) }
                }
                .spoken(process.name, process.text)
            }
            FooterLinks(actions: actions).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 9)
        }
        .font(.system(size: 12)).monospacedDigit()
        .frame(width: 380)
    }

    private func header(_ name: String, _ trend: String, _ now: String, _ peak: String) -> some View {
        HStack(spacing: 8) {
            Text(name)
            Spacer()
            if !trend.isEmpty { Text(trend).frame(width: 90, alignment: .leading) }
            Text(now).frame(width: peak.isEmpty ? nil : 70, alignment: .trailing)
            if !peak.isEmpty { Text(peak).frame(width: 44, alignment: .trailing) }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).frame(height: 22).background(tokens.panel)
        .accessibilityHidden(true)
    }

    private func row(_ title: String, _ reading: SummaryModel.Reading, note: String? = nil, peak: String? = nil,
                     trend: KeyPath<SummaryModel.TrendPoint, Double?>? = nil, color: Color = .clear, _ section: DetailSection, strong: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(strong ? .semibold : .regular)
            Spacer(minLength: 8)
            if let trend, reading.isAvailable {
                Sparkline(values: model.trend.map { $0[keyPath: trend] }, color: color, fill: false).frame(width: 90, height: 18)
            } else if let words = reading.note ?? note {
                Text(words).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(reading.text).fontWeight(strong ? .semibold : .regular).frame(width: peak == nil ? nil : 70, alignment: .trailing)
                .frame(minWidth: 44, alignment: .trailing)
            if let peak { Text(peak).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing) }
        }
        .ledgerRow()
        .spoken(title, reading.spoken + (peak.map { ", peak \($0)" } ?? ""))
        .opens(section, actions)
    }

    private func pair(_ title: String, _ first: SummaryModel.Reading, _ second: SummaryModel.Reading, _ section: DetailSection) -> some View {
        HStack {
            Text(title); Spacer()
            Text(first.text).frame(width: 84, alignment: .trailing)
            Text(second.text).frame(width: 84, alignment: .trailing)
        }
        .ledgerRow()
        .spoken(title, "\(first.spoken), \(second.spoken)")
        .opens(section, actions)
    }
}

private extension View {
    func ledgerRow() -> some View {
        padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .overlay(alignment: .bottom) { InterfaceStyle.ledger.tokens.hairline.frame(height: 0.5) }
    }
}
