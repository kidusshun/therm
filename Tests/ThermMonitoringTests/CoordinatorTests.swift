import Foundation
import Synchronization
import Testing
@testable import ThermMonitoring

private final class TestClock: Sendable {
    private let value = Mutex(MockSnapshots.referenceTime)
    func now() -> SampleTime { value.withLock { $0 } }
    func advance(_ seconds: TimeInterval) {
        value.withLock { $0 = SampleTime(date: $0.date.addingTimeInterval(seconds), uptime: $0.uptime + seconds) }
    }
}

private actor RecordingProvider: MetricProvider {
    nonisolated let id: MetricID
    nonisolated let source: MetricSource = .mock
    private(set) var reads = 0
    private(set) var resets = 0
    private(set) var maximumConcurrentReads = 0
    private var concurrentReads = 0
    private var blockFirst: Bool
    private var gate: CheckedContinuation<Void, Never>?
    init(_ id: MetricID, blockFirst: Bool = false) { self.id = id; self.blockFirst = blockFirst }
    func resetBaseline() { resets += 1 }
    func read(at time: SampleTime) async throws -> MetricUpdate {
        reads += 1; concurrentReads += 1
        maximumConcurrentReads = max(maximumConcurrentReads, concurrentReads)
        defer { concurrentReads -= 1 }
        if blockFirst {
            blockFirst = false
            // Intentionally ignore cancellation, as an in-progress native call may do.
            await withCheckedContinuation { gate = $0 }
        }
        return MockSnapshots.make(.idle, at: time)[id]
    }
    func release() { gate?.resume(); gate = nil }
}

private func acquired(_ ids: [MetricID], at time: SampleTime, from store: SnapshotStore) async -> MetricSnapshot {
    for await snapshot in await store.updates(at: time.uptime) {
        if ids.allSatisfy({ id in
            switch snapshot[id] {
            case .cpu(let v): return v.sampledAt == time && v.value != nil
            case .processes(let v): return v.sampledAt == time && v.value != nil
            case .diskCapacity(let v): return v.sampledAt == time && v.value != nil
            case .diskIO(let v): return v.sampledAt == time && v.value != nil
            case .sensors(let v): return v.sampledAt == time && v.value != nil
            default: return false
            }
        }) { return snapshot }
    }
    Issue.record("Snapshot stream ended before expected acquisition")
    return MetricSnapshot(at: time)
}

private func drain(_ collector: MonitoringCollector) async throws {
    while await collector.pendingReadCount > 0 { try Task.checkCancellation(); await Task.yield() }
}

