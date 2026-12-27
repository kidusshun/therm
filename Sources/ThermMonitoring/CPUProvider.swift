import Foundation
import Darwin

public struct CPUTicks: Sendable {
    public let user: UInt32
    public let system: UInt32
    public let idle: UInt32
    public let nice: UInt32
    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32 = 0) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
}

public struct CPUAccumulator: Sendable {
    private var previous: [CPUTicks]?
    private let kinds: [CoreKind]
    public init(kinds: [CoreKind] = []) { self.kinds = kinds }
    public mutating func reset() { previous = nil }
    public mutating func sample(_ ticks: [CPUTicks], loadAverages: [Double], uptime: TimeInterval) -> CPUUsage? {
        defer { previous = ticks }
        guard let previous, previous.count == ticks.count, !ticks.isEmpty else { return nil }
        var cores: [Double] = [], systems = 0.0, users = 0.0
        for (old, current) in zip(previous, ticks) {
            guard current.user >= old.user, current.system >= old.system,
                  current.idle >= old.idle, current.nice >= old.nice else { return nil }
            let user = Double(current.user - old.user) + Double(current.nice - old.nice)
            let system = Double(current.system - old.system)
            let total = user + system + Double(current.idle - old.idle)
            let userPercent = total > 0 ? user / total * 100 : 0
            let systemPercent = total > 0 ? system / total * 100 : 0
            cores.append(userPercent + systemPercent)
            systems += systemPercent; users += userPercent
        }
        let count = Double(cores.count)
        let overall = cores.reduce(0, +) / count
        return CPUUsage(overallPercent: overall, perCorePercent: cores, systemPercent: systems / count,
                        userPercent: users / count, idlePercent: 100 - overall, loadAverages: loadAverages, uptimeSeconds: uptime, coreKinds: kinds)
    }
}

public actor CPUProvider: MetricProvider {
    public nonisolated let id: MetricID = .cpu
    public nonisolated let source: MetricSource = .mach
    private var accumulator = CPUAccumulator(kinds: CoreKinds.current)
    public init() {}
    public func resetBaseline() { accumulator.reset() }

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let ticks = try Self.counters()
            var averages = [Double](repeating: 0, count: 3)
            guard getloadavg(&averages, 3) == 3 else { throw ProviderFailure(.failed) }
            guard let usage = accumulator.sample(ticks, loadAverages: averages, uptime: Self.sinceRestart) else {
                return .unavailable(.cpu, status: .missing, at: time, source: source)
            }
            return .cpu(.init(usage, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch {
            accumulator.reset()
            throw error
        }
    }

    /// Unlike system uptime, this keeps counting while the Mac sleeps.
    static var sinceRestart: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    private static func counters() throws -> [CPUTicks] {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var processors: natural_t = 0, count: mach_msg_type_number_t = 0
        var pointer: processor_info_array_t?
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &processors, &pointer, &count)
        guard result == KERN_SUCCESS, let pointer else { throw ProviderFailure(.failed) }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: pointer)), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        guard processors > 0, Int(count) >= Int(processors) * Int(CPU_STATE_MAX) else { throw ProviderFailure(.failed) }
        return (0..<Int(processors)).map { index in
            let base = index * Int(CPU_STATE_MAX)
            return CPUTicks(user: UInt32(bitPattern: pointer[base + Int(CPU_STATE_USER)]),
                            system: UInt32(bitPattern: pointer[base + Int(CPU_STATE_SYSTEM)]),
                            idle: UInt32(bitPattern: pointer[base + Int(CPU_STATE_IDLE)]),
                            nice: UInt32(bitPattern: pointer[base + Int(CPU_STATE_NICE)]))
        }
    }
}
