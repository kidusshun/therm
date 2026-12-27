import Foundation

public actor ProcessProvider: MetricProvider {
    public nonisolated let id: MetricID = .processes
    public nonisolated let source: MetricSource = .libproc
    private let sampler = NativeProcessSampler()
    public init() {}
    public func resetBaseline() { sampler.reset() }

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let (batch, usages) = try sampler.read(at: time.uptime, names: false)
            let measured = usages.filter { $0.cpuPercent?.isFinite == true }
            guard !measured.isEmpty else {
                let status: MetricAvailability = batch.counters.isEmpty && batch.deniedCount > 0 ? .denied : .missing
                return .unavailable(.processes, status: status, at: time, source: source)
            }
            let snapshot = ProcessSnapshot(entries: Self.top(measured) { $0.cpuPercent ?? 0 }, byMemory: Self.top(measured) { Double($0.counter.memoryBytes) },
                                           deniedCount: batch.deniedCount, disappearedCount: batch.disappearedCount)
            return .processes(.init(snapshot, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch let error as NativeReadError {
            sampler.reset()
            throw ProviderFailure(error == .denied ? .denied : .failed)
        }
    }

    /// The five largest that are still running. Only these are named, because naming all of them costs more than measuring them.
    private static func top(_ usages: [NativeProcessUsage], by size: (NativeProcessUsage) -> Double) -> [ProcessUsage] {
        // Sizes first, so that ordering hundreds of processes moves small pairs around instead of whole records.
        var ranked = usages.indices.map { (size: size(usages[$0]), index: $0) }
        ranked.sort { $0.size == $1.size ? $0.index < $1.index : $0.size > $1.size }
        var found: [ProcessUsage] = []
        for (_, index) in ranked {
            if found.count == 5 { break }
            let usage = usages[index]
            guard let name = NativeProcessAccess.name(of: usage.counter.id) else { continue }
            found.append(.init(id: usage.counter.id, name: name, cpuPercent: usage.cpuPercent ?? 0, memoryBytes: usage.counter.memoryBytes))
        }
        return found
    }
}
