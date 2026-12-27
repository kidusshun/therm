import Foundation

public enum MockScenario: String, CaseIterable, Sendable {
    case idle, elevatedLoad, charging, seriousThermal, missingSensors, staleData, deniedAccess
}

/// Fixed identifiers and input times make these reproducible for tests and UI previews.
public enum MockSnapshots {
    public static let referenceTime = SampleTime(date: Date(timeIntervalSince1970: 1_790_000_000), uptime: 1_000)

    public static func make(_ scenario: MockScenario, at now: SampleTime = referenceTime) -> MetricSnapshot {
        let time = scenario == .staleData ? SampleTime(date: now.date.addingTimeInterval(-100), uptime: now.uptime - 100) : now
        let elevated = scenario == .elevatedLoad || scenario == .seriousThermal
        let charging = scenario == .charging
        func reading<T>(_ value: T, _ sampling: SamplingClass = .fast) -> MetricReading<T> {
            .init(value, at: time, source: .mock, maximumAge: sampling.defaultMaximumAge)
        }
        func sensor(_ key: String, _ location: SensorLocation, _ value: Double) -> SensorReading {
            .init(id: "mock:\(key)", label: "Mock \(key)", location: location, locationConfidence: "mock data",
                  unit: location == .fan ? .rpm : .celsius, useForDefaultCPU: location == .cpuZone,
                  measurement: reading(value))
        }
        let sensors = [sensor("CPU zone", .cpuZone, elevated ? 82 : 42), sensor("GPU zone", .gpuZone, elevated ? 67 : 38),
                       sensor("Battery", .battery, charging ? 33 : 28), sensor("Fan 1", .fan, elevated ? 2500 : 0)]
        let cpu = CPUUsage(overallPercent: elevated ? 92 : 4, perCorePercent: elevated ? [96, 88] : [3, 5],
                           systemPercent: elevated ? 12 : 1, userPercent: elevated ? 80 : 3, idlePercent: elevated ? 8 : 96,
                           loadAverages: elevated ? [4, 3, 2] : [0.3, 0.5, 0.4], uptimeSeconds: time.uptime)
        let processes = [ProcessUsage(id: .init(pid: 100, startTime: 1), name: "Development watcher", cpuPercent: elevated ? 140 : 3),
                         ProcessUsage(id: .init(pid: 101, startTime: 2), name: "Browser", cpuPercent: elevated ? 65 : 1)]
        let rates = ByteRates(readBytesPerSecond: 4096, writeBytesPerSecond: 1024)
        var updates: [MetricUpdate] = [
            .cpu(reading(cpu)), .processes(reading(ProcessSnapshot(entries: processes, deniedCount: 0, disappearedCount: 0), .processes)),
            .memory(reading(MemoryUsage(totalBytes: 24 << 30, usedBytes: 12 << 30, activeBytes: 8 << 30,
                                       inactiveBytes: 3 << 30, wiredBytes: 2 << 30, compressedBytes: 2 << 30,
                                       cachedBytes: 3 << 30, appBytes: 8 << 30, swap: .init(totalBytes: 1 << 30, usedBytes: 0), swapAvailability: .available,
                                       pressure: .normal, pressureAvailability: .available))),
            .battery(reading(BatteryUsage(chargePercent: 64, state: charging ? .charging : .discharging,
                                         powerSource: charging ? .external : .battery, temperatureCelsius: charging ? 33 : 28,
                                         remainingSeconds: charging ? nil : 7200))),
            .batteryHealth(reading(BatteryHealth(healthPercent: 96, cycleCount: 100), .capacity)),
            .network(reading(NetworkUsage(interfaces: [.init(id: "mock:en0:1", name: "en0", isActive: true,
                                                             isLoopback: false, rates: rates, availability: .available)], combinedRates: rates, combinedAvailability: .available))),
            .diskIO(reading(rates)), .diskCapacity(reading(DiskCapacity(totalBytes: 512 << 30, availableBytes: 200 << 30), .capacity)),
            .thermalState(reading(scenario == .seriousThermal ? ThermalState.serious : .nominal)), .sensors(reading(sensors))
        ]
        if scenario == .missingSensors || scenario == .deniedAccess {
            updates.removeAll { $0.id == .sensors }
            updates.append(.unavailable(.sensors, status: scenario == .deniedAccess ? .denied : .unsupported, at: time, source: .mock))
        }
        if scenario == .deniedAccess {
            updates.removeAll { $0.id == .processes }
            updates.append(.unavailable(.processes, status: .denied, at: time, source: .mock))
        }
        return MetricSnapshot(at: now, updates: updates).invalidatingExpired(at: now.uptime)
    }
}

public struct MockMetricProvider: MetricProvider {
    public let id: MetricID
    public let source: MetricSource = .mock
    public let scenario: MockScenario
    public init(id: MetricID, scenario: MockScenario) { self.id = id; self.scenario = scenario }
    public func read(at time: SampleTime) async throws -> MetricUpdate { MockSnapshots.make(scenario, at: time)[id] }
}
