import Foundation

public enum MetricAvailability: String, Codable, Sendable {
    case available, missing, unsupported, denied, failed, stale
}

public struct SampleTime: Codable, Equatable, Sendable {
    public let date: Date
    public let uptime: TimeInterval

    public init(date: Date, uptime: TimeInterval) {
        self.date = date
        self.uptime = uptime
    }

    public static var now: Self { Self(date: Date(), uptime: ProcessInfo.processInfo.systemUptime) }
}

public enum SamplingClass: String, Codable, Sendable {
    case fast, processes, capacity

    // Used until the collector sets the deadline that goes with its current cadence.
    public var defaultMaximumAge: TimeInterval {
        switch self {
        case .fast: 6
        case .processes: 15
        case .capacity: 90
        }
    }
}

public enum MetricID: String, Codable, CaseIterable, Sendable {
    case cpu, processes, memory, battery, batteryHealth, network, diskIO, diskCapacity, thermalState, sensors

    /// Measured as the change between two readings.
    var isRate: Bool { [.cpu, .processes, .network, .diskIO].contains(self) }

    public var samplingClass: SamplingClass {
        switch self {
        case .processes: .processes
        case .batteryHealth, .diskCapacity: .capacity
        default: .fast
        }
    }
}

public enum MetricSource: String, Codable, Sendable {
    case notCollected, mock, appleSMC, mach, libproc, sysctl, ioKit, foundation, processInfo, multiple
}

public enum MetricUnit: String, Codable, Sendable {
    case celsius, rpm, percent, bytes, bytesPerSecond, seconds, state, composite
}

public struct MetricReading<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public let value: Value?
    public let availability: MetricAvailability
    public let sampledAt: SampleTime
    public let source: MetricSource
    public let maximumAge: TimeInterval

    public init(_ value: Value, at time: SampleTime, source: MetricSource, maximumAge: TimeInterval) {
        self.value = value
        self.availability = .available
        self.sampledAt = time
        self.source = source
        self.maximumAge = maximumAge
    }

    public init(unavailable status: MetricAvailability, at time: SampleTime, source: MetricSource,
                maximumAge: TimeInterval) {
        self.value = nil
        self.availability = status == .available ? .failed : status
        self.sampledAt = time
        self.source = source
        self.maximumAge = maximumAge
    }

    public func status(at uptime: TimeInterval) -> MetricAvailability {
        guard availability == .available else { return availability }
        guard value != nil else { return .failed }
        let age = uptime - sampledAt.uptime
        guard age.isFinite, age >= 0, maximumAge.isFinite, maximumAge > 0, age <= maximumAge else { return .stale }
        return .available
    }

    public func currentValue(at uptime: TimeInterval) -> Value? {
        status(at: uptime) == .available ? value : nil
    }

    public func invalidatingExpired(at uptime: TimeInterval) -> Self {
        let status = status(at: uptime)
        guard status != .available else { return self }
        return Self(unavailable: status, at: sampledAt, source: source, maximumAge: maximumAge)
    }

    func withMaximumAge(_ age: TimeInterval) -> Self {
        if let value, availability == .available { return Self(value, at: sampledAt, source: source, maximumAge: age) }
        return Self(unavailable: availability, at: sampledAt, source: source, maximumAge: age)
    }
}

public enum SensorLocation: String, Codable, Sendable { case cpuZone, gpuZone, battery, fan, other }

public struct SensorReading: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let location: SensorLocation
    public let locationConfidence: String
    public let unit: MetricUnit
    public let useForDefaultCPU: Bool
    public let measurement: MetricReading<Double>

    public init(id: String, label: String, location: SensorLocation, locationConfidence: String, unit: MetricUnit,
                useForDefaultCPU: Bool, measurement: MetricReading<Double>) {
        self.id = id
        self.label = label
        self.location = location
        self.locationConfidence = locationConfidence
        self.unit = unit
        self.useForDefaultCPU = useForDefaultCPU
        self.measurement = measurement
    }

    public func invalidatingExpired(at uptime: TimeInterval) -> Self {
        Self(id: id, label: label, location: location, locationConfidence: locationConfidence, unit: unit,
             useForDefaultCPU: useForDefaultCPU, measurement: measurement.invalidatingExpired(at: uptime))
    }

    func withMaximumAge(_ age: TimeInterval) -> Self {
        Self(id: id, label: label, location: location, locationConfidence: locationConfidence, unit: unit,
             useForDefaultCPU: useForDefaultCPU, measurement: measurement.withMaximumAge(age))
    }
}
