import SwiftUI
import ThermMonitoring

/// Shown in place of a table when there is nothing to list, always with the reason.
private struct Unavailable: View {
    let status: MetricAvailability
    var body: some View { Text(Format.note(status) ?? "Waiting for a reading").foregroundStyle(.secondary) }
}

struct CPUFacts: View {
    let cpu: MetricReading<CPUUsage>
    let tokens: StyleTokens

    var body: some View {
        if let cpu = cpu.value {
            PageSection(title: "Cores", note: "\(cpu.perCorePercent.count) cores") {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(cpu.perCorePercent.enumerated()), id: \.offset) { index, load in
                        VStack(spacing: 5) {
                            GeometryReader { box in
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: min(5, tokens.corner)).fill(tokens.panel)
                                    RoundedRectangle(cornerRadius: min(5, tokens.corner)).fill(tokens.load)
                                        .frame(height: max(2, box.size.height * min(1, max(0, load / 100))))
                                }
                            }
                            .frame(height: 64)
                            Text("\(index + 1)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .help("Core \(index + 1): \(Format.percent(load))")
                    }
                }
                .spoken("Load per core", cpu.perCorePercent.enumerated().map { "core \($0.offset + 1), \(Format.percent($0.element))" }.joined(separator: "; "))
            }
            PageSection(title: "Load") {
                RowStack(tokens: tokens) {
                    FactRow(title: "Apps", value: Format.percent(cpu.userPercent), fraction: cpu.userPercent / 100, color: tokens.load)
                    FactRow(title: "macOS", value: Format.percent(cpu.systemPercent), fraction: cpu.systemPercent / 100, color: tokens.load)
                    FactRow(title: "Load average over 1, 5 and 15 minutes",
                            value: cpu.loadAverages.isEmpty ? Format.missing : cpu.loadAverages.map { $0.formatted(.number.precision(.fractionLength(1))) }.joined(separator: "   "))
                    FactRow(title: "Time since restart", value: Format.duration(cpu.uptimeSeconds))
                }
            }
        }
    }
}

struct MemoryFacts: View {
    let memory: MetricReading<MemoryUsage>
    let tokens: StyleTokens

    var body: some View {
        PageSection(title: "What is using it", note: memory.value.map { "\(Format.bytes(Double($0.totalBytes))) installed" }) {
            if let memory = memory.value {
                RowStack(tokens: tokens) {
                    row("Apps", memory.appBytes, memory)
                    row("Wired, always kept in memory", memory.wiredBytes, memory)
                    row("Compressed", memory.compressedBytes, memory)
                    row("Cached files, freed when needed", memory.cachedBytes, memory)
                    FactRow(title: "Swap on disk", value: memory.swap.map { Format.bytes(Double($0.usedBytes)) } ?? Format.note(memory.swapAvailability) ?? Format.missing)
                    FactRow(title: "Memory pressure", value: pressure(memory))
                }
            } else { Unavailable(status: memory.availability) }
        }
    }

    private func row(_ title: String, _ bytes: UInt64, _ memory: MemoryUsage) -> some View {
        FactRow(title: title, value: Format.bytes(Double(bytes)), fraction: Double(bytes) / Double(max(1, memory.totalBytes)), color: tokens.load)
    }

    private func pressure(_ memory: MemoryUsage) -> String {
        switch memory.pressure {
        case .normal: "Normal"
        case .warning: "Raised"
        case .critical: "Critical"
        case nil: Format.note(memory.pressureAvailability) ?? Format.missing
        }
    }
}

struct SensorsPage: View {
    @Bindable var details: DetailsModel
    let summary: SummaryModel
    let snapshot: MetricSnapshot
    let tokens: StyleTokens

    private var unit: TemperatureUnit { details.app.preferences.temperatureUnit }
    private var sensors: [SensorReading] { snapshot.sensors.value ?? [] }
    private var selected: SensorReading? { sensors.first { $0.historyKey == details.sensor } }

