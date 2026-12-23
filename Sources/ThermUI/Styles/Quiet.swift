import SwiftUI

/// Rounded tiles, close to Control Center.
struct QuietSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.quiet.tokens

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.cpuTemperature.text).font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(model.temperatureCaption).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Sparkline(values: model.trend.map(\.temperature), color: tokens.temperature).frame(width: 128, height: 50)
            }
            .tile()
            .spoken("CPU hottest zone", model.cpuTemperature.spoken)
            .opens(.sensors, actions)

            IncidentLines(model: model, actions: actions).padding(.horizontal, 4)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: model.thermalState.symbol).foregroundStyle(model.thermalState.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.explanation).fixedSize(horizontal: false, vertical: true)
                    Text("macOS thermal state: \(model.thermalText.lowercased())").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .tile()
            .accessibilityElement(children: .combine)

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    tile("CPU", "cpu", model.cpuLoad, "\(model.cores.count) cores", .cpu)
                    tile("Memory", "memorychip", model.memory, model.memoryDetail, .memory)
                }
                GridRow {
                    tile("Battery", "battery.75percent", model.battery, model.batteryDetail, .battery)
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Network", systemImage: "network").font(.callout).foregroundStyle(.secondary)
                        Label(model.networkDown.text, systemImage: "arrow.down")
                        Label(model.networkUp.text, systemImage: "arrow.up")
                    }
                    .font(.callout.weight(.medium)).monospacedDigit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .tile()
                    .spoken("Network", "\(model.networkDown.spoken) down, \(model.networkUp.spoken) up")
                    .opens(.network, actions)
                }
            }

            VStack(spacing: 7) {
                HStack {
                    Text("Using the most CPU")
                    Spacer()
                    Text("Share of one core").help(coreShareHelp)
                }
                .font(.caption).foregroundStyle(.secondary)
                if let note = model.processNote {
                    Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(model.processes) { process in
                    HStack(spacing: 8) {
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Meter(fraction: process.share, color: tokens.load).frame(width: 60)
                        Text(process.text).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    }
                    .spoken(process.name, process.text)
                }
            }
            .tile()

            FooterLinks(actions: actions).padding(.horizontal, 11).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 330)
    }

    private func tile(_ title: String, _ symbol: String, _ reading: SummaryModel.Reading, _ detail: String, _ section: DetailSection) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol).font(.callout).foregroundStyle(.secondary)
            Text(reading.text).font(.title2.weight(.semibold)).monospacedDigit()
            Meter(fraction: (reading.value ?? 0) / 100, color: tokens.load)
            Text(reading.note ?? detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile()
        .spoken(title, "\(reading.spoken), \(detail)")
        .opens(section, actions)
    }
}

private extension View {
    func tile() -> some View {
        padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .background(InterfaceStyle.quiet.tokens.panel, in: .rect(cornerRadius: InterfaceStyle.quiet.tokens.corner))
    }
}
