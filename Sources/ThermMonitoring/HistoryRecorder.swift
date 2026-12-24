import Foundation

/// Collects finished buckets and writes them once a minute, so ordinary sampling does not touch the disk.
public actor HistoryRecorder {
    public nonisolated let store: HistoryStore
    private var aggregator = HistoryAggregator()
    private var pending: [HistoryBucket] = []
    private static let batch = 6, limit = 90

    public init(store: HistoryStore) { self.store = store }

    public func record(_ snapshot: MetricSnapshot, at time: SampleTime) async {
        if let bucket = aggregator.add(snapshot, at: time) { pending.append(bucket) }
        if pending.count >= Self.batch { await writePending() }
    }

    /// Before a chart is read. The bucket still filling stays in memory, so it is stored once and whole.
    public func writeFinished() async { await writePending() }

    /// Before sleep and at quit.
    public func flush() async {
        if let bucket = aggregator.finish() { pending.append(bucket) }
        await writePending()
    }

    public func discardPending() { pending = []; _ = aggregator.finish() }

    private func writePending() async {
        guard !pending.isEmpty else { return }
        let buckets = pending
        pending = []
        do { try await store.write(buckets) } catch {
            // Keep at most fifteen minutes while the store is unavailable, then let the oldest go.
            pending = Array((buckets + pending).suffix(Self.limit))
        }
    }
}