    var body: some View {
        if let selected {
            HistoryChart(title: Self.name(selected), now: reading(selected), key: details.sensor, scale: scale(selected),
                         color: selected.location == .fan ? tokens.load : tokens.temperature, details: details, tokens: tokens)
        } else {
            HistoryChart(title: "CPU hottest zone", now: summary.cpuTemperature, key: details.sensor, scale: .temperature(unit, 20...100),
                         color: tokens.temperature, details: details, tokens: tokens)
        }
        ThermalBadge(model: summary)
        AppsPanel(details: details, summary: summary, tokens: tokens)
        PageSection(title: "Sensors", note: sensors.isEmpty ? nil : "Peak, \(details.range.spoken.lowercased())") {
            if sensors.isEmpty { Unavailable(status: snapshot.sensors.availability) } else {
                RowStack(tokens: tokens) {
                    row("CPU hottest zone", HistoryMetric.cpuTemperature.key, summary.cpuTemperature.text, .temperature(unit, 20...100))
                    ForEach(sensors) { row(Self.name($0), $0.historyKey, reading($0).text, scale($0)) }
                }
            }
            Text("Therm reads zones on the chip, not single cores. Their positions come from sensor names Apple doesn’t document, so treat them as approximate.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ name: String, _ key: String, _ value: String, _ scale: ChartScale) -> some View {
        Button { details.sensor = key } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line").opacity(details.sensor == key ? 1 : 0).foregroundStyle(tokens.temperature).accessibilityHidden(true)
                Text(name).fontWeight(details.sensor == key ? .semibold : .regular)
                Spacer(minLength: 8)
                Text(value).frame(width: 90, alignment: .trailing)
                Text(scale.text(details.sensorPeaks[key]?.value)).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
            }
            .monospacedDigit().contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Show \(name) on the chart")
        .accessibilityLabel(name)
        .accessibilityValue("\(value == Format.missing ? "Unavailable" : value), peak \(scale.text(details.sensorPeaks[key]?.value))")
        .accessibilityAddTraits(details.sensor == key ? .isSelected : [])
    }

    private func scale(_ sensor: SensorReading) -> ChartScale {
        sensor.location == .fan ? .revolutions : .temperature(unit, sensor.location == .battery ? 10...50 : 20...100)
    }

    private func reading(_ sensor: SensorReading) -> SummaryModel.Reading {
        .init(text: scale(sensor).text(sensor.measurement.value), value: sensor.measurement.value, status: sensor.measurement.availability)
    }

    /// “CPU thermal zone (Tp01)” becomes “CPU zone Tp01”.
    static func name(_ sensor: SensorReading) -> String {
        sensor.label.replacingOccurrences(of: "thermal zone (", with: "zone ").replacingOccurrences(of: ")", with: "")
    }
}

struct BatteryFacts: View {
    let battery: MetricReading<BatteryUsage>
    let health: MetricReading<BatteryHealth>
    let summary: SummaryModel
    let tokens: StyleTokens

    var body: some View {
        PageSection(title: "Battery") {
            if let battery = battery.value {
                RowStack(tokens: tokens) {
                    FactRow(title: "Status", value: summary.batteryDetail)
                    FactRow(title: "Power from", value: source(battery.powerSource))
                    FactRow(title: "Temperature", value: summary.batteryTemperature.text)
                    FactRow(title: "Health, compared with new", value: health.value?.healthPercent.map(Format.percent) ?? note)
                    FactRow(title: "Charge cycles", value: health.value?.cycleCount?.formatted() ?? note)
                }
            } else { Unavailable(status: battery.availability) }
        }
    }

    private var note: String { Format.note(health.availability) ?? Format.missing }
    private func source(_ source: PowerSource) -> String {
        switch source {
        case .battery: "Battery"
        case .external: "Power adapter"
        case .unknown: "Unknown"
        }
    }
}

struct NetworkFacts: View {
    let network: MetricReading<NetworkUsage>
    let tokens: StyleTokens

