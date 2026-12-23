import SwiftUI

/// A drawing of the Mac with each reading where it roughly belongs.
struct FloorplanSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.floorplan.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    fan(0)
                    chip
                    fan(1)
                }
                .frame(height: 176)
                HStack(spacing: 8) {
                    part("Memory", model.memory, model.memoryDetail, .memory)
                    part("Disk free", model.diskFree, model.diskDetail, .disk)
                }
                batteryPack
            }
            .padding(10)
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.28), lineWidth: 1.5) }

            Text("Shading shows load on each core. Temperatures are chip zones, not single cores.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.explanation).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                ThermalBadge(model: model).font(.callout).foregroundStyle(.secondary)
            }
            IncidentLines(model: model, actions: actions)
            VStack(spacing: 5) {
                if let note = model.processNote { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(model.processes) { process in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(loadColor(process.percent)).frame(width: 11, height: 11)
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(process.text).monospacedDigit()
                    }
                    .spoken(process.name, process.text)
                }
            }
            .help(coreShareHelp)
            FooterLinks(actions: actions).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 360)
    }

    private var chip: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.cpuTemperature.text).font(.system(size: 32, weight: .semibold)).monospacedDigit()
                    Text("CPU").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(model.cpuLoad.text).font(.title3.weight(.medium)).monospacedDigit()
                }
                if model.cores.isEmpty {
                    Text(model.cpuLoad.note ?? "No core readings").font(.caption).foregroundStyle(.secondary).frame(maxHeight: .infinity)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: model.cores.count > 8 ? 6 : 4), spacing: 3) {
                        ForEach(Array(model.cores.enumerated()), id: \.offset) { _, load in
                            RoundedRectangle(cornerRadius: 3).fill(loadColor(load)).frame(height: model.cores.count > 16 ? 14 : 24)
                        }
                    }
                }
                if let note = model.cpuTemperature.note { Text("Temperature: \(note.lowercased())").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .spoken("CPU", "Hottest zone \(model.cpuTemperature.spoken), load \(model.cpuLoad.spoken)")
            .opens(.cpu, actions)
            Spacer(minLength: 0)
            HStack {
                Text("GPU").foregroundStyle(.secondary); Spacer()
                Text(model.gpuTemperature.text).font(.title3.weight(.medium)).monospacedDigit()
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(tokens.panel, in: .rect(cornerRadius: 5))
            .spoken("GPU hottest zone", model.gpuTemperature.spoken)
            .opens(.sensors, actions)
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tokens.panel, in: .rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(tokens.hairline) }
    }

    /// One hue, light to dark, for one quantity.
    private func loadColor(_ percent: Double) -> Color { tokens.load.opacity(0.12 + 0.88 * min(1, max(0, percent / 100))) }

    @ViewBuilder private func fan(_ index: Int) -> some View {
        if model.fans.indices.contains(index) {
            let fan = model.fans[index]
            VStack(spacing: 5) {
                Image(systemName: "fan").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary)
                Text(fan.reading.text).font(.caption.weight(.medium)).monospacedDigit().multilineTextAlignment(.center)
            }
            .frame(width: 56).frame(maxHeight: .infinity)
            .background(tokens.panel, in: .capsule)
            .spoken(fan.label, fan.reading.spoken)
            .opens(.sensors, actions)
        }
    }

    private func part(_ title: String, _ reading: SummaryModel.Reading, _ detail: String, _ section: DetailSection) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title).foregroundStyle(.secondary); Spacer(minLength: 4); Text(reading.text).fontWeight(.medium).monospacedDigit() }
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity)
        .background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
        .spoken(title, "\(reading.spoken), \(detail)")
        .opens(section, actions)
    }

    private var batteryPack: some View {
        HStack {
            Text("Battery").foregroundStyle(.secondary)
            Text(model.battery.text).fontWeight(.medium).monospacedDigit()
            Text(model.batteryDetail).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Text(model.batteryTemperature.text).fontWeight(.medium).monospacedDigit()
        }
        .padding(.horizontal, 10).frame(height: 40)
        .background(alignment: .leading) {
            GeometryReader { box in tokens.load.opacity(0.18).frame(width: box.size.width * min(1, (model.battery.value ?? 0) / 100)) }
        }
        .background(tokens.panel)
        .clipShape(.rect(cornerRadius: tokens.corner))
        .spoken("Battery", "\(model.battery.spoken), \(model.batteryDetail), \(model.batteryTemperature.spoken)")
        .opens(.battery, actions)
    }
}
