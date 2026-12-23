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
}
public enum MenuBarMetric: String, Codable, CaseIterable, Sendable { case cpuTemperature, cpuUsage, memory, network }
public struct MonitoringPreferences: Codable, Equatable, Sendable {
    public var samplingProfile: SamplingProfile = .normal
    public var temperatureUnit: TemperatureUnit = .system
    public var menuBarMetrics: [MenuBarMetric] = [.cpuTemperature, .cpuUsage]
    public var notificationsEnabled = false
    public var loginStartupEnabled = false
    public init() {}
}

public struct AlertRule: Codable, Equatable, Identifiable, Sendable {
    public enum ID: String, Codable, Sendable { case highCPU, thermalPressure, memoryPressure, lowDisk, lowBattery, temperature }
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
