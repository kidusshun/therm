import SwiftUI

/// Fixed-width text with meters made of blocks.
struct ConsoleSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.console.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.cpuTemperature.text).font(.system(size: 38, weight: .medium, design: .monospaced)).foregroundStyle(tokens.temperature)
                Text(model.temperatureCaption.lowercased()).foregroundStyle(.secondary)
            }
            .spoken("CPU hottest zone", model.cpuTemperature.spoken)
            .opens(.sensors, actions)

            VStack(alignment: .leading, spacing: 4) {
                meter("cpu", model.cpuLoad, tokens.load, .cpu)
                meter("mem", model.memory, tokens.load, .memory)
                meter("bat", model.battery, tokens.load, .battery)
                meter("gpu", model.gpuTemperature, tokens.temperature, .sensors, fraction: Color.heatFraction(model.gpuTemperature.value))
            }
            VStack(alignment: .leading, spacing: 4) {
                line("net", "\(model.networkDown.text) down, \(model.networkUp.text) up", .network)
                line("dsk", "\(model.diskRead.text) read, \(model.diskWrite.text) write", .disk)
                if !model.fans.isEmpty { line("fan", model.fans.map { $0.reading.text.lowercased() }.joined(separator: ", "), .sensors) }
                line("mac", "thermal state \(model.thermalText.lowercased())", .sensors)
            }
            tokens.hairline.frame(height: 1)
            VStack(alignment: .leading, spacing: 4) {
                if let note = model.processNote { Text(note.lowercased()).foregroundStyle(.secondary) }
                ForEach(model.processes) { process in
                    HStack(spacing: 0) {
                        Text(process.text.leftPadded(to: 5)).foregroundStyle(tokens.load)
                        Text("  \(process.name)").lineLimit(1).truncationMode(.middle)
                    }
                    .spoken(process.name, process.text)
                }
            }
            .help(coreShareHelp)
            tokens.hairline.frame(height: 1)
            Text(model.explanation).fixedSize(horizontal: false, vertical: true)
            IncidentLines(model: model, actions: actions).fontDesign(.monospaced)
            HStack(spacing: 20) {
                Button("details ⌘D") { actions.openDetail(.cpu) }.keyboardShortcut("d")
                Button("settings ⌘,") { actions.openSettings() }.keyboardShortcut(",")
            }
            .buttonStyle(QuietButton()).foregroundStyle(.secondary)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(18)
        .frame(width: 370, alignment: .leading)
    }

    private func meter(_ name: String, _ reading: SummaryModel.Reading, _ color: Color, _ section: DetailSection, fraction: Double? = nil) -> some View {
        let cells = 28
        let filled = Int(((fraction ?? (reading.value ?? 0) / 100) * Double(cells)).rounded())
        return HStack(spacing: 10) {
            Text(name).foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(0..<cells, id: \.self) { index in
                    Rectangle().fill(index < filled ? color : .primary.opacity(0.1)).frame(width: 6, height: 11)
                }
            }
            Spacer(minLength: 0)
            Text(reading.text)
        }
        .spoken(name == "bat" ? "Battery" : name == "mem" ? "Memory" : name.uppercased(), reading.spoken)
        .opens(section, actions)
    }

    private func line(_ name: String, _ text: String, _ section: DetailSection) -> some View {
        HStack(spacing: 10) { Text(name).foregroundStyle(.secondary); Text(text).lineLimit(1) }.opens(section, actions)
    }
}

private extension String {
    func leftPadded(to width: Int) -> String { String(repeating: " ", count: max(0, width - count)) + self }
}
