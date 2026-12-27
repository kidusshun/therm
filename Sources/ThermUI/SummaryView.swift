import SwiftUI
import ThermMonitoring

/// The numbers at a glance. Clicking a card opens its graph underneath, one at a time.
struct SummaryView: View {
    let model: SummaryModel
    var actions = SummaryActions()
    /// The card whose graph is showing.
    @Binding var open: SummaryCard?
    @State private var bar: Int?
    @State private var slot: BatteryHistory.Slot?

    /// Two to a row. If hiding cards leaves an odd one, it takes the whole row.
    private var rows: [[SummaryCard]] {
        let small = model.cards.filter { [.cpu, .memory, .battery, .network].contains($0) }.sorted { Self.place($0) < Self.place($1) }
        return stride(from: 0, to: small.count, by: 2).map { Array(small[$0..<min($0 + 2, small.count)]) }
    }

    private static func place(_ card: SummaryCard) -> Int { [.cpu, .memory, .battery, .network].firstIndex(of: card) ?? 0 }

    var body: some View {
        VStack(spacing: 10) {
            if model.cards.contains(.temperatures) {
                TemperatureTile(text: model.cpuTemperature.text, caption: model.temperatureCaption, spoken: model.cpuTemperature.spoken,
                                points: model.trend, open: open == .temperatures, toggle: toggle).equatable()
                drawer(.temperatures)
            }
            IncidentLines(model: model, actions: actions).padding(.horizontal, 4)
            Explanation(text: model.explanation, state: model.thermalState).equatable()
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 10) { ForEach(row, id: \.self) { small($0) } }.fixedSize(horizontal: false, vertical: true)
                ForEach(row, id: \.self) { drawer($0) }
            }
            if model.cards.contains(.disk) {
                DiskTile(text: model.diskFree.isAvailable ? "\(model.diskFree.text) free" : model.diskDetail, spoken: "\(model.diskFree.spoken) \(model.diskDetail)",
                         open: open == .disk, toggle: toggle).equatable()
                drawer(.disk)
            }
            if model.cards.contains(.apps) { apps }
            FooterLinks(actions: actions).padding(.horizontal, 11).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: 330)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.background)
        .onChange(of: open) { bar = nil; slot = nil }
    }

    private func toggle(_ card: SummaryCard) { open = open == card ? nil : card }

    @ViewBuilder private func small(_ card: SummaryCard) -> some View {
        switch card {
        case .cpu: percent(card, "CPU", "cpu", model.cpuLoad, model.cores.isEmpty ? "" : "\(model.cores.count) cores")
        case .memory: percent(card, "Memory", "memorychip", model.memory, model.memoryDetail)
        case .battery: percent(card, "Battery", "battery.75percent", model.battery, model.batteryDetail)
        default:
            NetworkTile(down: model.networkDown.text, up: model.networkUp.text, spoken: "\(model.networkDown.spoken) down, \(model.networkUp.spoken) up",
                        open: open == .network, toggle: toggle).equatable()
        }
    }

    private func percent(_ card: SummaryCard, _ name: String, _ symbol: String, _ reading: SummaryModel.Reading, _ detail: String) -> some View {
        // The bar moves in whole percents, like the number above it.
        PercentTile(card: card, name: name, symbol: symbol, text: reading.text, fraction: ((reading.value ?? 0).rounded()) / 100, detail: reading.note ?? detail,
                    spoken: reading.isAvailable ? "\(reading.spoken), \(detail)" : reading.spoken, open: open == card, toggle: toggle).equatable()
    }

    private var apps: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Using the most CPU")
                Spacer()
                Text("Share of one core").help(coreShareHelp)
            }
            .font(.caption).foregroundStyle(.secondary)
            if let note = model.processNote { Text(note).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            // Rows are places, not apps, so a change of order replaces words instead of moving views.
            ForEach(Array(model.processes.enumerated()), id: \.offset) { AppRow(process: $0.element).equatable() }
        }
        .tile()
    }

    // MARK: Graphs

    @ViewBuilder private func drawer(_ card: SummaryCard) -> some View {
        if open == card {
            VStack(alignment: .leading, spacing: 9) {
                switch card {
                case .temperatures: temperatureGraph
                case .cpu: cpuGraph
                case .memory: memoryGraph
                case .battery: batteryGraph
                case .network: networkGraph
                case .disk: diskGraph
                case .apps: EmptyView()
                }
            }
            .font(.callout)
            .card(padding: 11)
        }
    }

    private func header(_ text: String, _ section: DetailSection) -> some View {
        HStack {
            Text(text).monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("More in Details") { actions.openDetail(section) }.buttonStyle(QuietButton()).foregroundStyle(Theme.load)
        }
    }

    private var divider: some View { Rectangle().fill(Theme.hairline).frame(height: 1) }

    /// The bar under the pointer, if any.
    private var shown: SummaryModel.Bar? { bar.flatMap { model.bars.indices.contains($0) ? model.bars[$0] : nil } }
    private var barHeader: String { shown.map { "At \($0.date.formatted(date: .omitted, time: .shortened))" } ?? "Last 15 minutes" }

    @ViewBuilder private var temperatureGraph: some View {
        header("Last 15 minutes", .sensors)
        HeatLine(points: model.trend, color: Theme.temperature)
            .spoken("Temperature over the last 15 minutes", "Peak \(model.peakTemperature.spoken)")
        divider
        HStack(alignment: .top) {
            Stat(value: model.gpuTemperature.text, name: "GPU")
            Stat(value: model.batteryTemperature.text, name: "Battery")
            if let fan = model.fans.max(by: { ($0.reading.value ?? -1) < ($1.reading.value ?? -1) }) {
                Stat(value: fan.reading.text, name: model.fans.count > 1 ? "Fans" : "Fan")
                    .help(model.fans.map { "\($0.label): \($0.reading.text)" }.joined(separator: "\n"))
            }
        }
    }

    @ViewBuilder private var cpuGraph: some View {
        header(barHeader, .cpu)
        BarStrip(columns: model.bars.map { .init(up: [$0.apps, $0.system]) }, colors: [Theme.load, Theme.second], top: 100, hovered: $bar)
            .equatable().frame(height: 70)
        HStack(spacing: 18) {
            Legend(color: Theme.load, title: "Apps", value: shown.map { Format.percent($0.apps) } ?? model.appsLoad.text)
            Legend(color: Theme.second, title: "macOS", value: shown.map { Format.percent($0.system) } ?? model.systemLoad.text)
        }
        if !model.cores.isEmpty {
            divider
            CoreRings(cores: model.cores, kinds: model.coreKinds)
        }
    }

    @ViewBuilder private var memoryGraph: some View {
        header("What is using it", .memory)
        if model.memoryParts.isEmpty { Text(model.memoryDetail).foregroundStyle(.secondary) } else {
            HStack(spacing: 18) {
                Ring(parts: model.memoryParts.filter { $0.id != .free }.map { .init(fraction: $0.fraction, color: color($0.id)) }, size: 88, width: 7) {
                    Text(model.memory.text).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                }
                .accessibilityHidden(true)
                VStack(spacing: 5) { ForEach(model.memoryParts) { Legend(color: color($0.id), title: $0.title, value: $0.text) } }
            }
        }
    }

    private func color(_ part: SummaryModel.MemoryKind) -> Color {
        switch part {
        case .apps: Theme.load
        case .wired: Theme.second
        case .compressed: Theme.third
        case .free: .primary.opacity(0.2)
        }
    }

    @ViewBuilder private var batteryGraph: some View {
        header(slot.flatMap { slot in model.batteryHistory.map { BatteryBars.describe(slot, $0.range) } } ?? "Last 24 hours", .battery)
        if let history = model.batteryHistory, !history.isEmpty {
            BatteryBars(history: history, height: 60, hovered: $slot).equatable()
            HStack(spacing: 18) {
                Legend(color: Theme.second, title: "On battery")
                Legend(color: Theme.load, title: "On power")
            }
        } else {
            Text("Battery history fills in while Therm is running.").foregroundStyle(.secondary)
        }
        divider
        HStack(alignment: .top) {
            Stat(value: model.batteryHealth.text, name: "Health")
            Stat(value: model.batteryCycles?.formatted() ?? Format.missing, name: "Cycles")
            if let watts = model.batteryWatts, abs(watts) >= 0.05 { Stat(value: Format.watts(abs(watts)), name: watts > 0 ? "Taking in" : "Using now") }
        }
    }

    @ViewBuilder private var networkGraph: some View {
        header(barHeader, .network)
        // At least 100 KB/s tall, so background chatter doesn't look like a download.
        BarStrip(columns: model.bars.map { .init(up: [$0.up], down: $0.down) }, colors: [Theme.second], downColor: Theme.load,
                 top: max(102_400, model.bars.compactMap(\.up).max() ?? 0), bottom: max(102_400, model.bars.compactMap(\.down).max() ?? 0), hovered: $bar)
            .equatable().frame(height: 62)
        HStack(spacing: 14) {
            Legend(color: Theme.second, title: shown == nil ? "Peak up" : "Up", value: shown.map { Format.rate($0.up) } ?? model.peakUp.text)
            Legend(color: Theme.load, title: shown == nil ? "Peak down" : "Down", value: shown.map { Format.rate($0.down) } ?? model.peakDown.text)
        }
        .font(.caption)
    }

    @ViewBuilder private var diskGraph: some View {
        header(barHeader, .disk)
        // At least 1 MB/s tall, for the same reason.
        BarStrip(columns: model.bars.map { .init(up: [$0.written], down: $0.read) }, colors: [Theme.second], downColor: Theme.load,
                 top: max(1_048_576, model.bars.compactMap(\.written).max() ?? 0), bottom: max(1_048_576, model.bars.compactMap(\.read).max() ?? 0), hovered: $bar)
            .equatable().frame(height: 62)
        HStack(spacing: 14) {
            Legend(color: Theme.second, title: "Write", value: shown.map { Format.rate($0.written) } ?? model.diskWrite.text)
            Legend(color: Theme.load, title: "Read", value: shown.map { Format.rate($0.read) } ?? model.diskRead.text)
        }
        .font(.caption)
    }
}

