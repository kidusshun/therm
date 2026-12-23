import Foundation
import Observation
import ThermMonitoring

/// Main-actor state for every window. Collection runs elsewhere and only hands over finished snapshots.
@MainActor @Observable
public final class AppModel {
    public var preferences: MonitoringPreferences {
        didSet {
            guard preferences != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(preferences), forKey: "Therm_preferences")
            preferencesChanged()
        }
    }
    public var style: InterfaceStyle {
        didSet { defaults.set(style.rawValue, forKey: "Therm_interfaceStyle") }
    }
    public private(set) var snapshot = MetricSnapshot(at: .now)
    public private(set) var recent = RecentHistory()
    /// Built only while something is on screen, so a closed panel costs nothing to draw.
    public private(set) var summary: SummaryModel?
    var visible = false { didSet { refreshSummary() } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var preferencesChanged: () -> Void = {}

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = defaults.data(forKey: "Therm_preferences").flatMap { try? JSONDecoder().decode(MonitoringPreferences.self, from: $0) } ?? .init()
        style = defaults.string(forKey: "Therm_interfaceStyle").flatMap(InterfaceStyle.init) ?? .standard
    }

    public func apply(_ snapshot: MetricSnapshot, at time: SampleTime = .now) {
        self.snapshot = snapshot
        recent.append(.init(time: time, values: snapshot.numericValues(at: time.uptime)))
        refreshSummary()
    }

    private func refreshSummary() {
        guard visible else { summary = nil; return }
        summary = SummaryModel(snapshot: snapshot, recent: recent, explanation: explanation, unit: preferences.temperatureUnit)
    }

    private var explanation: String {
        "macOS reports a \(Format.thermalState(snapshot.thermalState.value).lowercased()) thermal state."
    }

    /// Text and spoken text for the menu bar.
    public func menuBar(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (text: String, spoken: String) {
        let values = snapshot.numericValues(at: uptime)
        func say(_ name: String, _ text: String) -> (String, String) { (text, "\(name) \(text == Format.missing ? "unavailable" : text)") }
        let parts = preferences.menuBarMetrics.map { metric in
            switch metric {
            case .cpuTemperature: say("CPU hottest zone", Format.temperature(values[.cpuTemperature], unit: preferences.temperatureUnit))
            case .cpuUsage: say("CPU load", Format.percent(values[.cpuLoad]))
            case .memory: say("Memory", Format.percent(values[.memoryUsed]))
            case .network: say("Download", Format.rate(values[.networkReceive]))
            }
        }
        return (parts.map(\.0).joined(separator: "  "), parts.map(\.1).joined(separator: ", "))
    }
}
