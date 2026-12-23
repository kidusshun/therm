import SwiftUI

/// CPU, GPU and battery share one vertical scale, so the gaps between them are visible.
struct ThermometerSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.thermometer.tokens
    private let low = 20.0, high = 110.0

    private struct Pointer: Identifiable {
        let id: String
        let reading: SummaryModel.Reading
        let position: Double
        var label: Double
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            scale.frame(width: 132)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.explanation).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    ThermalBadge(model: model, prefix: "Thermal state: ").font(.callout).foregroundStyle(.secondary)
                }
                IncidentLines(model: model, actions: actions)
                VStack(spacing: 9) {
                    bar("CPU load", model.cpuLoad, .cpu)
                    bar("Memory", model.memory, .memory)
                    bar("Battery", model.battery, .battery)
                }
                Divider()
                VStack(spacing: 6) {
                    if let note = model.processNote { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                    ForEach(model.processes) { process in
                        HStack {
                            Text(process.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(process.text).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .spoken(process.name, process.text)
                    }
                }
                .help(coreShareHelp)
                Spacer(minLength: 0)
                FooterLinks(actions: actions).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 420)
    }

    private var pointers: [Pointer] {
        var result = [("CPU", model.cpuTemperature), ("GPU", model.gpuTemperature), ("Battery", model.batteryTemperature)].compactMap { name, reading in
            reading.value.map { value in
                let position = 1 - min(1, max(0, (value - low) / (high - low)))
                return Pointer(id: name, reading: reading, position: position, label: position)
            }
        }.sorted { $0.position < $1.position }
        // Keep labels readable when two readings are close; the leader still points at the true value.
        let gap = 0.125
        for index in result.indices.dropFirst() where result[index].label - result[index - 1].label < gap { result[index].label = result[index - 1].label + gap }
        if let last = result.last, last.label > 0.97 {
            var limit = 0.97
            for index in result.indices.reversed() { result[index].label = min(result[index].label, limit); limit = result[index].label - gap }
        }
        return result
    }

    private var scale: some View {
        GeometryReader { box in
            let height = box.size.height
            let pointers = pointers
            Canvas { context, _ in
                let tube = CGRect(x: 30, y: 0, width: 14, height: height)
                context.fill(Path(roundedRect: tube, cornerRadius: 7), with: .color(.primary.opacity(0.08)))
                if let cpu = pointers.first(where: { $0.id == "CPU" }) {
                    let y = cpu.position * height
                    context.fill(Path(roundedRect: CGRect(x: 30, y: y, width: 14, height: height - y), cornerRadius: 7), with: .color(tokens.temperature))
                }
                for celsius in stride(from: low, through: high, by: 10) {
                    let y = (1 - (celsius - low) / (high - low)) * height
                    let major = Int(celsius) % 20 == 0
                    context.fill(Path(CGRect(x: major ? 20 : 23, y: min(height - 1, y), width: major ? 7 : 4, height: 1)), with: .color(.primary.opacity(0.35)))
                    if major, celsius > low {
                        context.draw(Text("\(Int(Format.display(celsius, unit: model.unit)))").font(.system(size: 9.5)).foregroundStyle(.secondary),
                                     at: .init(x: 17, y: y), anchor: .trailing)
                    }
                }
                for pointer in pointers {
                    var line = Path()
                    line.move(to: .init(x: 46, y: pointer.position * height))
                    line.addLine(to: .init(x: 54, y: pointer.position * height))
                    line.addLine(to: .init(x: 62, y: pointer.label * height))
                    context.stroke(line, with: .color(.primary.opacity(0.5)), lineWidth: 1)
                }
            }
            ForEach(pointers) { pointer in
                VStack(alignment: .leading, spacing: -1) {
                    Text(pointer.reading.text).font(.system(size: pointer.id == "CPU" ? 28 : 17, weight: .semibold)).monospacedDigit()
                    Text(pointer.id == "CPU" ? "CPU zone" : pointer.id == "GPU" ? "GPU zone" : pointer.id).font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 72, alignment: .leading)
                .position(x: 102, y: min(height - 20, max(22, pointer.label * height)))
            }
            if !model.cpuTemperature.isAvailable {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Format.missing).font(.system(size: 28, weight: .semibold))
                    Text("CPU zone").font(.caption)
                    Text(model.cpuTemperature.note ?? "").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 74, alignment: .leading).offset(x: 60, y: 6)
            }
        }
        .frame(minHeight: 330)
        .spoken("Temperatures", "CPU \(model.cpuTemperature.spoken), GPU \(model.gpuTemperature.spoken), battery \(model.batteryTemperature.spoken)")
        .opens(.sensors, actions)
    }

    private func bar(_ title: String, _ reading: SummaryModel.Reading, _ section: DetailSection) -> some View {
        VStack(spacing: 4) {
            HStack { Text(title); Spacer(); Text(reading.text).monospacedDigit() }
            Meter(fraction: (reading.value ?? 0) / 100, color: tokens.load)
        }
        .spoken(title, reading.spoken)
        .opens(section, actions)
    }
}
