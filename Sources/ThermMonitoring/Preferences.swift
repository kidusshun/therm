import Foundation

public enum SamplingProfile: String, Codable, Sendable { case normal, batterySaver }
public enum TemperatureUnit: String, Codable, CaseIterable, Sendable {
    case system, celsius, fahrenheit

    public var usesFahrenheit: Bool {
        switch self {
        case .system: UnitTemperature(forLocale: .current) == .fahrenheit
        case .celsius: false
        case .fahrenheit: true
        }
    }

    /// Asking macOS is slow, so settle the answer once before converting many values.
    public var resolved: TemperatureUnit { usesFahrenheit ? .fahrenheit : .celsius }
}
public enum MenuBarMetric: String, Codable, CaseIterable, Sendable { case cpuTemperature, cpuUsage, memory, network, battery }
/// The parts of the menu-bar panel, in the order they appear.
public enum SummaryCard: String, Codable, CaseIterable, Sendable { case temperatures, cpu, apps, battery, memory, network, disk }
public struct MonitoringPreferences: Codable, Equatable, Sendable {
    public var samplingProfile: SamplingProfile = .normal
    public var temperatureUnit: TemperatureUnit = .system
    public var menuBarMetrics: [MenuBarMetric] = [.cpuTemperature, .cpuUsage]
    /// A small name above each menu-bar reading.
    public var menuBarLabels = true
    public var hiddenCards: Set<SummaryCard> = []
    public var notificationsEnabled = false
    public var alertRules = AlertRule.defaults
    public init() {}

    /// Reads each setting on its own, so one added or damaged field never resets the others.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        samplingProfile = (try? values.decode(SamplingProfile.self, forKey: .samplingProfile)) ?? samplingProfile
        temperatureUnit = (try? values.decode(TemperatureUnit.self, forKey: .temperatureUnit)) ?? temperatureUnit
        menuBarMetrics = (try? values.decode([MenuBarMetric].self, forKey: .menuBarMetrics)) ?? menuBarMetrics
        menuBarLabels = (try? values.decode(Bool.self, forKey: .menuBarLabels)) ?? menuBarLabels
        hiddenCards = (try? values.decode(Set<SummaryCard>.self, forKey: .hiddenCards)) ?? hiddenCards
        notificationsEnabled = (try? values.decode(Bool.self, forKey: .notificationsEnabled)) ?? notificationsEnabled
        let saved = ((try? values.decode([Readable<AlertRule>].self, forKey: .alertRules)) ?? []).compactMap(\.value)
        alertRules = AlertRule.defaults.map { rule in saved.first { $0.id == rule.id } ?? rule }
    }
}

/// One item of a list, or nothing if this version can't read it.
private struct Readable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

public struct AlertRule: Codable, Equatable, Identifiable, Sendable {
    public enum ID: String, Codable, Sendable {
        case highCPU, thermalPressure, memoryPressure, lowDisk, lowBattery, temperature
        var needsThreshold: Bool { self != .thermalPressure && self != .memoryPressure }
    }
    public let id: ID
    public var enabled: Bool
    public var threshold: Double?
    public var sustainedSeconds: TimeInterval
    public var cooldownSeconds: TimeInterval
    public init(id: ID, enabled: Bool, threshold: Double?, sustainedSeconds: TimeInterval, cooldownSeconds: TimeInterval = 600) {
        self.id = id; self.enabled = enabled; self.threshold = threshold
        self.sustainedSeconds = sustainedSeconds; self.cooldownSeconds = cooldownSeconds
    }
    public static let defaults: [Self] = [
        .init(id: .highCPU, enabled: true, threshold: 80, sustainedSeconds: 30),
        .init(id: .thermalPressure, enabled: true, threshold: nil, sustainedSeconds: 10),
        .init(id: .memoryPressure, enabled: true, threshold: nil, sustainedSeconds: 30),
        .init(id: .lowDisk, enabled: true, threshold: 10 * 1_073_741_824, sustainedSeconds: 0),
        .init(id: .lowBattery, enabled: true, threshold: 20, sustainedSeconds: 0),
        .init(id: .temperature, enabled: false, threshold: nil, sustainedSeconds: 30)
    ]
}

public struct Incident: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let ruleID: AlertRule.ID
    public let startedAt: SampleTime
    public let recoveredAt: SampleTime?
    public let peakValue: Double?
    public let processes: [ProcessUsage]
    public init(id: UUID, ruleID: AlertRule.ID, startedAt: SampleTime, recoveredAt: SampleTime?,
                peakValue: Double?, processes: [ProcessUsage]) {
        self.id = id; self.ruleID = ruleID; self.startedAt = startedAt; self.recoveredAt = recoveredAt
        self.peakValue = peakValue; self.processes = Array(processes.prefix(5))
    }
}
