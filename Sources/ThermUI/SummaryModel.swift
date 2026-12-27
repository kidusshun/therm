import Foundation
import ThermMonitoring

/// Everything a summary needs, already formatted. Every interface style renders this same value.
public struct SummaryModel: Equatable, Sendable {
    public struct Reading: Equatable, Sendable {
        public let text: String
        public let value: Double?
        public let status: MetricAvailability
        public var isAvailable: Bool { value != nil }
        /// Why there is no value, in words.
        public var note: String? { isAvailable ? nil : Format.note(status) }
        /// Never reads out a bare dash.
        public var spoken: String { isAvailable ? text : (note ?? "Unavailable") }
    }
    public struct Process: Equatable, Identifiable, Sendable {
        public let id: String
        public let pid: Int32
        public let name: String
        public let percent: Double
        public let text: String
        /// Length of the bar, against the busiest process or one full core, whichever is larger.
        public let share: Double
    }
    public struct Fan: Equatable, Identifiable, Sendable {
        public let id: String
        public let label: String
        public let reading: Reading
    }
    /// Fifteen seconds of the recent trend. Bars start on round times, so they never shift under the pointer.
    public struct Bar: Equatable, Identifiable, Sendable {
        public static let length = 15, count = 60
        public let id: Int
        public let apps, system, down, up: Double?
        public var date: Date { Date(timeIntervalSince1970: Double(id * Self.length)) }
        public var load: Double? { apps.map { $0 + (system ?? 0) } }
    }
    public enum MemoryKind: String, Sendable { case apps, wired, compressed, free }
    public struct MemoryPart: Equatable, Identifiable, Sendable {
        public let id: MemoryKind
        public let text: String
        public let fraction: Double
        public var title: String {
            switch id {
            case .apps: "Apps"
            case .wired: "Wired"
            case .compressed: "Compressed"
            case .free: "Free"
            }
        }
    }
    public struct TrendPoint: Equatable, Sendable {
        public let date: Date
        public let temperature: Double?
        public let load: Double?
    }

    public let unit: TemperatureUnit
    public let cpuTemperature, gpuTemperature, batteryTemperature: Reading
    public let cpuLoad, memory, battery, diskFree: Reading
    public let networkDown, networkUp, diskRead, diskWrite: Reading
    public let memoryDetail, batteryDetail, diskDetail: String
    public let thermalState: ThermalState?
    public let thermalText: String
    public let cores: [Double]
    public let coreKinds: [CoreKind]
    public let appsLoad, systemLoad: Reading
    public let bars: [Bar]
    public let peakDown, peakUp: Reading
    public let memoryParts: [MemoryPart]
    public let batteryHealth: Reading
    public let batteryCycles: Int?
    public let batteryPower: String?
    public let onPower: Bool?
    public let batteryHistory: BatteryHistory?
    public let diskUsed: Double?
    public let byMemory: [Process]
    public let cards: [SummaryCard]
    public let fans: [Fan]
    public let processes: [Process]
    public let processNote: String?
    public let trend: [TrendPoint]
    public let peakTemperature, peakLoad: Reading
    public let explanation: String
    public let activeIncidents: [String]

    /// Names the headline temperature, and says why when it is missing.
    public var temperatureCaption: String { cpuTemperature.note.map { "CPU temperature: \($0.lowercased())" } ?? "CPU hottest zone" }

