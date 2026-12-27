import Foundation

public actor ProcessProvider: MetricProvider {
    public nonisolated let id: MetricID = .processes
    public nonisolated let source: MetricSource = .libproc
    private let sampler = NativeProcessSampler()
    public init() {}
    public func resetBaseline() { sampler.reset() }

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let (batch, usages) = try sampler.read(at: time.uptime)
            let entries = usages.compactMap { usage -> ProcessUsage? in
                guard let percent = usage.cpuPercent, percent.isFinite else { return nil }
                return ProcessUsage(id: usage.counter.id, name: usage.counter.name, cpuPercent: percent, memoryBytes: usage.counter.memoryBytes)
            }.sorted { $0.cpuPercent == $1.cpuPercent ? $0.id.pid < $1.id.pid : $0.cpuPercent > $1.cpuPercent }
            guard !entries.isEmpty else {
                let status: MetricAvailability = batch.counters.isEmpty && batch.deniedCount > 0 ? .denied : .missing
                return .unavailable(.processes, status: status, at: time, source: source)
            }
            let largest = entries.sorted { $0.memoryBytes == $1.memoryBytes ? $0.id.pid < $1.id.pid : $0.memoryBytes > $1.memoryBytes }
            let snapshot = ProcessSnapshot(entries: Array(entries.prefix(5)), byMemory: Array(largest.prefix(5)), deniedCount: batch.deniedCount, disappearedCount: batch.disappearedCount)
            return .processes(.init(snapshot, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch let error as NativeReadError {
            sampler.reset()
            throw ProviderFailure(error == .denied ? .denied : .failed)
        }
    }
}
