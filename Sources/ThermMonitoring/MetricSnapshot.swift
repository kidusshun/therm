import Foundation

public enum MetricUpdate: Codable, Equatable, Sendable {
    case cpu(MetricReading<CPUUsage>)
    case processes(MetricReading<ProcessSnapshot>)
    case memory(MetricReading<MemoryUsage>)
    case battery(MetricReading<BatteryUsage>)
    case batteryHealth(MetricReading<BatteryHealth>)
    case network(MetricReading<NetworkUsage>)
    case diskIO(MetricReading<ByteRates>)
    case diskCapacity(MetricReading<DiskCapacity>)
    case thermalState(MetricReading<ThermalState>)
    case sensors(MetricReading<[SensorReading]>)

    public var id: MetricID {
        switch self {
        case .cpu: .cpu
        case .processes: .processes
        case .memory: .memory
        case .battery: .battery
        case .batteryHealth: .batteryHealth
        case .network: .network
        case .diskIO: .diskIO
        case .diskCapacity: .diskCapacity
        case .thermalState: .thermalState
        case .sensors: .sensors
        }
    }

    public var unit: MetricUnit {
        switch self {
        case .processes, .cpu: .percent
        case .diskIO, .network: .bytesPerSecond
        case .memory, .diskCapacity: .bytes
        case .thermalState: .state
        default: .composite
        }
    }

    public var source: MetricSource {
        switch self {
        case .cpu(let v): v.source
        case .processes(let v): v.source
        case .memory(let v): v.source
        case .battery(let v): v.source
        case .batteryHealth(let v): v.source
        case .network(let v): v.source
        case .diskIO(let v): v.source
        case .diskCapacity(let v): v.source
        case .thermalState(let v): v.source
        case .sensors(let v): v.source
        }
    }

    func withMaximumAge(_ age: TimeInterval) -> Self {
        switch self {
        case .cpu(let v): .cpu(v.withMaximumAge(age))
        case .processes(let v): .processes(v.withMaximumAge(age))
        case .memory(let v): .memory(v.withMaximumAge(age))
        case .battery(let v): .battery(v.withMaximumAge(age))
        case .batteryHealth(let v): .batteryHealth(v.withMaximumAge(age))
        case .network(let v): .network(v.withMaximumAge(age))
        case .diskIO(let v): .diskIO(v.withMaximumAge(age))
        case .diskCapacity(let v): .diskCapacity(v.withMaximumAge(age))
        case .thermalState(let v): .thermalState(v.withMaximumAge(age))
        case .sensors(let v):
            if let samples = v.value, v.availability == .available {
                .sensors(.init(samples.map { $0.withMaximumAge(age) }, at: v.sampledAt, source: v.source, maximumAge: age))
            } else { .sensors(v.withMaximumAge(age)) }
        }
    }