    /// Wi-Fi and Ethernet first. A fixed order, so rows do not jump as traffic changes.
    private var interfaces: [NetworkInterfaceUsage] {
        (network.value?.interfaces ?? []).filter { !$0.isLoopback }.sorted {
            let (first, second) = ($0.name.hasPrefix("en"), $1.name.hasPrefix("en"))
            return first == second ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : first
        }
    }

    var body: some View {
        PageSection(title: "Interfaces", note: "Down and up") {
            if network.value == nil { Unavailable(status: network.availability) } else {
                let active = interfaces.filter(\.isActive)
                if active.isEmpty { Text("No active network").foregroundStyle(.secondary) } else {
                    RowStack(tokens: tokens) {
                        ForEach(active) { interface in
                            HStack(spacing: 12) {
                                Text(interface.name)
                                Spacer(minLength: 8)
                                Text(Format.rate(interface.rates?.readBytesPerSecond)).frame(width: 100, alignment: .trailing)
                                Text(Format.rate(interface.rates?.writeBytesPerSecond)).frame(width: 100, alignment: .trailing)
                            }
                            .monospacedDigit()
                            .spoken(interface.name, interface.rates.map { "\(Format.rate($0.readBytesPerSecond)) down, \(Format.rate($0.writeBytesPerSecond)) up" }
                                    ?? Format.note(interface.availability) ?? "Unavailable")
                        }
                    }
                }
            }
            Text("Therm measures how much is moving, never where it goes.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

struct DiskFacts: View {
    let capacity: MetricReading<DiskCapacity>
    let tokens: StyleTokens

    var body: some View {
        PageSection(title: "Startup disk", note: capacity.value.map { "\(Format.bytes(Double($0.totalBytes))) in total" }) {
            if let disk = capacity.value {
                let used = Double(disk.totalBytes) - Double(disk.availableBytes)
                VStack(alignment: .leading, spacing: 8) {
                    Meter(fraction: used / Double(max(1, disk.totalBytes)), color: tokens.load, height: 10)
                    HStack {
                        Text("\(Format.bytes(used)) used")
                        Spacer()
                        Text("\(Format.bytes(Double(disk.availableBytes))) free")
                    }
                    .monospacedDigit().foregroundStyle(.secondary)
                }
                .spoken("Startup disk", "\(Format.bytes(used)) used, \(Format.bytes(Double(disk.availableBytes))) free")
            } else { Unavailable(status: capacity.availability) }
        }
    }
}

struct IncidentsPage: View {
    let details: DetailsModel
    let tokens: StyleTokens
    let openSettings: () -> Void
    private var app: AppModel { details.app }

    var body: some View {
        if app.incidents.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("No incidents in the last 24 hours").font(.headline)
                Text("Therm records one here when a condition you’ve chosen lasts long enough, whether or not notifications are on.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            RowStack(tokens: tokens) {
                ForEach(app.incidents) { incident in
                    Button { Task { await details.show(incident) } } label: { row(incident) }
                        .buttonStyle(.plain).help("Show this moment on the chart")
                }
            }
        }
        Button("Choose what counts as an incident…", action: openSettings)
    }

    private func row(_ incident: StoredIncident) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: incident.rule.symbol).frame(width: 20)
                .foregroundStyle(incident.recoveredAt == nil ? ThermalState?.some(.serious).color : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(incident.rule.title).fontWeight(.medium)
                Text(facts(incident)).foregroundStyle(.secondary)
                if !incident.apps.isEmpty {
                    Text("Busiest then: " + incident.apps.prefix(3).map(\.name).joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func facts(_ incident: StoredIncident) -> String {
        let start = incident.startedAt.formatted(date: Calendar.current.isDateInToday(incident.startedAt) ? .omitted : .abbreviated, time: .shortened)
        let length = incident.recoveredAt.map { end in
            let seconds = end.timeIntervalSince(incident.startedAt)
            return seconds < 60 ? "less than a minute" : Format.duration(seconds)
        }
        return [start, length ?? "still going on", incident.rule.extreme(incident.peakValue, unit: app.preferences.temperatureUnit)].compactMap(\.self).joined(separator: " · ")
    }
}
