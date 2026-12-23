import SwiftUI

/// The panel itself is the reading: slate when cool, ember when hot.
struct FieldSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private var heat: Double { Color.heatFraction(model.cpuTemperature.value) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.cpuTemperature.text).font(.system(size: 104, weight: .thin)).monospacedDigit()
                    .padding(.leading, -5).frame(height: 104)
                Text(model.temperatureCaption).font(.callout).opacity(0.85)
            }
            .spoken("CPU hottest zone", model.cpuTemperature.spoken)
            .opens(.sensors, actions)
            Text(model.explanation).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
            HStack(spacing: 5) {
                Image(systemName: model.thermalState.symbol)
                Text("macOS thermal state: \(model.thermalText.lowercased())")
            }
            .font(.callout).opacity(0.85).padding(.top, 5)
            IncidentLines(model: model, actions: actions).padding(.top, 10)

            HStack(spacing: 0) {
                figure("CPU", model.cpuLoad, .cpu)
                figure("Memory", model.memory, .memory)
                figure("Battery", model.battery, .battery)
                figure("GPU", model.gpuTemperature, .sensors)
            }
            .padding(.top, 22)

            VStack(spacing: 8) {
                if let note = model.processNote { Text(note).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(model.processes) { process in
                    HStack {
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(process.text).monospacedDigit()
                    }
                    .spoken(process.name, process.text)
                }
            }
            .help(coreShareHelp)
            .padding(13)
            .background(.black.opacity(0.2), in: .rect(cornerRadius: 14))
            .padding(.top, 18)
            FooterLinks(actions: actions).padding(.top, 12)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .padding(20)
        .frame(width: 320)
        .background {
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        }
    }

    // Both ends stay dark enough for white text at every temperature.
    private var top: Color { Color(hex: 0x3B4A57).mix(with: Color(hex: 0xB23A12), by: heat) }
    private var bottom: Color { Color(hex: 0x232D36).mix(with: Color(hex: 0x6E1F16), by: heat) }

    private func figure(_ title: String, _ reading: SummaryModel.Reading, _ section: DetailSection) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(reading.text).font(.title3.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).opacity(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .spoken(title, reading.spoken)
        .opens(section, actions)
    }
}
