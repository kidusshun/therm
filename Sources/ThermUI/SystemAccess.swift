import AppKit
import ServiceManagement
import ThermMonitoring
import UserNotifications

/// The two optional macOS permissions, each asked for only when its own switch is turned on.
/// Replaced by `none` in tests, the gallery and the acceptance runner.
@MainActor public struct SystemAccess {
    public enum LoginStatus: Equatable, Sendable { case off, on, needsApproval, unavailable }

    /// Asks macOS, and returns whether notifications may be shown.
    public var requestNotifications: () async -> Bool
    public var notify: (_ id: String, _ title: String, _ body: String) -> Void
    public var loginStatus: () -> LoginStatus
    public var setLogin: (Bool) throws -> Void

    public static var none: Self {
        .init(requestNotifications: { false }, notify: { _, _, _ in }, loginStatus: { .unavailable }, setLogin: { _ in })
    }

    public static var live: Self {
        // Both services need a real app bundle and misbehave in a bare executable.
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return none }
        return .init(
            requestNotifications: { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false },
            notify: { id, title, body in
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                UNUserNotificationCenter.current().add(.init(identifier: id, content: content, trigger: nil))
            },
            loginStatus: {
                switch SMAppService.mainApp.status {
                case .enabled: .on
                case .requiresApproval: .needsApproval
                default: .off
                }
            },
            setLogin: { on in if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        )
    }

    static func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    static func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

extension AlertRule.ID {
    var title: String {
        switch self {
        case .highCPU: "High CPU load"
        case .thermalPressure: "Serious thermal pressure"
        case .memoryPressure: "Critical memory pressure"
        case .lowDisk: "Low disk space"
        case .lowBattery: "Low battery"
        case .temperature: "High CPU temperature"
        }
    }

    var symbol: String {
        switch self {
        case .highCPU: "cpu"
        case .thermalPressure: "exclamationmark.triangle"
        case .memoryPressure: "memorychip"
        case .lowDisk: "internaldrive"
        case .lowBattery: "battery.25percent"
        case .temperature: "thermometer.high"
        }
    }

    /// Where to look for what happened.
    var section: DetailSection {
        switch self {
        case .highCPU: .cpu
        case .thermalPressure, .temperature: .sensors
        case .memoryPressure: .memory
        case .lowDisk: .disk
        case .lowBattery: .battery
        }
    }

    /// The measured extreme, in words. Nil for conditions without a number.
    func extreme(_ value: Double?, unit: TemperatureUnit) -> String? {
        guard let value else { return nil }
        switch self {
        case .highCPU: return "Peak \(Format.percent(value))"
        case .temperature: return "Peak \(Format.temperature(value, unit: unit))"
        case .lowDisk: return "Lowest \(Format.bytes(value)) free"
        case .lowBattery: return "Lowest \(Format.percent(value))"
        case .thermalPressure, .memoryPressure: return nil
        }
    }

    func notification(_ incident: Incident, unit: TemperatureUnit) -> String {
        let busiest = incident.processes.first.map { " \($0.name) is the busiest app." } ?? ""
        switch self {
        case .highCPU: return "CPU load is at \(Format.percent(incident.peakValue)).\(busiest)"
        case .thermalPressure: return "macOS may reduce performance until the Mac cools down.\(busiest)"
        case .memoryPressure: return "macOS reports critical memory pressure. Closing an app you aren’t using may help."
        case .lowDisk: return "\(Format.bytes(incident.peakValue)) free on the startup disk."
        case .lowBattery: return "\(Format.percent(incident.peakValue)) left, and the Mac isn’t charging."
        case .temperature: return "The hottest CPU zone reads \(Format.temperature(incident.peakValue, unit: unit)).\(busiest)"
        }
    }
}
