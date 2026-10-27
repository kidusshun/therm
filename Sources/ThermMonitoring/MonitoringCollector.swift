import Foundation

public struct ProviderFailure: Error, Sendable {
    public let availability: MetricAvailability
    public init(_ availability: MetricAvailability) { self.availability = availability }
}

public protocol MetricProvider: Sendable {
    var id: MetricID { get }
    var source: MetricSource { get }
    func read(at time: SampleTime) async throws -> MetricUpdate
    func resetBaseline() async
}

public extension MetricProvider {
    var source: MetricSource { .multiple }
    func resetBaseline() async {}
}

/// A bounded latest-value stream, not a history database. Each subscriber has its own buffer.
public actor SnapshotStore {
    private var snapshot: MetricSnapshot
    private var subscribers: [UUID: AsyncStream<MetricSnapshot>.Continuation] = [:]

    public init(at time: SampleTime = .now) { snapshot = MetricSnapshot(at: time) }

    public func current(at uptime: TimeInterval) -> MetricSnapshot { snapshot.invalidatingExpired(at: uptime) }

    public func merge(_ update: MetricUpdate, at time: SampleTime) {
        snapshot = snapshot.applying(update, at: time).invalidatingExpired(at: time.uptime)
        for subscriber in subscribers.values { subscriber.yield(snapshot) }
    }

    public func updates(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> AsyncStream<MetricSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<MetricSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.yield(snapshot.invalidatingExpired(at: uptime))
        continuation.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(id) } }
        return stream
    }

    private func removeSubscriber(_ id: UUID) { subscribers.removeValue(forKey: id) }
}

/// One explicitly requested collection pass. Phase 6 adds the single recurring schedule here.
public actor MonitoringCollector {
    private let providers: [MetricID: any MetricProvider]
    private let store: SnapshotStore
    private let now: @Sendable () -> SampleTime
    private var inFlight: Set<MetricID> = []

    public init(providers: [any MetricProvider], store: SnapshotStore, now: @escaping @Sendable () -> SampleTime = { .now }) {
        self.providers = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.store = store
        self.now = now
    }

    public func collectOnce(_ ids: Set<MetricID>? = nil) async {
        let time = now()
        let selected = providers.filter { (ids?.contains($0.key) ?? true) && !inFlight.contains($0.key) }
        inFlight.formUnion(selected.keys)
        await withTaskGroup(of: MetricUpdate.self) { group in
            for (id, provider) in selected {
                group.addTask {
                    do {
                        let update = try await provider.read(at: time)
                        return update.id == id ? update : .unavailable(id, status: .failed, at: time, source: provider.source)
                    } catch let failure as ProviderFailure {
                        return .unavailable(id, status: failure.availability, at: time, source: provider.source)
                    } catch {
                        return .unavailable(id, status: .failed, at: time, source: provider.source)
                    }
                }
            }
            // Publish each completion so a failed/slow provider does not hide successful peers.
            for await update in group {
                await store.merge(update, at: now())
                inFlight.remove(update.id)
            }
        }
    }
}
