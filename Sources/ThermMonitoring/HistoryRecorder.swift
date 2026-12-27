import Foundation

/// Turns snapshots into buckets and hands each finished one to the store.
public actor HistoryRecorder {
    public nonisolated let store: HistoryStore
    private var aggregator = HistoryAggregator()

    public init(store: HistoryStore) { self.store = store }

    public func record(_ snapshot: MetricSnapshot, at time: SampleTime) async {
        // The store reports its own problems and keeps the newest buckets until it can write again.
        if let bucket = aggregator.add(snapshot, at: time) { try? await store.write([bucket], now: time.date) }
    }

    /// Before sleep and at quit.
    public func flush() async {
        if let bucket = aggregator.finish() { try? await store.write([bucket]) }
        try? await store.flush()
    }

    public func discardPending() { _ = aggregator.finish() }
}