/// A number over its name, sharing a row evenly with others.
private struct Stat: View {
    let value: String
    let name: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.body.weight(.semibold)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .spoken(name, value == Format.missing ? "Unavailable" : value)
    }
}

/// The recent temperature against labeled levels and real time, so a short history doesn't look like a full one.
private struct HeatLine: View {
    let points: [SummaryModel.TrendPoint]
    let color: Color
    private static let span: TimeInterval = 900, height: CGFloat = 80

    var body: some View {
        let values = points.compactMap(\.temperature)
        if let lowest = values.min(), let highest = values.max(), let end = points.last?.date {
            let low = (lowest / 10).rounded(.down) * 10, high = max(low + 20, (highest / 10).rounded(.up) * 10)
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Drawing(value: points) { pen, size in
                        let plot = CGRect(x: 0, y: 5, width: size.width - 5, height: size.height - 10)
                        for level in 0...2 { pen.fill(CGRect(x: 0, y: plot.minY + plot.height * CGFloat(level) / 2 - 0.5, width: size.width, height: 1), Theme.hairline) }
                        pen.trend(points, in: plot, end.addingTimeInterval(-Self.span)...end, low...high, floor: size.height, color)
                    }
                    VStack {
                        Text("\(Int(high))°"); Spacer(); Text("\(Int((low + high) / 2))°"); Spacer(); Text("\(Int(low))°")
                    }
                    .monospacedDigit()
                }
                .frame(height: Self.height)
                HStack { Text("15 min ago"); Spacer(); Text("Now") }.padding(.trailing, 28)
            }
            .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("No temperature recorded yet").foregroundStyle(.secondary)
        }
    }
}