    public init(snapshot raw: MetricSnapshot, recent: RecentHistory = .init(), explanation: String,
                activeIncidents: [String] = [], unit: TemperatureUnit = .system,
                batteryHistory: BatteryHistory? = nil, hiddenCards: Set<SummaryCard> = [],
                at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let snapshot = raw.invalidatingExpired(at: uptime)
        let values = snapshot.numericValues(at: uptime)
        func reading(_ value: Double?, _ status: MetricAvailability, _ text: (Double?) -> String) -> Reading {
            Reading(text: text(value), value: value, status: value == nil && status == .available ? .missing : status)
        }
        let unit = unit.resolved
        let degrees: (Double?) -> String = { Format.temperature($0, unit: unit) }

        self.unit = unit
        cpuTemperature = reading(values[.cpuTemperature], Self.sensorStatus(snapshot) { $0.location == .cpuZone && $0.useForDefaultCPU }, degrees)
        gpuTemperature = reading(values[.gpuTemperature], Self.sensorStatus(snapshot) { $0.location == .gpuZone }, degrees)
        batteryTemperature = reading(values[.batteryTemperature], snapshot.battery.availability, degrees)
        cpuLoad = reading(values[.cpuLoad], snapshot.cpu.availability, Format.percent)
        memory = reading(values[.memoryUsed], snapshot.memory.availability, Format.percent)
        battery = reading(values[.batteryCharge], snapshot.battery.availability, Format.percent)
        diskFree = reading(values[.diskFree], snapshot.diskCapacity.availability, Format.bytes)
        let networkStatus = snapshot.network.value?.combinedAvailability ?? snapshot.network.availability
        networkDown = reading(values[.networkReceive], networkStatus, Format.rate)
        networkUp = reading(values[.networkTransmit], networkStatus, Format.rate)
        diskRead = reading(values[.diskRead], snapshot.diskIO.availability, Format.rate)
        diskWrite = reading(values[.diskWrite], snapshot.diskIO.availability, Format.rate)

        memoryDetail = snapshot.memory.value.map { "\(Format.bytes(Double($0.usedBytes))) of \(Format.bytes(Double($0.totalBytes)))" }
            ?? Format.note(snapshot.memory.availability) ?? ""
        batteryDetail = snapshot.battery.value.map(Self.batteryText) ?? Format.note(snapshot.battery.availability) ?? ""
        diskDetail = snapshot.diskCapacity.value.map { "free of \(Format.bytes(Double($0.totalBytes)))" }
            ?? Format.note(snapshot.diskCapacity.availability) ?? ""
        thermalState = snapshot.thermalState.value
        thermalText = Format.thermalState(thermalState)
        cores = snapshot.cpu.value?.perCorePercent ?? []
        coreKinds = snapshot.cpu.value?.coreKinds ?? []
        appsLoad = reading(snapshot.cpu.value?.userPercent, snapshot.cpu.availability, Format.percent)
        systemLoad = reading(snapshot.cpu.value?.systemPercent, snapshot.cpu.availability, Format.percent)
        bars = Self.bars(recent)
        peakDown = reading(recent.samples.compactMap { $0.values[.networkReceive] }.max(), .missing, Format.rate)
        peakUp = reading(recent.samples.compactMap { $0.values[.networkTransmit] }.max(), .missing, Format.rate)
        memoryParts = snapshot.memory.value.map(Self.parts) ?? []
        batteryHealth = reading(snapshot.batteryHealth.value?.healthPercent, snapshot.batteryHealth.availability, Format.percent)
        batteryCycles = snapshot.batteryHealth.value?.cycleCount
        batteryPower = snapshot.battery.value?.watts.flatMap(Self.powerText)
        onPower = snapshot.battery.value.flatMap { $0.powerSource == .unknown ? nil : $0.powerSource == .external }
        self.batteryHistory = batteryHistory
        diskUsed = snapshot.diskCapacity.value.map { 1 - Double($0.availableBytes) / Double(max(1, $0.totalBytes)) }
        cards = SummaryCard.allCases.filter { !hiddenCards.contains($0) }
        fans = (snapshot.sensors.value ?? []).filter { $0.location == .fan }.enumerated().map { index, sensor in
            Fan(id: sensor.id, label: "Fan \(index + 1)",
                reading: reading(sensor.measurement.currentValue(at: uptime), sensor.measurement.availability) {
                    $0.map { $0 < 1 ? "Off" : "\(Int($0).formatted()) rpm" } ?? Format.missing
                })
        }
        let top = (snapshot.processes.value?.entries ?? []).sorted { $0.cpuPercent > $1.cpuPercent }.prefix(5)
        let scale = max(100, top.first?.cpuPercent ?? 0)
        processes = top.map {
            Process(id: "\($0.id.pid)-\($0.id.startTime)", pid: $0.id.pid, name: $0.name, percent: $0.cpuPercent,
                    text: Format.percent($0.cpuPercent), share: min(1, max(0, $0.cpuPercent / scale)))
        }
        let largest = snapshot.processes.value?.byMemory ?? []
        let widest = Double(max(1, largest.first?.memoryBytes ?? 1))
        byMemory = largest.map {
            Process(id: "\($0.id.pid)-\($0.id.startTime)", pid: $0.id.pid, name: $0.name, percent: $0.cpuPercent,
                    text: Format.bytes(Double($0.memoryBytes)), share: Double($0.memoryBytes) / widest)
        }
        processNote = processes.isEmpty ? Format.note(snapshot.processes.availability).map { "App activity: \($0.lowercased())" } ?? "No busy apps right now" : nil

        var points = recent.samples.map {
            TrendPoint(date: $0.time.date, temperature: $0.values[.cpuTemperature].map { Format.display($0, unit: unit) },
                       load: $0.values[.cpuLoad])
        }
        // Break the line wherever sampling paused, so sleep never looks like a slow slope.
        for index in points.indices.dropFirst().reversed() where points[index].date.timeIntervalSince(points[index - 1].date) > 20 {
            points.insert(.init(date: points[index - 1].date.addingTimeInterval(1), temperature: nil, load: nil), at: index)
        }
        trend = points
        let hottest = recent.samples.compactMap { $0.values[.cpuTemperature] }.max()
        let busiest = recent.samples.compactMap { $0.values[.cpuLoad] }.max()
        peakTemperature = reading(hottest, .missing, degrees)
        peakLoad = reading(busiest, .missing, Format.percent)
        self.explanation = explanation
        self.activeIncidents = activeIncidents
    }

