import SwiftUI
import ThermMonitoring

/// Bordered cards with ring gauges and dense bars, in two columns so everything fits at a glance.
struct QuietSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    @State private var bar: Int?
    @State private var traffic: Int?
    @State private var slot: BatteryHistory.Slot?
    private let tokens = InterfaceStyle.quiet.tokens

    private static let left: [SummaryCard] = [.temperatures, .cpu, .apps]
    private var columns: [[SummaryCard]] {
        [model.cards.filter(Self.left.contains), model.cards.filter { !Self.left.contains($0) }].filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 8) {
            IncidentLines(model: model, actions: actions).padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 8) {
                ForEach(columns, id: \.self) { cards in
                    VStack(spacing: 8) { ForEach(cards, id: \.self) { card($0) } }.frame(width: 300)
                }
            }
            FooterLinks(actions: actions).padding(.horizontal, 11).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(10)
        .environment(\.tokens, tokens)
    }

    @ViewBuilder private func card(_ card: SummaryCard) -> some View {
        switch card {
        case .temperatures: temperatures
        case .cpu: cpu
        case .apps: apps
        case .battery: battery
        case .memory: memory
        case .network: network
        case .disk: disk
        }
    }

    // MARK: Left

    private var temperatures: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                heat("CPU", model.cpuTemperature)
                Spacer(minLength: 4)
                heat("GPU", model.gpuTemperature)
                if let fan = model.fans.max(by: { ($0.reading.value ?? -1) < ($1.reading.value ?? -1) }) {
                    Spacer(minLength: 4)
                    // No arc: Therm doesn't know this fan's top speed.
                    Ring(parts: []) {
                        RingLabel(value: fan.reading.value.map { $0 < 1 ? "Off" : Int($0).formatted() } ?? Format.missing,
                                  name: (fan.reading.value ?? 0) < 1 ? (model.fans.count > 1 ? "Fans" : "Fan") : "rpm", size: 18)
                    }
                    .help(model.fans.map { "\($0.label): \($0.reading.text)" }.joined(separator: "\n"))
                    .spoken("Fans", model.fans.map { "\($0.label) \($0.reading.spoken)" }.joined(separator: ", "))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: model.thermalState.symbol).foregroundStyle(model.thermalState.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.explanation).fixedSize(horizontal: false, vertical: true)
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .opens(.sensors, actions)
    }

    private var note: String {
        let state = "macOS thermal state: \(model.thermalText.lowercased())"
        return model.cpuTemperature.isAvailable ? state : "\(model.temperatureCaption). \(state)"
    }

    private func heat(_ name: String, _ reading: SummaryModel.Reading) -> some View {
        Ring(parts: [.init(fraction: Color.heatFraction(reading.value), color: tokens.temperature)]) { RingLabel(value: reading.text, name: name, size: 23) }
            .spoken("\(name) hottest zone", reading.spoken)
    }

    private var cpu: some View {
        let shown = bar.flatMap { model.bars.indices.contains($0) ? model.bars[$0] : nil }
        return VStack(alignment: .leading, spacing: 9) {
            CardTitle(title: "CPU", value: shown.map { "\(Format.percent($0.load)) at \($0.date.formatted(date: .omitted, time: .shortened))" } ?? model.cpuLoad.text)
            BarStrip(columns: model.bars.map { .init(up: [$0.apps, $0.system]) }, colors: [tokens.load, tokens.second], top: 100, hovered: $bar)
                .equatable()
                .frame(minHeight: 52, idealHeight: 52, maxHeight: .infinity)
            HStack(spacing: 18) {
                Legend(color: tokens.load, title: "Apps", value: shown.map { Format.percent($0.apps) } ?? model.appsLoad.text)
                Legend(color: tokens.second, title: "macOS", value: shown.map { Format.percent($0.system) } ?? model.systemLoad.text)
            }
            if !model.cores.isEmpty {
                Rectangle().fill(tokens.hairline).frame(height: 1)
                CoreRings(cores: model.cores, kinds: model.coreKinds)
            }
        }
        .card()
        .spoken("CPU", "\(model.cpuLoad.spoken), apps \(model.appsLoad.spoken), macOS \(model.systemLoad.spoken)")
        .opens(.cpu, actions)
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(title: "Busiest apps").help(coreShareHelp)
            if let note = model.processNote { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(model.processes) { process in
                HStack(spacing: 7) {
                    AppIcon(image: AppIcons.shared.icon(process))
                    Text(process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(process.text).monospacedDigit()
                }
                .spoken(process.name, process.text)
            }
        }
        .card()
    }

    // MARK: Right

    private var battery: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Ring(parts: [.init(fraction: (model.battery.value ?? 0) / 100, color: model.onPower == false ? tokens.second : tokens.load)], size: 72) {
                    RingLabel(value: model.battery.text, name: "Charge", size: 19)
                }
                .spoken("Battery", model.battery.spoken)
                Ring(parts: [.init(fraction: (model.batteryHealth.value ?? 0) / 100, color: tokens.load)], size: 72) {
                    RingLabel(value: model.batteryHealth.text, name: "Health", size: 19)
                }
                .spoken("Battery health", model.batteryHealth.spoken)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.batteryDetail).fontWeight(.medium)
                    if let power = model.batteryPower { Text(power).foregroundStyle(.secondary) }
                    if let cycles = model.batteryCycles { Text("\(cycles.formatted()) cycles").foregroundStyle(.secondary) }
                }
                .monospacedDigit().lineLimit(2)
                Spacer(minLength: 0)
            }
            if let history = model.batteryHistory, !history.isEmpty {
                BatteryBars(history: history, hovered: $slot).equatable()
                if let slot {
                    Text(BatteryBars.describe(slot, history.range)).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 14) {
                        Legend(color: tokens.second, title: "On battery")
                        Legend(color: tokens.load, title: "On power")
                        Spacer(minLength: 0)
                        Text("24 hours").foregroundStyle(.secondary)
                    }
                }
            } else if model.battery.isAvailable {
                Text("Battery history fills in while Therm is running.").foregroundStyle(.secondary)
            }
        }
        .card()
        .opens(.battery, actions)
    }

    private var memory: some View {
        HStack(spacing: 14) {
            Ring(parts: model.memoryParts.filter { $0.id != .free }.map { .init(fraction: $0.fraction, color: color($0.id)) }, size: 84, width: 7) {
                RingLabel(value: model.memory.text, name: "Memory")
            }
            VStack(spacing: 4) {
                ForEach(model.memoryParts) { Legend(color: color($0.id), title: $0.title, value: $0.text) }
                if model.memoryParts.isEmpty { Text(model.memoryDetail).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .card()
        .spoken("Memory", "\(model.memory.spoken), \(model.memoryDetail)")
        .opens(.memory, actions)
    }

    private func color(_ part: SummaryModel.MemoryKind) -> Color {
        switch part {
        case .apps: tokens.load
        case .wired: tokens.second
        case .compressed: tokens.third
        case .free: .primary.opacity(0.2)
        }
    }

    private var network: some View {
        let shown = traffic.flatMap { model.bars.indices.contains($0) ? model.bars[$0] : nil }
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: "Network", value: shown.map { "at \($0.date.formatted(date: .omitted, time: .shortened))" })
            HStack(spacing: 18) {
                Legend(color: tokens.second, title: "Up", value: shown.map { Format.rate($0.up) } ?? model.networkUp.text)
                Legend(color: tokens.load, title: "Down", value: shown.map { Format.rate($0.down) } ?? model.networkDown.text)
            }
            // At least 100 KB/s tall, so background chatter doesn't look like a download.
            BarStrip(columns: model.bars.map { .init(up: [$0.up], down: $0.down) }, colors: [tokens.second], downColor: tokens.load,
                     top: max(102_400, model.bars.compactMap(\.up).max() ?? 0), bottom: max(102_400, model.bars.compactMap(\.down).max() ?? 0), hovered: $traffic)
                .equatable()
                .frame(minHeight: 46, idealHeight: 46, maxHeight: .infinity)
            HStack(spacing: 18) {
                peak("Peak up", model.peakUp)
                peak("Peak down", model.peakDown)
            }
        }
        .card()
        .spoken("Network", "\(model.networkDown.spoken) down, \(model.networkUp.spoken) up")
        .opens(.network, actions)
    }

    private func peak(_ title: String, _ reading: SummaryModel.Reading) -> some View {
        HStack { Text(title); Spacer(minLength: 4); Text(reading.text).monospacedDigit() }.font(.caption).foregroundStyle(.secondary)
    }

    private var disk: some View {
        HStack(spacing: 10) {
            Ring(parts: [.init(fraction: model.diskUsed ?? 0, color: tokens.load)], size: 34, width: 4) {
                Text(model.diskUsed.map { "\(Int(($0 * 100).rounded()))" } ?? "").font(.caption).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Startup disk").foregroundStyle(.secondary)
                Text(model.diskFree.isAvailable ? "\(model.diskFree.text) free" : model.diskDetail).monospacedDigit()
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text("Read \(model.diskRead.text)")
                Text("Write \(model.diskWrite.text)")
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .card()
        .spoken("Startup disk", "\(model.diskFree.spoken) \(model.diskDetail)")
        .opens(.disk, actions)
    }
}