    public static func unavailable(_ id: MetricID, status: MetricAvailability, at time: SampleTime,
                                   source: MetricSource = .notCollected) -> Self {
        let age = id.samplingClass.defaultMaximumAge
        switch id {
        case .cpu: return .cpu(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .processes: return .processes(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .memory: return .memory(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .battery: return .battery(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .batteryHealth: return .batteryHealth(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .network: return .network(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .diskIO: return .diskIO(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .diskCapacity: return .diskCapacity(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .thermalState: return .thermalState(.init(unavailable: status, at: time, source: source, maximumAge: age))
        case .sensors: return .sensors(.init(unavailable: status, at: time, source: source, maximumAge: age))
        }
    }

    public func invalidatingExpired(at uptime: TimeInterval) -> Self {
        switch self {
        case .cpu(let value): .cpu(value.invalidatingExpired(at: uptime))
        case .processes(let value): .processes(value.invalidatingExpired(at: uptime))
        case .memory(let value): .memory(value.invalidatingExpired(at: uptime))
        case .battery(let value): .battery(value.invalidatingExpired(at: uptime))
        case .batteryHealth(let value): .batteryHealth(value.invalidatingExpired(at: uptime))
        case .network(let value): .network(value.invalidatingExpired(at: uptime))
        case .diskIO(let value): .diskIO(value.invalidatingExpired(at: uptime))
        case .diskCapacity(let value): .diskCapacity(value.invalidatingExpired(at: uptime))
        case .thermalState(let value): .thermalState(value.invalidatingExpired(at: uptime))
        case .sensors(let value):
            if let samples = value.currentValue(at: uptime) {
                .sensors(.init(samples.map { $0.invalidatingExpired(at: uptime) }, at: value.sampledAt,
                               source: value.source, maximumAge: value.maximumAge))
            } else {
                .sensors(value.invalidatingExpired(at: uptime))
            }
        }
    }
}

/// Immutable values. Creating a live store always starts empty; decoding history never hydrates it.
public struct MetricSnapshot: Codable, Equatable, Sendable {
    public let publishedAt: SampleTime
    public let updates: [MetricUpdate]

    public init(at time: SampleTime, updates: [MetricUpdate] = []) {
        self.publishedAt = time
        let byID = Dictionary(updates.map { ($0.id, $0) }, uniquingKeysWith: { _, newest in newest })
        self.updates = MetricID.allCases.compactMap { byID[$0] }
    }

    public func applying(_ update: MetricUpdate, at time: SampleTime) -> Self {
        Self(at: time, updates: updates.filter { $0.id != update.id } + [update])
    }

    public func invalidatingExpired(at uptime: TimeInterval) -> Self {
        Self(at: publishedAt, updates: updates.map { $0.invalidatingExpired(at: uptime) })
    }

    public subscript(id: MetricID) -> MetricUpdate {
        updates.first { $0.id == id } ?? .unavailable(id, status: .missing, at: publishedAt)
    }

    public var cpu: MetricReading<CPUUsage> { if case .cpu(let value) = self[.cpu] { return value }; fatalError() }
    public var processes: MetricReading<ProcessSnapshot> { if case .processes(let value) = self[.processes] { return value }; fatalError() }
    public var memory: MetricReading<MemoryUsage> { if case .memory(let value) = self[.memory] { return value }; fatalError() }
    public var battery: MetricReading<BatteryUsage> { if case .battery(let value) = self[.battery] { return value }; fatalError() }
    public var batteryHealth: MetricReading<BatteryHealth> { if case .batteryHealth(let value) = self[.batteryHealth] { return value }; fatalError() }
    public var network: MetricReading<NetworkUsage> { if case .network(let value) = self[.network] { return value }; fatalError() }
    public var diskIO: MetricReading<ByteRates> { if case .diskIO(let value) = self[.diskIO] { return value }; fatalError() }
    public var diskCapacity: MetricReading<DiskCapacity> { if case .diskCapacity(let value) = self[.diskCapacity] { return value }; fatalError() }
    public var thermalState: MetricReading<ThermalState> { if case .thermalState(let value) = self[.thermalState] { return value }; fatalError() }
    public var sensors: MetricReading<[SensorReading]> { if case .sensors(let value) = self[.sensors] { return value }; fatalError() }

    public func hottestCPU(at uptime: TimeInterval) -> Double? {
        hottestCPUSensor(at: uptime)?.measurement.currentValue(at: uptime)
    }

    public func hottestCPUSensor(at uptime: TimeInterval) -> SensorReading? {
        sensors.currentValue(at: uptime)?.filter {
            $0.location == .cpuZone && $0.useForDefaultCPU && $0.measurement.currentValue(at: uptime) != nil
        }.max { ($0.measurement.currentValue(at: uptime) ?? -.infinity) < ($1.measurement.currentValue(at: uptime) ?? -.infinity) }
    }

    public func batteryTemperature(at uptime: TimeInterval) -> SensorReading? {
        if let value = battery.currentValue(at: uptime)?.temperatureCelsius, value.isFinite {
            return SensorReading(id: "IOKit:AppleSmartBattery:Temperature", label: "Battery temperature", location: .battery,
                                 locationConfidence: "AppleSmartBattery battery property", unit: .celsius, useForDefaultCPU: false,
                                 measurement: .init(value, at: battery.sampledAt, source: battery.source, maximumAge: battery.maximumAge))
        }
        return sensors.currentValue(at: uptime)?.filter { $0.location == .battery && $0.measurement.currentValue(at: uptime) != nil }
            .max { ($0.measurement.currentValue(at: uptime) ?? -.infinity) < ($1.measurement.currentValue(at: uptime) ?? -.infinity) }
    }
}