    static func bars(_ recent: RecentHistory) -> [Bar] {
        guard let latest = recent.samples.last?.time.date else { return [] }
        let slots = Dictionary(grouping: recent.samples) { Int($0.time.date.timeIntervalSince1970) / Bar.length }
        let last = Int(latest.timeIntervalSince1970) / Bar.length
        return (last - Bar.count + 1...last).map { index in
            func mean(_ metric: HistoryMetric) -> Double? {
                let values = (slots[index] ?? []).compactMap { $0.values[metric] }
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            let load = mean(.cpuLoad), system = mean(.cpuSystem)
            return Bar(id: index, apps: load.map { max(0, $0 - (system ?? 0)) }, system: system, down: mean(.networkReceive), up: mean(.networkTransmit))
        }
    }

    /// The same four parts that make up the memory ring.
    static func parts(_ memory: MemoryUsage) -> [MemoryPart] {
        let total = Double(max(1, memory.totalBytes))
        let used: [(MemoryKind, UInt64)] = [(.apps, memory.appBytes), (.wired, memory.wiredBytes), (.compressed, memory.compressedBytes)]
        let free = max(0, total - used.reduce(0) { $0 + Double($1.1) })
        return used.map { .init(id: $0.0, text: Format.bytes(Double($0.1)), fraction: Double($0.1) / total) }
            + [.init(id: .free, text: Format.bytes(free), fraction: free / total)]
    }

    /// Shown beside the status, which already says whether the battery is charging.
    static func powerText(_ watts: Double) -> String? {
        if abs(watts) < 0.05 { return nil }
        return watts > 0 ? "Taking in \(Format.watts(watts))" : "Using \(Format.watts(-watts))"
    }

    static func sensorStatus(_ snapshot: MetricSnapshot, where matches: (SensorReading) -> Bool) -> MetricAvailability {
        guard let sensors = snapshot.sensors.value else { return snapshot.sensors.availability }
        let statuses = sensors.filter(matches).map(\.measurement.availability)
        return [.available, .stale, .failed, .denied, .missing].first(where: statuses.contains) ?? .unsupported
    }

    static func batteryText(_ battery: BatteryUsage) -> String {
        switch battery.state {
        case .charging: return "Charging"
        case .full: return "Full"
        case .pluggedIn: return "Plugged in"
        case .discharging:
            return battery.remainingSeconds.map { "\(Format.duration($0)) left" } ?? "On battery"
        case .unknown: return battery.powerSource == .external ? "Plugged in" : "On battery"
        }
    }
}

public enum DetailSection: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, sensors, battery, network, disk, incidents
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .sensors: "Temperatures"
        case .battery: "Battery"
        case .network: "Network"
        case .disk: "Disk"
        case .incidents: "Incidents"
        }
    }
    public var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .sensors: "thermometer.medium"
        case .battery: "battery.75percent"
        case .network: "arrow.up.arrow.down"
        case .disk: "internaldrive"
        case .incidents: "bell"
        }
    }
}

/// What a summary can ask the app to do.
@MainActor public struct SummaryActions {
    public var openDetail: (DetailSection) -> Void
    public var openSettings: () -> Void
    public init(openDetail: @escaping (DetailSection) -> Void = { _ in }, openSettings: @escaping () -> Void = {}) {
        self.openDetail = openDetail; self.openSettings = openSettings
    }
}
