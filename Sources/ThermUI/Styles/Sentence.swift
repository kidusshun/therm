import SwiftUI

/// The answer first, written out. No charts, no boxes.
struct SentenceSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.sentence.tokens

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(model.explanation)
                .font(.system(size: 25, weight: .regular, design: .serif)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            IncidentLines(model: model, actions: actions)
            Text(facts).font(.system(size: 14.5, design: .serif)).lineSpacing(5).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .opens(.sensors, actions)
            VStack(alignment: .leading, spacing: 7) {
                if let note = model.processNote { Text(note).italic().foregroundStyle(.secondary) }
                ForEach(model.processes) { process in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(process.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Leader().frame(minWidth: 16)
                        Text(process.text).monospacedDigit().layoutPriority(2)
                    }
                    .spoken(process.name, process.text)
                }
            }
            .font(.system(size: 14, design: .serif))
            .help(coreShareHelp)
            HStack(spacing: 18) {
                Button("See the details") { actions.openDetail(.cpu) }.keyboardShortcut("d")
                Button("Settings") { actions.openSettings() }.keyboardShortcut(",")
            }
            .buttonStyle(QuietButton()).font(.system(size: 13.5, design: .serif)).underline().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 26).padding(.vertical, 24)
        .frame(width: 350, alignment: .leading)
    }

    private var facts: AttributedString {
        var text = AttributedString()
        func say(_ words: String) { text += AttributedString(words) }
        func number(_ words: String, _ color: Color = .primary) {
            var piece = AttributedString(words)
            piece.foregroundColor = color
            piece.font = .system(size: 14.5, weight: .semibold, design: .serif)
            text += piece
        }
        if model.cpuTemperature.isAvailable {
            say("The hottest CPU zone is at "); number(model.cpuTemperature.text, tokens.temperature)
        } else {
            say("The CPU temperature is unavailable ("); say((model.cpuTemperature.note ?? "").lowercased()); say(")")
        }
        say(" and the CPU is "); number(model.cpuLoad.isAvailable ? model.cpuLoad.text : "not reporting"); say(model.cpuLoad.isAvailable ? " busy. " : ". ")
        say("macOS calls the thermal state "); number(model.thermalText.lowercased()); say(". ")
        if model.memory.isAvailable { say("Memory is "); number(model.memory.text); say(" used") }
        if model.battery.isAvailable {
            say(model.memory.isAvailable ? " and the battery is at " : "The battery is at "); number(model.battery.text)
            say(", \(model.batteryDetail.prefix(1).lowercased() + model.batteryDetail.dropFirst()).")
        } else if model.memory.isAvailable { say(".") }
        return text
    }
}

private struct Leader: View {
    var body: some View {
        GeometryReader { box in
            Path { $0.move(to: .init(x: 0, y: box.size.height - 1)); $0.addLine(to: .init(x: box.size.width, y: box.size.height - 1)) }
                .stroke(.tertiary, style: .init(lineWidth: 1, lineCap: .round, dash: [0.5, 4]))
        }
        .frame(height: 3).accessibilityHidden(true)
    }
}
