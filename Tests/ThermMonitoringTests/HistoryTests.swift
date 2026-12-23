import Foundation
import Testing
@testable import ThermMonitoring

@Suite struct HistoryTests {
    let base = 1_790_000_000
    func date(_ offset: Int) -> Date { Date(timeIntervalSince1970: Double(base + offset)) }
    func temporary() -> URL { FileManager.default.temporaryDirectory.appending(path: "therm-tests/\(UUID().uuidString)/history.sqlite") }
    func bucket(_ offset: Int, _ values: [String: [Double]], apps: [(String, Double)] = [], state: ThermalState? = .nominal) -> HistoryBucket {
        var bucket = HistoryBucket(start: base + offset)
        for (key, list) in values {
            var aggregate = HistoryAggregate(list[0])
            list.dropFirst().forEach { aggregate.add($0) }
            bucket.series[key] = aggregate
        }
        bucket.thermalState = state
        bucket.processes = apps.enumerated().map { .init(id: .init(pid: Int32($0.offset), startTime: 1), name: $0.element.0, cpuPercent: $0.element.1) }
        return bucket
    }

    @Test func aggregatorKeepsSpikesAndLeavesSleepAsAGap() {
        var aggregator = HistoryAggregator()
        func snapshot(_ load: Double, _ offset: Double) -> (MetricSnapshot, SampleTime) {
            let time = SampleTime(date: date(0).addingTimeInterval(offset), uptime: offset)
            let cpu = CPUUsage(overallPercent: load, perCorePercent: [], systemPercent: 0, userPercent: 0, idlePercent: 0, loadAverages: [], uptimeSeconds: 0)
            return (.init(at: time, updates: [.cpu(.init(cpu, at: time, source: .mock, maximumAge: 6))]), time)
        }
        var finished: [HistoryBucket] = []
        for (load, offset) in [(10.0, 0.0), (95, 4), (15, 8), (20, 12), (30, 3_600)] {
            let (value, time) = snapshot(load, offset)
            if let bucket = aggregator.add(value, at: time) { finished.append(bucket) }
        }
        finished.append(aggregator.finish()!)
        #expect(finished.map { $0.start - base } == [0, 10, 3_600])
        #expect(finished[0].series["cpuLoad"]?.maximum == 95)
        #expect(finished[0].series["cpuLoad"]?.average == 40)
        #expect(aggregator.finish() == nil)
    }

    @Test func expiredReadingsAreNotStored() {
        var aggregator = HistoryAggregator()
        let old = MockSnapshots.make(.idle)
        let later = SampleTime(date: old.publishedAt.date.addingTimeInterval(500), uptime: old.publishedAt.uptime + 500)
        #expect(aggregator.add(old, at: later) == nil)
        #expect(aggregator.finish() == nil)
    }

