// Therm's read-only sensor boundary. Location mappings are documented in the hardware note.
import Foundation

public enum SensorAvailability: String, Codable {
    case available, unsupported, denied, failed, stale
}

public enum ThermalLocation: String, Codable {
    case cpuZone, gpuZone, battery, fan, other
}

public struct ThermalSensor: Codable, Equatable {
    public let key: String
    public let label: String
    public let location: ThermalLocation
    public let unit: String
    public let locationConfidence: String
    public let useForDefaultCPU: Bool

    public init(key: String, label: String, location: ThermalLocation, useForDefaultCPU: Bool = true) {
        self.key = key
        self.label = label
        self.location = location
        self.useForDefaultCPU = useForDefaultCPU
        self.unit = location == .fan ? "RPM" : "°C"
        self.locationConfidence = "upstream mapping; physical core not established"
    }
}

public struct ThermalSample: Codable {
    public let sensor: ThermalSensor
    public let value: Double?
    public let availability: SensorAvailability
    public let timestamp: Date
    public let uptime: TimeInterval
    public let kernelStatus: Int32
    public let source: String

    public func currentValue(at now: TimeInterval, maxAge: TimeInterval = 5) -> Double? {
        guard availability == .available, now >= uptime, now - uptime <= maxAge else { return nil }
        return value
    }

    public func status(at now: TimeInterval, maxAge: TimeInterval = 5) -> SensorAvailability {
        guard availability == .available else { return availability }
        return currentValue(at: now, maxAge: maxAge) == nil ? .stale : .available
    }
}

public enum ThermalSensorCatalog {
    // M4 Pro mappings inherited from Stats. A thermal zone is not a physical CPU core.
    public static let m4Pro: [ThermalSensor] = [
        "Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"
    ].map { ThermalSensor(key: $0, label: "CPU thermal zone (\($0))", location: .cpuZone, useForDefaultCPU: !$0.hasPrefix("Tp")) } + [
        "Tg1U", "Tg1k", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"
    ].map { ThermalSensor(key: $0, label: "GPU thermal zone (\($0))", location: .gpuZone) } + [
        ThermalSensor(key: "TB1T", label: "Battery temperature 1", location: .battery),
        ThermalSensor(key: "TB2T", label: "Battery temperature 2", location: .battery),
        ThermalSensor(key: "F0Ac", label: "Fan 1", location: .fan),
        ThermalSensor(key: "F1Ac", label: "Fan 2", location: .fan)
    ]

    public static func sample(_ sensor: ThermalSensor, reading: SMCValueReading,
                              at timestamp: Date = Date(), uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> ThermalSample {
        var availability = SensorAvailability(rawValue: reading.status.rawValue) ?? .failed
        var value = reading.value
        if availability == .available {
            let range = sensor.location == .fan ? 0.0...20_000.0 : 10.0...120.0
            if let scalar = value, scalar.isFinite, range.contains(scalar) {
                value = scalar
            } else {
                value = nil
                availability = .failed
            }
        } else {
            value = nil
        }
        return ThermalSample(sensor: sensor, value: value, availability: availability,
                             timestamp: timestamp, uptime: uptime, kernelStatus: reading.kernelStatus,
                             source: "AppleSMC / IOConnectCallStructMethod")
    }

    public static func hottestCPU(_ samples: [ThermalSample], at uptime: TimeInterval) -> Double? {
        samples.filter { $0.sensor.location == .cpuZone && $0.sensor.useForDefaultCPU }.compactMap { $0.currentValue(at: uptime) }.max()
    }
}

public final class ThermalSensorReader {
    private let smc: SMC
    public init(smc: SMC = SMC.shared) { self.smc = smc }

    public func read(_ sensors: [ThermalSensor] = ThermalSensorCatalog.m4Pro) -> [ThermalSample] {
        sensors.map { sensor in
            ThermalSensorCatalog.sample(sensor, reading: smc.readValue(sensor.key))
        }
    }
}
