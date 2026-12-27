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
    private var epoch: UInt = 0
    private var unpublished = false

    public init(at time: SampleTime = .now) { snapshot = MetricSnapshot(at: time) }

    public func current(at uptime: TimeInterval) -> MetricSnapshot { snapshot.invalidatingExpired(at: uptime) }

    /// `publish` is false while more of the same round is on its way, so subscribers wake once per round.
    public func merge(_ update: MetricUpdate, at time: SampleTime, epoch expectedEpoch: UInt? = nil, publish: Bool = true) {
        guard expectedEpoch == nil || expectedEpoch == epoch else { return }
        snapshot = snapshot.applying(update, at: time)
        unpublished = true
        if publish { self.publish(at: time) }
    }

    func publish(at time: SampleTime) {
        guard unpublished else { return }
        snapshot = snapshot.invalidatingExpired(at: time.uptime)
        send()
    }

    private func send() {
        unpublished = false
        for subscriber in subscribers.values { subscriber.yield(snapshot) }
    }

    public func expire(at time: SampleTime) {
        let effective = snapshot.invalidatingExpired(at: time.uptime)
        guard effective.updates != snapshot.updates else { return }
        snapshot = MetricSnapshot(at: time, updates: effective.updates)
        send()
    }

    func advanceEpoch(_ value: UInt, at time: SampleTime) {
        guard value >= epoch else { return }
        epoch = value
        snapshot = MetricSnapshot(at: time, updates: snapshot.updates.map {
            .unavailable($0.id, status: .missing, at: time, source: $0.source)
        })
        send()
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

/// One schedule, with at most one read/reset task per provider. Slow reads never hold the schedule.
public actor MonitoringCollector {
    private let providers: [MetricID: any MetricProvider]
    private let store: SnapshotStore
    private let now: @Sendable () -> SampleTime
    private struct Flight {
        let token: UUID
        let task: Task<Void, Never>
    }
    private var inFlight: [MetricID: Flight] = [:]
    /// Reads of the current round that haven't finished.
    private var round: Set<MetricID> = []
    private var needsReset: Set<MetricID>
    /// Rates need two readings, so the second follows the first quickly after launch or sleep.
    private var baselines: Set<MetricID> = []
    private static let baselineDelay: TimeInterval = 2
    private var lastStarted: [MetricID: (uptime: TimeInterval, interval: TimeInterval, maximumAge: TimeInterval)] = [:]
    private var configuration = SamplingConfiguration()
    private var running = false
    private var suspended = false
    private var epoch: UInt = 0
    private var scheduleVersion: UInt = 0
    private var heartbeat: Task<Void, Never>?
    var pendingReadCount: Int { inFlight.count }

    public init(providers: [any MetricProvider], store: SnapshotStore, now: @escaping @Sendable () -> SampleTime = { .now }) {
        self.providers = Dictionary(providers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.store = store
        self.now = now
        self.needsReset = Set(providers.map(\.id))
    }

    deinit { heartbeat?.cancel(); inFlight.values.forEach { $0.task.cancel() } }

    public func start(configuration: SamplingConfiguration = .init()) async {
        if running { await configure(configuration); return }
        running = true
        epoch &+= 1
        let generation = epoch
        needsReset.formUnion(providers.keys)
        self.configuration = configuration
        await store.advanceEpoch(generation, at: now())
        guard generation == epoch else { return }
        await replaceSchedule()
    }

    public func configure(_ value: SamplingConfiguration) async {
        guard configuration != value else { return }
        // Cancel before applying the new intervals. Already running reads retain their slots/baselines.
        heartbeat?.cancel()
        configuration = value
        await replaceSchedule()
    }

    public func setSuspended(_ value: Bool) async {
        guard suspended != value else { return }
        suspended = value
        epoch &+= 1
        heartbeat?.cancel()
        inFlight.values.forEach { $0.task.cancel() }
        needsReset.formUnion(providers.keys)
        lastStarted = [:]
        let generation = epoch
        await store.advanceEpoch(generation, at: now())
        guard generation == epoch else { return }
        await replaceSchedule()
    }

    public func stop() async {
        running = false
        epoch &+= 1
        heartbeat?.cancel()
        inFlight.values.forEach { $0.task.cancel() }
        needsReset.formUnion(providers.keys)
        lastStarted = [:]
        let generation = epoch
        await store.advanceEpoch(generation, at: now())
        guard generation == epoch else { return }
        await replaceSchedule()
    }

    private func replaceSchedule() async {
        scheduleVersion &+= 1
        let version = scheduleVersion
        let old = heartbeat
        old?.cancel()
        heartbeat = nil
        await old?.value
        guard version == scheduleVersion, running, !suspended else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.scheduledTick(version) == true else { return }
                guard let delay = await self?.nextDelay() else { return }
                // Letting macOS shift the wakeup lets it join others, which saves more energy than any single reading costs.
                do { try await Task.sleep(for: .seconds(delay), tolerance: .seconds(delay / 10)) } catch { return }
            }
        }
    }

    /// Usually until the next tick. Sooner once after slowing down, while the last faster readings still run out early.
    private func nextDelay() -> TimeInterval {
        let faster = lastStarted.filter { configuration.interval(for: $0.key) > $0.value.maximumAge }.map(\.value.interval).min()
        return min(faster ?? .infinity, baselines.isEmpty ? .infinity : Self.baselineDelay, configuration.delay(after: now()))
    }

    private func scheduledTick(_ version: UInt) async -> Bool {
        guard version == scheduleVersion, running, !suspended else { return false }
        await collectDue()
        return version == scheduleVersion && running && !suspended
    }

    // Also exercised with a controllable monotonic clock by package tests.
    func collectDue() async {
        guard running, !suspended else { return }
        let time = now()
        // A read that outlasts its round stops holding back the others here.
        round = []
        await store.publish(at: time)
        for id in providers.keys {
            if let last = lastStarted[id] {
                let interval = configuration.interval(for: id)
                // Take the first slower-profile sample on the previous cadence if waiting would
                // expire the old acquisition. Avoid back-to-back reads and never renew old data.
                let next = baselines.contains(id) ? min(interval, Self.baselineDelay) : interval > last.maximumAge ? min(interval, last.interval) : interval
                // Ticks can land a little early or late, so a reading is due once most of its interval has passed.
                if time.uptime - last.uptime < next - min(next, configuration.tick) * 0.2 { continue }
            }
            _ = launch(id, at: time)
        }
        if round.isEmpty { await store.expire(at: time) }
    }

    public func collectOnce(_ ids: Set<MetricID>? = nil) async {
        guard !suspended else { return }
        let time = now()
        let tasks = providers.keys.filter { ids?.contains($0) ?? true }.compactMap { launch($0, at: time) }
        for task in tasks { await task.value }
    }

    private func launch(_ id: MetricID, at time: SampleTime) -> Task<Void, Never>? {
        guard inFlight[id] == nil, let provider = providers[id] else { return nil }
        let token = UUID(), generation = epoch
        let reset = needsReset.remove(id) != nil
        if reset, id.isRate { baselines.insert(id) } else { baselines.remove(id) }
        let maximumAge = configuration.maximumAge(for: id)
        lastStarted[id] = (time.uptime, configuration.interval(for: id), maximumAge)
        let task = Task { [weak self] in
            let update: MetricUpdate
            do {
                if reset { await provider.resetBaseline() }
                try Task.checkCancellation()
                let result = try await provider.read(at: time)
                update = result.id == id ? result : .unavailable(id, status: .failed, at: time, source: provider.source)
            } catch let failure as ProviderFailure {
                update = .unavailable(id, status: failure.availability, at: time, source: provider.source)
            } catch {
                update = .unavailable(id, status: .failed, at: time, source: provider.source)
            }
            await self?.finish(update.withMaximumAge(maximumAge), token: token, epoch: generation, cancelled: Task.isCancelled)
        }
        inFlight[id] = Flight(token: token, task: task)
        round.insert(id)
        return task
    }

    private func finish(_ update: MetricUpdate, token: UUID, epoch generation: UInt, cancelled: Bool) async {
        guard inFlight[update.id]?.token == token else { return }
        inFlight.removeValue(forKey: update.id)
        round.remove(update.id)
        guard generation == epoch, !cancelled, !suspended else { return }
        await store.merge(update, at: now(), epoch: generation, publish: round.isEmpty)
    }
}