@Suite(.timeLimit(.minutes(1))) struct CoordinatorTests {
    @Test func normalCadencesAreIndependentAcrossOneMinute() async {
        let clock = TestClock(), store = SnapshotStore()
        let cpu = RecordingProvider(.cpu), processes = RecordingProvider(.processes), capacity = RecordingProvider(.diskCapacity)
        let collector = MonitoringCollector(providers: [cpu, processes, capacity], store: store, now: clock.now)
        await collector.start()
        _ = await acquired([.cpu, .processes, .diskCapacity], at: clock.now(), from: store)
        clock.advance(2)
        // Rates follow their baseline quickly. Capacity has no baseline to wait for.
        await collector.collectDue()
        _ = await acquired([.cpu, .processes], at: clock.now(), from: store)
        #expect(await capacity.reads == 1)
        for second in stride(from: 0, through: 60, by: 5) {
            if second > 0 { clock.advance(5) }
            await collector.collectDue()
            var ids: [MetricID] = []
            if second % 10 == 0 { ids.append(.cpu) }
            if second % 30 == 0 { ids.append(.processes) }
            if second == 60 { ids.append(.diskCapacity) }
            if second == 0 { continue }
            if !ids.isEmpty { _ = await acquired(ids, at: clock.now(), from: store) }
        }
        #expect(await cpu.reads == 8)
        #expect(await processes.reads == 4)
        #expect(await capacity.reads == 2)
        await collector.stop()
    }

    @Test func ticksLandOncePerBucketAndSlowReadingsShareThem() {
        let start = Date(timeIntervalSince1970: 1_790_000_004.2)
        for configuration in [SamplingConfiguration(), .init(profile: .batterySaver), .init(popoverVisible: true), .init(profile: .batterySaver, popoverVisible: true)] {
            #expect(configuration.tick < SamplingConfiguration.gap)
            var time = start, buckets: [Int] = []
            for index in 0..<20 {
                // As late as the timer's tolerance allows on every other tick.
                time += configuration.delay(after: .init(date: time, uptime: 0)) * (index % 2 == 0 ? 1 : 1.1)
                buckets.append(Int(time.timeIntervalSince1970) / Int(configuration.tick))
            }
            #expect(zip(buckets, buckets.dropFirst()).allSatisfy { $1 - $0 == 1 })
            for id in MetricID.allCases { #expect(configuration.interval(for: id).truncatingRemainder(dividingBy: configuration.tick) == 0) }
        }
    }

    @Test func visibilityAndSaverChangesKeepTheSameBaselinesAndSlowCadence() async {
        let clock = TestClock(), store = SnapshotStore()
        let cpu = RecordingProvider(.cpu), processes = RecordingProvider(.processes), capacity = RecordingProvider(.diskCapacity)
        let collector = MonitoringCollector(providers: [cpu, processes, capacity], store: store, now: clock.now)
        await collector.start()
        _ = await acquired([.cpu, .processes, .diskCapacity], at: clock.now(), from: store)
        clock.advance(2)
        await collector.configure(.init(popoverVisible: true))
        await collector.collectDue()
        _ = await acquired([.cpu], at: clock.now(), from: store)
        #expect(await cpu.resets == 1)
        clock.advance(2)
        await collector.configure(.init(profile: .batterySaver, popoverVisible: true))
        await collector.collectDue()
        #expect(await cpu.reads == 2)
        clock.advance(3)
        await collector.collectDue()
        _ = await acquired([.cpu], at: clock.now(), from: store)
        #expect(await processes.reads == 2)
        clock.advance(10)
        await collector.collectDue()
        _ = await acquired([.processes], at: clock.now(), from: store)
        #expect(await capacity.reads == 1)
        #expect(await cpu.maximumConcurrentReads == 1)
        await collector.stop()
    }

    @Test func slowCancelledReadKeepsItsSlotAndCannotPublishAcrossWake() async throws {
        let clock = TestClock(), store = SnapshotStore()
        let cpu = RecordingProvider(.cpu), slow = RecordingProvider(.diskIO, blockFirst: true)
        let collector = MonitoringCollector(providers: [cpu, slow], store: store, now: clock.now)
        await collector.start()
        // Let the gated provider enter before exercising cancellation. It holds back its own round, and no later one.
        while await slow.reads == 0 { await Task.yield() }
        while await cpu.reads == 0 { await Task.yield() }
        for _ in 0..<4 {
            clock.advance(10)
            await collector.collectDue()
            _ = await acquired([.cpu], at: clock.now(), from: store)
        }
        #expect(await slow.reads == 1)
        await collector.setSuspended(true)
        let paused = await store.current(at: clock.now().uptime)
        #expect(paused.cpu.value == nil)
        clock.advance(50)
        await collector.collectDue()
        #expect(await cpu.reads == 5)
        await collector.setSuspended(false)
        await collector.collectDue()
        #expect(await slow.reads == 1)
        await slow.release()
        try await drain(collector)
        let old = await store.current(at: clock.now().uptime)
        #expect(old.diskIO.value == nil)
        clock.advance(10)
        await collector.collectDue()
        _ = await acquired([.diskIO], at: clock.now(), from: store)
        #expect(await slow.resets == 2)
        #expect(await slow.maximumConcurrentReads == 1)
        await collector.stop()
    }

    @Test func storeRejectsLateCompletionsAfterAGapEvenAcrossActorHops() async {
        let store = SnapshotStore(), time = MockSnapshots.referenceTime
        await store.advanceEpoch(2, at: time)
        await store.merge(MockSnapshots.make(.idle)[.cpu], at: time, epoch: 1)
        #expect(await store.current(at: time.uptime).cpu.value == nil)
        await store.advanceEpoch(1, at: time) // An outdated lifecycle call cannot move it backward.
        await store.merge(MockSnapshots.make(.idle)[.cpu], at: time, epoch: 2)
        #expect(await store.current(at: time.uptime).cpu.value != nil)
    }

    @Test func repeatedStartAndConfigurationDoNotMultiplySampling() async {
        let clock = TestClock(), store = SnapshotStore(), cpu = RecordingProvider(.cpu)
        let collector = MonitoringCollector(providers: [cpu], store: store, now: clock.now)
        await collector.start()
        _ = await acquired([.cpu], at: clock.now(), from: store)
        for _ in 0..<20 { await collector.start(configuration: .init(popoverVisible: true)) }
        #expect(await cpu.reads == 1)
        clock.advance(2)
        await collector.collectDue()
        _ = await acquired([.cpu], at: clock.now(), from: store)
        #expect(await cpu.reads == 2)
        await collector.stop()
        clock.advance(100)
        await collector.collectDue()
        #expect(await cpu.reads == 2)
    }

    @Test func saverDeadlinesIncludeNestedSensorsWithoutRefreshingOldAcquisitions() async throws {
        let clock = TestClock(), store = SnapshotStore(), sensors = RecordingProvider(.sensors, blockFirst: true)
        let collector = MonitoringCollector(providers: [sensors], store: store, now: clock.now)
        await collector.start()
        while await sensors.reads == 0 { await Task.yield() }
        await collector.configure(.init(profile: .batterySaver))
        clock.advance(31)
        await sensors.release()
        try await drain(collector)
        // The old normal-profile read keeps its original deadline, not a newly granted minute.
        #expect(await store.current(at: clock.now().uptime).sensors.value == nil)
        await collector.collectDue()
        let current = await acquired([.sensors], at: clock.now(), from: store)
        #expect(current.sensors.maximumAge == 60)
        #expect(current.sensors.value?.first?.measurement.maximumAge == 60)
        #expect(current.hottestCPU(at: clock.now().uptime + 59) != nil)
        #expect(current.hottestCPU(at: clock.now().uptime + 61) == nil)
        await collector.stop()
    }

    @Test func freshnessPublishesWithoutAProviderCompleting() async {
        let store = SnapshotStore(), time = MockSnapshots.referenceTime
        await store.merge(MockSnapshots.make(.idle)[.cpu], at: time)
        var stream = await store.updates(at: time.uptime).makeAsyncIterator()
        _ = await stream.next()
        let later = SampleTime(date: time.date.addingTimeInterval(7), uptime: time.uptime + 7)
        await store.expire(at: later)
        let expired = await stream.next()
        #expect(expired?.cpu.availability == .stale && expired?.cpu.value == nil)
        #expect(expired?.cpu.sampledAt == time)
    }

    @Test func hottestCPUPreservesTheSelectedSensorsOwnAcquisitionTime() throws {
        let original = MockSnapshots.make(.idle)
        let time = original.publishedAt
        let later = SampleTime(date: time.date.addingTimeInterval(2), uptime: time.uptime + 2)
        let list = try #require(original.sensors.value)
        let repackaged = original.applying(.sensors(.init(list, at: later, source: .mock, maximumAge: 6)), at: later)
        #expect(repackaged.hottestCPUSensor(at: later.uptime)?.measurement.sampledAt == time)
        #expect(repackaged.hottestCPUSensor(at: time.uptime + 7) == nil)
    }

    @Test func switchingFromOpenToSaverAcquiresNewDataBeforeTheOldDeadline() async {
        let clock = TestClock(), store = SnapshotStore(), cpu = RecordingProvider(.cpu)
        let collector = MonitoringCollector(providers: [cpu], store: store, now: clock.now)
        await collector.start(configuration: .init(popoverVisible: true))
        _ = await acquired([.cpu], at: clock.now(), from: store)
        // Rapid changes without an intervening sample still use that acquisition's deadline.
        await collector.configure(.init())
        await collector.configure(.init(profile: .batterySaver))
        await collector.collectDue()
        #expect(await cpu.reads == 1)
        clock.advance(2)
        await collector.configure(.init(profile: .batterySaver))
        await collector.collectDue()
        let fresh = await acquired([.cpu], at: clock.now(), from: store)
        #expect(fresh.cpu.maximumAge == 60)
        #expect(fresh.cpu.currentValue(at: clock.now().uptime + 4) != nil)
        #expect(await cpu.resets == 1)
        await collector.stop()
    }
}