// MARK: Tiles

// Each one compares what it shows and nothing else, so a new reading redraws only the cards whose words or numbers changed.
// Their sizes are fixed too, so a new number never lays out the panel again.

private struct Chevron: View {
    let open: Bool
    var body: some View {
        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(open ? .primary : .secondary)
    }
}

private struct TileTitle: View {
    let name: String
    let symbol: String
    let open: Bool
    var body: some View {
        HStack(spacing: 4) {
            Label(name, systemImage: symbol).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Chevron(open: open)
        }
    }
}

private struct PercentTile: View, @MainActor Equatable {
    let card: SummaryCard
    let name, symbol, text: String
    let fraction: Double
    let detail, spoken: String
    let open: Bool
    let toggle: (SummaryCard) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.card == b.card && a.text == b.text && a.fraction == b.fraction && a.detail == b.detail && a.spoken == b.spoken && a.open == b.open
    }

    var body: some View {
        TileFrame(card: card, name: name, spoken: spoken, open: open, toggle: toggle) {
            VStack(alignment: .leading, spacing: 5) {
                TileTitle(name: name, symbol: symbol, open: open)
                Text(text).font(.title2.weight(.semibold)).monospacedDigit().steady()
                Meter(fraction: fraction, color: Theme.load)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).steady()
            }
        }
    }
}

