import AppKit
import SwiftUI
import ThermMonitoring

/// Everything Therm knows about one part of the Mac, with 24 hours to look back through.
struct DetailsView: View {
    @Bindable var details: DetailsModel
    let openSettings: () -> Void
    private var app: AppModel { details.app }

    var body: some View {
        SidebarShell(items: DetailSection.allCases, selection: $details.section) { section in
            HStack {
                Label(section.title, systemImage: section.symbol)
                Spacer(minLength: 4)
                SidebarValue(section: section, app: app)
            }
            .accessibilityElement(children: .combine)
        } page: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text(details.section.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if details.section == .battery {
                        Picker("Range", selection: $details.batteryRange) {
                            ForEach(BatteryRange.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    } else if details.section != .incidents {
                        Picker("Range", selection: $details.range) {
                            ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                .frame(height: 52).padding(.horizontal, 26)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let problem = app.historyProblem { HistoryProblem(problem: problem, app: app) }
                        DetailsPage(details: details, openSettings: openSettings)
                    }
                    .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 28)
                    .frame(maxWidth: 900, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 780, minHeight: 500)
        .task(id: details.query) { await details.follow() }
    }
}

// The two parts that read live values are views of their own. Read from the window's body, a new second would rebuild the sidebar list too.

private struct SidebarValue: View {
    let section: DetailSection
    let app: AppModel

    var body: some View { Text(text).monospacedDigit().foregroundStyle(.secondary).lineLimit(1) }

    private var text: String {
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
}

private struct DetailsPage: View {
    let details: DetailsModel
    let openSettings: () -> Void
    private var app: AppModel { details.app }

    var body: some View {
        if let summary = app.summary { page(summary) }
    }

    @ViewBuilder private func page(_ summary: SummaryModel) -> some View {
        let snapshot = app.snapshot.invalidatingExpired(at: ProcessInfo.processInfo.systemUptime)
        let unit = summary.unit
        switch details.section {
        case .cpu:
            HistoryChart(title: "CPU load", now: summary.cpuLoad, key: HistoryMetric.cpuLoad.key, scale: .percent, color: Theme.load, details: details,
                         part: (HistoryMetric.cpuSystem.key, "macOS", "Apps"))
            AppsPanel(details: details, summary: summary)
            CPUFacts(cpu: snapshot.cpu)
        case .memory:
            chart("Memory used", summary.memory, .memoryUsed, .percent, Theme.load)
            if details.pin != nil { AppsPanel(details: details, summary: summary) }
            MemoryFacts(memory: snapshot.memory, summary: summary)
        case .sensors:
            SensorsPage(details: details, summary: summary, snapshot: snapshot)
        case .battery:
            BatteryGauges(battery: snapshot.battery, summary: summary)
            BatteryHistoryCard(details: details)
            if details.pin != nil { AppsPanel(details: details, summary: summary) }
            chart("Battery temperature, last 24 hours", summary.batteryTemperature, .batteryTemperature, .temperature(unit, 10...50), Theme.temperature, height: 120)
        case .network:
            chart("Download", summary.networkDown, .networkReceive, .rate, Theme.load, height: 140)
            chart("Upload", summary.networkUp, .networkTransmit, .rate, Theme.load, height: 140)
            if details.pin != nil { AppsPanel(details: details, summary: summary) }
            NetworkFacts(network: snapshot.network)
        case .disk:
            DiskFacts(capacity: snapshot.diskCapacity)
            chart("Reading", summary.diskRead, .diskRead, .rate, Theme.load, height: 140)
            chart("Writing", summary.diskWrite, .diskWrite, .rate, Theme.load, height: 140)
            if details.pin != nil { AppsPanel(details: details, summary: summary) }
        case .incidents:
            IncidentsPage(details: details, openSettings: openSettings)
        }
    }

    private func chart(_ title: String, _ now: SummaryModel.Reading, _ metric: HistoryMetric, _ scale: ChartScale, _ color: Color, height: CGFloat = 170) -> some View {
        HistoryChart(title: title, now: now, key: metric.key, scale: scale, color: color, details: details, height: height)
    }
}

/// The busiest apps now, or at the moment picked on a chart.
struct AppsPanel: View {
    let details: DetailsModel
    let summary: SummaryModel

    private struct Row: Identifiable { let id: String; let name: String; let percent: Double; let icon: NSImage }
    private var rows: [Row] {
        if let pin = details.pin { return (pin.moment?.apps ?? []).map { .init(id: "\($0.id)", name: $0.name, percent: $0.cpuPercent, icon: AppIcons.shared.icon(named: $0.name)) } }
        return summary.processes.map { .init(id: $0.id, name: $0.name, percent: $0.percent, icon: AppIcons.shared.icon($0)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).foregroundStyle(Theme.load).accessibilityAddTraits(.isHeader)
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
                RowStack {
                    ForEach(rows) { FactRow(title: $0.name, value: Format.percent($0.percent), fraction: $0.percent / scale, color: Theme.load, icon: $0.icon) }
                }
            }
            Text(details.pin == nil ? "Click the chart to see which apps were busy at that moment."
                : "These apps were busy then. That doesn’t prove one of them caused the change.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .card(padding: 14)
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
        .padding(12).background(Theme.panel, in: .rect(cornerRadius: Theme.corner))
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