    @Test func pointsPeaksAndMoments() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        try await store.write([bucket(0, ["cpuLoad": [10, 20]], apps: [("Xcode", 300), ("Safari", 40)], state: .serious),
                               bucket(10, ["cpuLoad": [90, 99]]), bucket(600, ["cpuLoad": [30]])], now: date(610))
        let points = try await store.points("cpuLoad", range: .quarterHour, now: date(610))
        #expect(points.map(\.maximum) == [20, 99, 30])
        #expect(points.map(\.date) == [date(0), date(10), date(600)])
        #expect(try await store.peak("cpuLoad", range: .hour, now: date(610)) == .init(date: date(10), value: 99))
        let moment = try await store.moment(at: date(4))
        #expect(moment?.apps.map(\.name) == ["Xcode", "Safari"])
        #expect(moment?.thermalState == .serious)
        #expect(try await store.moment(at: date(300)) == nil)
        #expect(try await store.points("nothing", range: .day, now: date(610)).isEmpty)
    }

    @Test func longRangesStayBoundedAndKeepSpikes() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        try await store.write((0..<8_640).map { bucket($0 * 10, ["cpuLoad": [$0 == 5_000 ? 100 : 5]]) }, now: date(86_390))
        for range in HistoryRange.allCases {
            let points = try await store.points("cpuLoad", range: range, now: date(86_390))
            #expect(points.count <= 361)
        }
        let day = try await store.points("cpuLoad", range: .day, now: date(86_390))
        #expect(day.map(\.maximum).max() == 100)
        #expect(day.allSatisfy { $0.average < 20 })
    }

    @Test func retentionRemovesOldRows() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        try await store.write([bucket(0, ["cpuLoad": [1]], apps: [("Old", 1)])], now: date(0))
        try await store.write([bucket(90_000, ["cpuLoad": [2]])], now: date(90_000))
        #expect(try await store.scalar("SELECT count(*) FROM samples") as? Int64 == 1)
        #expect(try await store.scalar("SELECT count(*) FROM apps") as? Int64 == 0)
    }

    @Test func sizeStaysUnderTheLimitAndNewestDataSurvives() async throws {
        let limit = 2 * 1_048_576
        let store = HistoryStore(url: temporary(), sizeLimit: limit)
        try await store.open()
        let keys = (0..<36).map { "series\($0)" }
        var largest = 0
        for batch in 0..<120 {
            try await store.write((0..<30).map { index in
                bucket((batch * 30 + index) * 10, Dictionary(uniqueKeysWithValues: keys.map { ($0, [Double(index)]) }))
            }, now: date(batch * 300 + 300))
            largest = max(largest, await store.fileSize)
        }
        #expect(largest <= limit)
        #expect(try await store.scalar("SELECT max(bucket) FROM samples") as? Int64 == Int64(base + 35_990))
    }

    @Test func aFullDayFitsComfortably() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        let keys = (0..<36).map { "series\($0)" }
        let apps = (0..<5).map { ("Example application helper \($0)", 12.5) }
        for start in stride(from: 0, to: 8_640, by: 360) {
            try await store.write((start..<start + 360).map { index in
                bucket(index * 10, Dictionary(uniqueKeysWithValues: keys.map { ($0, [Double(index) * 1.37]) }), apps: apps)
            }, now: date(86_390))
        }
        let size = await store.fileSize
        print("Full day: \(size / 1_024) KiB")
        #expect(size < HistoryStore.sizeLimit)
        #expect(try await store.scalar("SELECT count(DISTINCT bucket) FROM samples") as? Int64 == 8_640)
    }

    @Test func damagedFilesAreReportedAndOnlyRebuiltOnRequest() async throws {
        let url = temporary()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let junk = Data("this is not a database, just enough text to fill a header".utf8)
        try junk.write(to: url)
        let store = HistoryStore(url: url)
        await #expect(throws: HistoryError.damaged) { try await store.open() }
        #expect(await store.problem == .damaged)
        #expect(try Data(contentsOf: url) == junk)
        try await store.rebuild()
        #expect(await store.problem == nil)
        try await store.write([bucket(0, ["cpuLoad": [1]])], now: date(0))
    }

    @Test func newerSchemasAreLeftAlone() async throws {
        let url = temporary()
        let store = HistoryStore(url: url)
        try await store.open()
        try await store.execute("PRAGMA user_version=9")
        await store.close()
        let second = HistoryStore(url: url)
        await #expect(throws: HistoryError.newerVersion) { try await second.open() }
    }

    @Test func reopeningKeepsDataAndClearingRemovesIt() async throws {
        let url = temporary()
        let store = HistoryStore(url: url)
        try await store.open()
        try await store.write([bucket(0, ["cpuLoad": [7]], apps: [("Secret project", 9)])], now: date(0))
        await store.close()
        let second = HistoryStore(url: url)
        try await second.open()
        #expect(try await second.points("cpuLoad", range: .hour, now: date(5)).count == 1)
        try await second.clear()
        #expect(try await second.points("cpuLoad", range: .hour, now: date(5)).isEmpty)
        await second.close()
        #expect(try Data(contentsOf: url).range(of: Data("Secret project".utf8)) == nil)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func recorderKeepsRecentBucketsWhileTheStoreIsUnavailable() async throws {
        let store = HistoryStore(url: temporary())
        let recorder = HistoryRecorder(store: store)
        let start = Date()
        for second in stride(from: 0, to: 120, by: 5) {
            let time = SampleTime(date: start.addingTimeInterval(Double(second)), uptime: 1_000 + Double(second))
            await recorder.record(MockSnapshots.make(.idle, at: time), at: time)
        }
        try await store.open()
        await recorder.flush()
        #expect(try await store.points("cpuTemperature", range: .hour, now: start.addingTimeInterval(130)).count >= 12)
    }
}

@Test func seedingATrendKeepsOriginalTimesAndNeverOverwritesLiveSamples() {
    let now = MockSnapshots.referenceTime
    func point(_ age: Double, _ value: Double) -> HistoryPoint { .init(date: now.date.addingTimeInterval(-age), minimum: value, average: value, maximum: value) }
    var recent = RecentHistory()
    recent.seed([.cpuLoad: [point(2_000, 1), point(60, 2), point(10, 3)]], now: now)
    #expect(recent.samples.map { $0.values[.cpuLoad] } == [2, 3])
    #expect(recent.samples.last?.time.uptime == now.uptime - 10)
    recent.seed([.cpuLoad: [point(5, 9)]], now: now)
    #expect(recent.samples.count == 2)
}
