import SwiftUI

/// One instrument: temperature on the outer scale, CPU load on the inner ring.
struct DialSummary: View {
    let model: SummaryModel
    let actions: SummaryActions
    private let tokens = InterfaceStyle.dial.tokens
    private let start = 135.0, sweep = 270.0

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Canvas { context, size in draw(context, size) }
                VStack(spacing: 0) {
                    Text(model.cpuTemperature.text)
                        .font(.system(size: 60, weight: .medium)).fontWidth(.condensed).monospacedDigit()
                        .offset(x: model.cpuTemperature.isAvailable ? 6 : 0)
                    Text(model.temperatureCaption).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(width: 124)
                    Text("\(model.cpuLoad.text) load").font(.title3.weight(.medium)).monospacedDigit().padding(.top, 8)
                }
            }
            .frame(width: 228, height: 214)
            .spoken("CPU", "Hottest zone \(model.cpuTemperature.spoken), load \(model.cpuLoad.spoken)")
            .opens(.sensors, actions)

            VStack(spacing: 5) {
                Text(model.explanation).font(.body.weight(.medium)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                ThermalBadge(model: model).font(.caption).foregroundStyle(.secondary)
            }
            IncidentLines(model: model, actions: actions)

            HStack(spacing: 0) {
                complication("Memory", model.memory, .memory)
                complication("Battery", model.battery, .battery)
                complication("GPU", model.gpuTemperature, .sensors, fraction: Color.heatFraction(model.gpuTemperature.value))
            }

            VStack(spacing: 6) {
                if let note = model.processNote { Text(note).foregroundStyle(.secondary) }
                ForEach(model.processes) { process in
                    HStack {
                        Text(process.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(process.text).monospacedDigit()
                    }
                    .padding(.bottom, 5)
                    .overlay(alignment: .bottomLeading) {
                        GeometryReader { box in
                            Rectangle().fill(tokens.load).frame(width: box.size.width * process.share, height: 1.5)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                    .background(alignment: .bottom) { tokens.hairline.frame(height: 1.5) }
                    .spoken(process.name, process.text)
                }
            }
            .help(coreShareHelp)
            FooterLinks(actions: actions).font(.callout).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 320)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2 + 6)
        let radius = size.width / 2 - 4
        let heat = Color.heatFraction(model.cpuTemperature.value)
        for tick in 0...70 {
            let fraction = Double(tick) / 70
            let angle = Angle.degrees(start + sweep * fraction).radians
            let major = tick % 10 == 0
            let lit = model.cpuTemperature.isAvailable && fraction <= heat
            let inner = radius - (major ? 17 : 11)
            var line = Path()
            line.move(to: .init(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
            line.addLine(to: .init(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius))
            context.stroke(line, with: .color(lit ? tokens.temperature : .primary.opacity(major ? 0.35 : 0.16)),
                           style: .init(lineWidth: major ? 2.5 : 1.75, lineCap: .round))
        }
        func ring(_ fraction: Double) -> Path {
            var path = Path()
            path.addArc(center: center, radius: radius - 28, startAngle: .degrees(start),
                        endAngle: .degrees(start + sweep * fraction), clockwise: false)
            return path
        }
        context.stroke(ring(1), with: .color(.primary.opacity(0.09)), style: .init(lineWidth: 5, lineCap: .round))
        if let load = model.cpuLoad.value, load > 0 {
            context.stroke(ring(min(1, load / 100)), with: .color(tokens.load), style: .init(lineWidth: 5, lineCap: .round))
        }
        for (fraction, celsius) in [(0.0, 30.0), (1, 100)] {
            let angle = Angle.degrees(start + sweep * fraction).radians
            context.draw(Text(Format.temperature(celsius, unit: model.unit)).font(.caption2).foregroundStyle(.secondary),
                         at: .init(x: center.x + cos(angle) * (radius - 6) + (fraction == 0 ? 15 : -15), y: center.y + sin(angle) * (radius - 6) + 13))
        }
    }

    private func complication(_ title: String, _ reading: SummaryModel.Reading, _ section: DetailSection, fraction: Double? = nil) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(.primary.opacity(0.09), lineWidth: 4)
                Circle().trim(from: 0, to: min(1, fraction ?? (reading.value ?? 0) / 100))
                    .stroke(fraction == nil ? tokens.load : tokens.temperature, style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(reading.text).font(.callout.weight(.medium)).fontWidth(.condensed).monospacedDigit()
            }
            .frame(width: 50, height: 50)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .spoken(title, reading.spoken)
        .opens(section, actions)
    }
}
