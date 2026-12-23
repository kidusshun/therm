import SwiftUI

/// Two numbers, one sentence, five names.
struct PocketSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.pocket.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                number(model.cpuTemperature, "CPU zone", tokens.temperature, .sensors)
                number(model.cpuLoad, "CPU load", tokens.load, .cpu)
                Spacer(minLength: 0)
                Image(systemName: model.thermalState.symbol).foregroundStyle(model.thermalState.color)
                    .help("macOS thermal state: \(model.thermalText.lowercased())")
                    .accessibilityLabel("macOS thermal state").accessibilityValue(model.thermalText)
            }
            if let note = model.cpuTemperature.note {
                Text("CPU temperature: \(note.lowercased())").font(.caption).foregroundStyle(.secondary)
            }
            IncidentLines(model: model, actions: actions)
            VStack(spacing: 2) {
                if let note = model.processNote { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(model.processes) { process in
                    HStack {
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(process.text).monospacedDigit()
                    }
                    .padding(.horizontal, 6).frame(height: 21)
                    .background(alignment: .leading) {
                        GeometryReader { box in
                            RoundedRectangle(cornerRadius: 4).fill(tokens.load.opacity(0.2)).frame(width: max(4, box.size.width * process.share))
                        }
                    }
                    .spoken(process.name, process.text)
                }
            }
            .help(coreShareHelp)
            Text(model.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                Button { actions.openDetail(.cpu) } label: { Label("Details", systemImage: "chart.xyaxis.line") }.keyboardShortcut("d")
                Spacer()
                Button { actions.openSettings() } label: { Image(systemName: "gearshape") }.keyboardShortcut(",").accessibilityLabel("Settings").help("Settings")
            }
            .buttonStyle(QuietButton()).font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(12)
        .frame(width: 246)
    }

    private func number(_ reading: SummaryModel.Reading, _ title: String, _ color: Color, _ section: DetailSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(reading.text).font(.system(size: 28, weight: .bold)).fontWidth(.compressed).monospacedDigit()
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
        }
        .spoken(title, reading.spoken)
        .opens(section, actions)
    }
}
