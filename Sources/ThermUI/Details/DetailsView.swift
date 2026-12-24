import SwiftUI
import ThermMonitoring

/// Everything Therm knows about one part of the Mac, with 24 hours to look back through.
struct DetailsView: View {
    @Bindable var details: DetailsModel
    let openSettings: () -> Void
    private var app: AppModel { details.app }
    private var tokens: StyleTokens { app.style.tokens }

    var body: some View {
        SidebarShell(items: DetailSection.allCases, selection: $details.section, tokens: tokens) { section in
            HStack {
                Label(section.title, systemImage: section.symbol)
                Spacer(minLength: 4)
                Text(sidebarValue(section)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } page: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(details.section.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if details.section != .incidents {
                        Picker("Range", selection: $details.range) {
                            ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                .frame(height: 52).padding(.horizontal, 26)
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if let problem = app.historyProblem { HistoryProblem(problem: problem, app: app, tokens: tokens) }
                        if let summary = app.summary { page(summary) }
                    }
                    .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 28)
                    .frame(maxWidth: 900, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 500)
        .task(id: details.query) { await details.follow() }
    }

    private func sidebarValue(_ section: DetailSection) -> String {
        guard let summary = app.summary else { return "" }
        switch section {
        case .cpu: return summary.cpuLoad.text
        case .memory: return summary.memory.text
        case .sensors: return summary.cpuTemperature.text
        case .battery: return summary.battery.text
        case .network: return summary.networkDown.text
        case .disk: return summary.diskFree.text
        case .incidents: return app.incidents.isEmpty ? "" : app.incidents.count.formatted()
        }
    }

    @ViewBuilder private func page(_ summary: SummaryModel) -> some View {
        let snapshot = app.snapshot.invalidatingExpired(at: ProcessInfo.processInfo.systemUptime)
        let unit = app.preferences.temperatureUnit
        switch details.section {
        case .cpu:
            chart("CPU load", summary.cpuLoad, .cpuLoad, .percent, tokens.load)
            AppsPanel(details: details, summary: summary, tokens: tokens)
            CPUFacts(cpu: snapshot.cpu, tokens: tokens)
        case .memory:
            chart("Memory used", summary.memory, .memoryUsed, .percent, tokens.load)
            if details.pin != nil { AppsPanel(details: details, summary: summary, tokens: tokens) }
            MemoryFacts(memory: snapshot.memory, tokens: tokens)
        case .sensors:
            SensorsPage(details: details, summary: summary, snapshot: snapshot, tokens: tokens)
        case .battery:
            chart("Charge", summary.battery, .batteryCharge, .percent, tokens.load)
            chart("Battery temperature", summary.batteryTemperature, .batteryTemperature, .temperature(unit, 10...50), tokens.temperature, height: 120)
            if details.pin != nil { AppsPanel(details: details, summary: summary, tokens: tokens) }
            BatteryFacts(battery: snapshot.battery, health: snapshot.batteryHealth, summary: summary, tokens: tokens)
        case .network:
            chart("Download", summary.networkDown, .networkReceive, .rate, tokens.load, height: 140)
            chart("Upload", summary.networkUp, .networkTransmit, .rate, tokens.load, height: 140)
            if details.pin != nil { AppsPanel(details: details, summary: summary, tokens: tokens) }
            NetworkFacts(network: snapshot.network, tokens: tokens)
        case .disk:
            DiskFacts(capacity: snapshot.diskCapacity, tokens: tokens)
            chart("Reading", summary.diskRead, .diskRead, .rate, tokens.load, height: 140)
            chart("Writing", summary.diskWrite, .diskWrite, .rate, tokens.load, height: 140)
            if details.pin != nil { AppsPanel(details: details, summary: summary, tokens: tokens) }
        case .incidents:
            IncidentsPage(details: details, tokens: tokens, openSettings: openSettings)
        }
    }

    private func chart(_ title: String, _ now: SummaryModel.Reading, _ metric: HistoryMetric, _ scale: ChartScale, _ color: Color, height: CGFloat = 170) -> some View {
        HistoryChart(title: title, now: now, key: metric.key, scale: scale, color: color, details: details, tokens: tokens, height: height)
    }
}

/// The busiest apps now, or at the moment picked on a chart.
struct AppsPanel: View {
    let details: DetailsModel
    let summary: SummaryModel
    let tokens: StyleTokens

    private struct Row: Identifiable { let id: String; let name: String; let percent: Double }
    private var rows: [Row] {
        if let pin = details.pin { return (pin.moment?.apps ?? []).map { .init(id: "\($0.id)", name: $0.name, percent: $0.cpuPercent) } }
        return summary.processes.map { .init(id: $0.id, name: $0.name, percent: $0.percent) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if details.pin != nil {
                    Button("Back to now") { details.unpin() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                } else {
                    Text("Share of one core").font(.callout).foregroundStyle(.secondary).help(coreShareHelp)
                }
            }
            if let state = details.pin?.moment?.thermalState {
                HStack(spacing: 6) {
                    Image(systemName: ThermalState?.some(state).symbol).foregroundStyle(ThermalState?.some(state).color)
                    Text("macOS thermal state: \(Format.thermalState(state).lowercased())")
                }
                .accessibilityElement(children: .combine)
            }
            if rows.isEmpty {
                Text(details.pin == nil ? summary.processNote ?? "No busy apps right now" : "No app activity was recorded at that moment.").foregroundStyle(.secondary)
            } else {
                let scale = max(100, rows.map(\.percent).max() ?? 0)
                RowStack(tokens: tokens) {
                    ForEach(rows) { FactRow(title: $0.name, value: Format.percent($0.percent), fraction: $0.percent / scale, color: tokens.load) }
                }
            }
            Text(details.pin == nil ? "Click the chart to see which apps were busy at that moment."
                : "These apps were busy then. That doesn’t prove one of them caused the change.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var title: String {
        guard let pin = details.pin else { return "Busiest apps now" }
        return "Busiest apps at \(HistoryChart.time(pin.date))"
    }
}

/// Said once, with the only action that helps. Live readings keep working underneath.
struct HistoryProblem: View {
    let problem: HistoryError
    let app: AppModel
    let tokens: StyleTokens
    @State private var confirming = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThermalState?.some(.fair).color)
            VStack(alignment: .leading, spacing: 3) {
                Text(text)
                Text("Live readings aren’t affected.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Start new history…") { confirming = true }
        }
        .padding(12).background(tokens.panel, in: .rect(cornerRadius: tokens.corner))
        .confirmationDialog("Replace the stored history?", isPresented: $confirming) {
            Button("Replace history", role: .destructive) { Task { await app.rebuildHistory() } }
        } message: { Text("The old file is deleted and Therm starts recording again. Settings are kept.") }
    }

    private var text: String {
        switch problem {
        case .damaged: "The history file is damaged, so past readings can’t be shown."
        case .newerVersion: "This history was written by a newer version of Therm."
        case .unavailable(let reason): "History can’t be stored right now (\(reason))."
        }
    }
}