private struct NetworkTile: View, @MainActor Equatable {
    let down, up, spoken: String
    let open: Bool
    let toggle: (SummaryCard) -> Void

    static func == (a: Self, b: Self) -> Bool { a.down == b.down && a.up == b.up && a.spoken == b.spoken && a.open == b.open }

    var body: some View {
        TileFrame(card: .network, name: "Network", spoken: spoken, open: open, toggle: toggle) {
            VStack(alignment: .leading, spacing: 5) {
                TileTitle(name: "Network", symbol: "network", open: open)
                Label(down, systemImage: "arrow.down").steady()
                Label(up, systemImage: "arrow.up").steady()
            }
            .font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
}

private struct DiskTile: View, @MainActor Equatable {
    let text, spoken: String
    let open: Bool
    let toggle: (SummaryCard) -> Void

    static func == (a: Self, b: Self) -> Bool { a.text == b.text && a.spoken == b.spoken && a.open == b.open }

    var body: some View {
        TileFrame(card: .disk, name: "Startup disk", spoken: spoken, open: open, toggle: toggle) {
            HStack(spacing: 6) {
                Label("Disk", systemImage: "internaldrive").foregroundStyle(.secondary)
                Text(text).fontWeight(.semibold).monospacedDigit().steady(.trailing)
                Chevron(open: open)
            }
        }
    }
}

private struct TemperatureTile: View, @MainActor Equatable {
    let text, caption, spoken: String
    let points: [SummaryModel.TrendPoint]
    let open: Bool
    let toggle: (SummaryCard) -> Void

    static func == (a: Self, b: Self) -> Bool { a.text == b.text && a.caption == b.caption && a.open == b.open && a.points == b.points }

    var body: some View {
        TileFrame(card: .temperatures, name: "CPU hottest zone", spoken: spoken, open: open, toggle: toggle) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text).font(.system(size: 46, weight: .semibold)).monospacedDigit().steady()
                    Text(caption).font(.callout).foregroundStyle(.secondary)
                }
                Sparkline(points: points, color: Theme.temperature).frame(width: 128, height: 50)
            }
            .overlay(alignment: .topTrailing) { Chevron(open: open) }
        }
    }
}

private struct Explanation: View, Equatable {
    let text: String
    let state: ThermalState?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: state.symbol).foregroundStyle(state.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                Text("macOS thermal state: \(Format.thermalState(state).lowercased())").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tile()
        .accessibilityElement(children: .combine)
    }
}

private struct AppRow: View, @MainActor Equatable {
    let process: SummaryModel.Process

    static func == (a: Self, b: Self) -> Bool {
        // The bar is 60 points long, and its length also depends on the busiest app.
        a.process.id == b.process.id && a.process.name == b.process.name && a.process.text == b.process.text && (a.process.share * 60).rounded() == (b.process.share * 60).rounded()
    }

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(image: AppIcons.shared.icon(process))
            Text(process.name).lineLimit(1).truncationMode(.middle).steady()
            Meter(fraction: process.share, color: Theme.load).frame(width: 60)
            Text(process.text).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
        .frame(height: 16)
        .spoken(process.name, process.text)
    }
}

private struct TileFrame<Content: View>: View {
    let card: SummaryCard
    let name, spoken: String
    let open: Bool
    let toggle: (SummaryCard) -> Void
    @ViewBuilder let content: Content
    var body: some View {
        Button { toggle(card) } label: { content.spoken(name, spoken) }
            .buttonStyle(TileButton(open: open))
            .accessibilityHint(open ? "Hides the graph" : "Shows the graph")
            .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// A card that can be pressed. The one whose graph is showing keeps a colored outline.
private struct TileButton: ButtonStyle {
    let open: Bool
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.tile()
            .overlay {
                RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(open ? Theme.load : Theme.hairline, lineWidth: 1)
                    .opacity(open || hovering || configuration.isPressed ? 1 : 0)
            }
            .contentShape(.rect(cornerRadius: Theme.corner))
            .onHover { hovering = $0 }
    }
}

private extension View {
    /// Takes the width on offer, whatever the text inside says.
    func steady(_ edge: Alignment = .leading) -> some View { frame(maxWidth: .infinity, alignment: edge) }

    func tile() -> some View {
        padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.panel, in: .rect(cornerRadius: Theme.corner))
    }
}
