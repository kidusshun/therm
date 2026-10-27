import Foundation
import Darwin
import Testing
@testable import ThermMonitoring

private let time = MockSnapshots.referenceTime

@Test func availabilityUsesMonotonicAcquisitionTime() {
    let reading = MetricReading(42.0, at: time, source: .mock, maximumAge: 5)
    #expect(reading.currentValue(at: time.uptime + 5) == 42)
    #expect(reading.currentValue(at: time.uptime + 5.01) == nil)
    #expect(reading.status(at: time.uptime - 1) == .stale)
    #expect(reading.status(at: .nan) == .stale)
    let expired = reading.invalidatingExpired(at: time.uptime + 6)
    #expect(expired.value == nil && expired.availability == .stale)
    #expect(expired.sampledAt == time)
    let denied = MetricReading<Double>(unavailable: .denied, at: time, source: .appleSMC, maximumAge: 5)
    #expect(denied.currentValue(at: time.uptime) == nil)
    #expect(denied.status(at: time.uptime + 100) == .denied)
}

@Test func coldStartNeverHydratesHistory() async throws {
    let history = try JSONEncoder().encode(MockSnapshots.make(.idle))
    let decoded = try JSONDecoder().decode(MetricSnapshot.self, from: history)
    #expect(decoded.cpu.value != nil)
    let live = await SnapshotStore(at: time).current(at: time.uptime)
    #expect(live.cpu.availability == .missing)
    #expect(live.cpu.value == nil && live.sensors.value == nil)
}

