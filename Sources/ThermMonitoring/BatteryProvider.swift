import Foundation
import IOKit
import IOKit.ps

enum NativeNumbers {
    static func unsigned(_ value: Any?) -> UInt64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        return UInt64(number.stringValue)
    }

    /// The registry reports negative currents as wrapped 64-bit numbers.
    static func signed(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        return number.int64Value
    }
}

enum InternalBattery {
    static func description() -> [String: Any]? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        return sources.compactMap { source -> [String: Any]? in
            guard let raw = IOPSGetPowerSourceDescription(info, source) else { return nil }
            return raw.takeUnretainedValue() as? [String: Any]
        }.first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }
    }

    /// Only the named fields. Copying the whole record costs about ten times as much.
    static func properties(_ keys: [String]) -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: [String: Any] = [:]
        for key in keys { properties[key] = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        return properties
    }
}

public actor BatteryProvider: MetricProvider {
    public nonisolated let id: MetricID = .battery
    public nonisolated let source: MetricSource = .ioKit
    public init() {}
    public func read(at time: SampleTime) async throws -> MetricUpdate {
        guard let description = InternalBattery.description() else { return .unavailable(.battery, status: .unsupported, at: time, source: source) }
        let usage = try Self.parse(description: description, registry: InternalBattery.properties(["IsCharging", "Temperature", "Voltage", "InstantAmperage", "Amperage"]))
        return .battery(.init(usage, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
    }

    static func parse(description: [String: Any], registry: [String: Any]?) throws -> BatteryUsage {
        guard let current = NativeNumbers.unsigned(description[kIOPSCurrentCapacityKey]),
              let maximum = NativeNumbers.unsigned(description[kIOPSMaxCapacityKey]), maximum > 0, current <= maximum else { throw ProviderFailure(.failed) }
        let source: PowerSource = switch description[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: .external
        case kIOPSBatteryPowerValue: .battery
        default: .unknown
        }
        let charging = registry?["IsCharging"] as? Bool ?? description[kIOPSIsChargingKey] as? Bool
        let full = description[kIOPSIsChargedKey] as? Bool
        let state: BatteryState = charging == true ? .charging : full == true ? .full : source == .battery ? .discharging : source == .external ? .pluggedIn : .unknown
        let rawTemperature = NativeNumbers.unsigned(registry?["Temperature"])
        let celsius = rawTemperature.map { Double($0) / 100 }
        let temperature = celsius.flatMap { $0.isFinite && (-40...150).contains($0) ? $0 : nil }
        let minutes = NativeNumbers.unsigned(description[source == .battery ? kIOPSTimeToEmptyKey : kIOPSTimeToFullChargeKey])
        let remaining = minutes.flatMap { $0 > 0 && (state == .charging || state == .discharging) ? Double($0) * 60 : nil }
        return BatteryUsage(chargePercent: Double(current) / Double(maximum) * 100, state: state, powerSource: source,
                            temperatureCelsius: temperature, remainingSeconds: remaining, watts: registry.flatMap(watts))
    }

    /// Millivolts times milliamperes.
    static func watts(_ registry: [String: Any]) -> Double? {
        guard let voltage = NativeNumbers.unsigned(registry["Voltage"]), voltage > 0,
              let current = NativeNumbers.signed(registry["InstantAmperage"] ?? registry["Amperage"]) else { return nil }
        let watts = Double(voltage) * Double(current) / 1_000_000
        return abs(watts) <= 300 ? watts : nil
    }
}

public actor BatteryHealthProvider: MetricProvider {
    public nonisolated let id: MetricID = .batteryHealth
    public nonisolated let source: MetricSource = .ioKit
    public init() {}
    public func read(at time: SampleTime) async throws -> MetricUpdate {
        guard InternalBattery.description() != nil else { return .unavailable(.batteryHealth, status: .unsupported, at: time, source: source) }
        guard var properties = InternalBattery.properties(["DesignCapacity", "AppleRawMaxCapacity", "NominalChargeCapacity", "CycleCount"]) else { throw ProviderFailure(.failed) }
        // Older layouts keep the capacities in a nested record.
        if properties["DesignCapacity"] == nil || (properties["AppleRawMaxCapacity"] ?? properties["NominalChargeCapacity"]) == nil {
            properties.merge(InternalBattery.properties(["BatteryData"]) ?? [:]) { first, _ in first }
        }
        let health = Self.parse(properties)
        guard health.healthPercent != nil || health.cycleCount != nil else { return .unavailable(.batteryHealth, status: .unsupported, at: time, source: source) }
        return .batteryHealth(.init(health, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
    }

    static func parse(_ properties: [String: Any]) -> BatteryHealth {
        let data = properties["BatteryData"] as? [String: Any]
        let design = NativeNumbers.unsigned(properties["DesignCapacity"]) ?? NativeNumbers.unsigned(data?["DesignCapacity"])
        // MaxCapacity may be a percentage. Only compare capacities known to use mAh.
        let candidates = [properties["AppleRawMaxCapacity"], properties["NominalChargeCapacity"], data?["NominalChargeCapacity"], data?["FullChargeCapacity"]]
        let full = candidates.compactMap { NativeNumbers.unsigned($0) }.first { $0 > 0 }
        let health = design.flatMap { design in design > 0 ? full.map { Double($0) / Double(design) * 100 } : nil }
        let cycles = NativeNumbers.unsigned(properties["CycleCount"]).flatMap { Int(exactly: $0) }
        return BatteryHealth(healthPercent: health, cycleCount: cycles)
    }
}
