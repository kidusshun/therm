import Foundation
import ThermSMC
import Darwin

/// Own the SMC connection inside an actor; no views, preference store, or global modules.
public actor SMCThermalProvider: MetricProvider {
    public nonisolated let id: MetricID = .sensors
    public nonisolated let source: MetricSource = .appleSMC
    private var reader: ThermalSensorReader?
    private let supportsM4Pro: Bool

    public init(supportsM4Pro: Bool = SMCThermalProvider.hostSupportsM4Pro) { self.supportsM4Pro = supportsM4Pro }
    public func resetBaseline() { reader = nil }

    public static var hostSupportsM4Pro: Bool {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return false }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) == "Apple M4 Pro"
    }

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        guard supportsM4Pro else { return .unavailable(.sensors, status: .unsupported, at: time, source: .appleSMC) }
        if reader == nil { reader = ThermalSensorReader(smc: SMC()) }
        let samples = reader?.read() ?? []
        let readings = samples.map { sample -> SensorReading in
            let at = SampleTime(date: sample.timestamp, uptime: sample.uptime)
            let availability = MetricAvailability(rawValue: sample.availability.rawValue) ?? .failed
            let measurement: MetricReading<Double>
            if let value = sample.value, availability == .available {
                measurement = .init(value, at: at, source: .appleSMC, maximumAge: 5)
            } else {
                measurement = .init(unavailable: availability, at: at, source: .appleSMC, maximumAge: 5)
            }
            return SensorReading(id: "AppleSMC:\(sample.sensor.key)", label: sample.sensor.label,
                                 location: SensorLocation(rawValue: sample.sensor.location.rawValue) ?? .other,
                                 locationConfidence: sample.sensor.locationConfidence,
                                 unit: sample.sensor.location == .fan ? .rpm : .celsius,
                                 useForDefaultCPU: sample.sensor.useForDefaultCPU, measurement: measurement)
        }
        return .sensors(.init(readings, at: .now, source: .appleSMC, maximumAge: 5))
    }
}