@Test func mocksAreDeterministicAndExerciseRequiredStates() {
    for scenario in MockScenario.allCases { #expect(MockSnapshots.make(scenario) == MockSnapshots.make(scenario)) }
    #expect(MockSnapshots.make(.charging).battery.value?.state == .charging)
    #expect(MockSnapshots.make(.seriousThermal).thermalState.value == .serious)
    #expect(MockSnapshots.make(.elevatedLoad).processes.value?.entries.first?.cpuPercent == 140)
    #expect(MockSnapshots.make(.missingSensors).hottestCPU(at: time.uptime) == nil)
    #expect(MockSnapshots.make(.deniedAccess).sensors.availability == .denied)
    #expect(MockSnapshots.make(.staleData).cpu.availability == .stale)
    #expect(MockSnapshots.make(.staleData).cpu.value == nil)
}

@Test func hottestCPURequiresEligibleCurrentProcessorZones() throws {
    let original = MockSnapshots.make(.idle)
    let batteryOnly = try #require(original.sensors.value?.filter { $0.location == .battery })
    let snapshot = original.applying(.sensors(.init(batteryOnly, at: time, source: .mock, maximumAge: 6)), at: time)
    #expect(snapshot.hottestCPU(at: time.uptime) == nil)
    #expect(original.hottestCPU(at: time.uptime) == 42)
    #expect(original.hottestCPU(at: time.uptime + 7) == nil)
    let excluded = SensorReading(id: "test:cpu", label: "Unvalidated CPU zone", location: .cpuZone,
                                 locationConfidence: "unvalidated", unit: .celsius, useForDefaultCPU: false,
                                 measurement: .init(90, at: time, source: .mock, maximumAge: 6))
    let excludedSnapshot = original.applying(.sensors(.init([excluded], at: time, source: .mock, maximumAge: 6)), at: time)
    #expect(excludedSnapshot.hottestCPU(at: time.uptime) == nil)
}

private struct FailingProvider: MetricProvider {
    let id: MetricID
    let source: MetricSource = .mock
    init(id: MetricID = .sensors) { self.id = id }
    func read(at time: SampleTime) async throws -> MetricUpdate { throw ProviderFailure(.denied) }
}
private struct WrongIdentityProvider: MetricProvider {
    let id: MetricID = .cpu
    func read(at time: SampleTime) async throws -> MetricUpdate { MockSnapshots.make(.idle, at: time)[.memory] }
}

@Test func failedProviderDoesNotDiscardSuccessfulPeers() async {
    let store = SnapshotStore(at: time)
    let collector = MonitoringCollector(providers: [MockMetricProvider(id: .cpu, scenario: .idle), FailingProvider()], store: store, now: { time })
    await collector.collectOnce()
    let snapshot = await store.current(at: time.uptime)
    #expect(snapshot.cpu.value?.overallPercent == 4)
    #expect(snapshot.sensors.availability == .denied && snapshot.sensors.value == nil)
    #expect(snapshot.processes.availability == .missing)
}

@Test func providerCannotOverwriteAnotherMetricsPayload() async {
    let store = SnapshotStore(at: time)
    let collector = MonitoringCollector(providers: [WrongIdentityProvider(), MockMetricProvider(id: .memory, scenario: .idle)], store: store, now: { time })
    await collector.collectOnce()
    let snapshot = await store.current(at: time.uptime)
    #expect(snapshot.cpu.availability == .failed)
    #expect(snapshot.memory.value != nil)
}

@Test func subscribersReceiveTheSameImmutableSnapshot() async {
    let store = SnapshotStore(at: time)
    var ui = await store.updates().makeAsyncIterator()
    var history = await store.updates().makeAsyncIterator()
    var alerts = await store.updates().makeAsyncIterator()
    var explanations = await store.updates().makeAsyncIterator()
    let initial = await ui.next()
    _ = await history.next(); _ = await alerts.next(); _ = await explanations.next()
    await store.merge(MockSnapshots.make(.idle)[.cpu], at: time)
    let a = await ui.next(), b = await history.next(), c = await alerts.next(), d = await explanations.next()
    #expect(a == b && b == c && c == d)
    #expect(a?.cpu.value?.overallPercent == 4)
    #expect(initial?.cpu.value == nil)
}

@Test func failureReplacesThePreviousValueAndKeepsItsProvenance() async {
    let store = SnapshotStore(at: time)
    await store.merge(MockSnapshots.make(.idle)[.cpu], at: time)
    let collector = MonitoringCollector(providers: [FailingProvider(id: .cpu)], store: store, now: { time })
    await collector.collectOnce()
    let snapshot = await store.current(at: time.uptime)
    #expect(snapshot.cpu.availability == .denied && snapshot.cpu.value == nil)
    #expect(snapshot.cpu.source == .mock)
}

@Test func freshnessIsIndependentForEachSamplingClassAndSensor() throws {
    let snapshot = MockSnapshots.make(.idle)
    let atSeven = snapshot.invalidatingExpired(at: time.uptime + 7)
    #expect(atSeven.cpu.value == nil && atSeven.processes.value != nil)
    #expect(snapshot.invalidatingExpired(at: time.uptime + 16).batteryHealth.value != nil)
    #expect(snapshot.invalidatingExpired(at: time.uptime + 91).batteryHealth.value == nil)
    let sensor = try #require(snapshot.sensors.value?.first)
    let later = SampleTime(date: time.date.addingTimeInterval(10), uptime: time.uptime + 10)
    let freshListWithOldSensor = snapshot.applying(.sensors(.init([sensor], at: later, source: .mock, maximumAge: 6)), at: later)
    let effective = freshListWithOldSensor.invalidatingExpired(at: later.uptime)
    #expect(effective.sensors.availability == .available)
    #expect(effective.sensors.value?.first?.measurement.availability == .stale)
    #expect(effective.sensors.value?.first?.measurement.value == nil)
}

@Test @MainActor func presentationConsumesValuesOnMainActor() {
    let presentation = MonitoringPresentation(at: time)
    presentation.apply(MockSnapshots.make(.idle))
    #expect(presentation.currentSnapshot(at: time.uptime).cpu.value?.overallPercent == 4)
    #expect(presentation.currentSnapshot(at: time.uptime + 7).cpu.value == nil)
    #expect(!MonitoringPreferences().notificationsEnabled && !MonitoringPreferences().loginStartupEnabled)
    #expect(AlertRule.defaults.first { $0.id == .temperature }?.enabled == false)
}

@Test func unsupportedThermalHardwareNeedsNoSMCConnection() async throws {
    let update = try await SMCThermalProvider(supportsM4Pro: false).read(at: time)
    let snapshot = MetricSnapshot(at: time, updates: [update])
    #expect(snapshot.sensors.availability == .unsupported)
    #expect(snapshot.hottestCPU(at: time.uptime) == nil)
}

private actor ExecutorProbeProvider: MetricProvider {
    nonisolated let id: MetricID = .cpu
    private(set) var ranOnMainThread: Bool?
    func read(at time: SampleTime) async throws -> MetricUpdate {
        ranOnMainThread = pthread_main_np() != 0
        return MockSnapshots.make(.idle, at: time)[.cpu]
    }
}

@Test @MainActor func collectionLeavesMainActorBeforeReadingProviders() async {
    let provider = ExecutorProbeProvider()
    let collector = MonitoringCollector(providers: [provider], store: SnapshotStore(at: time), now: { time })
    await collector.collectOnce()
    #expect(await provider.ranOnMainThread == false)
}
