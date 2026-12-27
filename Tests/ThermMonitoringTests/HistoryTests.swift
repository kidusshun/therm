import Foundation
import SQLite3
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
        #expect(try await store.peak("cpuLoad", from: date(-3_000), to: date(610)) == .init(date: date(10), value: 99))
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
        try await store.flush(now: date(90_000))
        #expect(try await store.buckets(from: date(-100_000), to: date(100_000)).map(\.date) == [date(90_000)])
        #expect(try await store.scalar("SELECT count(*) FROM blocks") as? Int64 == 1)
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
        #expect(try await store.buckets(.day, now: date(36_000)).last?.date == date(35_990))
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
        #expect(size < 2 * 1_048_576)
        // A block is dropped as a whole when its first reading is a day old.
        #expect(try await store.buckets(.day, now: date(86_390)).count > 8_640 - 30)
    }

    @Test func blocksKeepEveryReadingToThreeDigits() throws {
        let start = HistoryBlock.start(of: base)
        var full = bucket(start - base + 20, ["cpuLoad": [12.345, 80.06], "diskFree": [101_345_678_901]], apps: [("Xcode", 412.4), ("Safari", 9)], state: .fair)
        full.onPower = false
        let sparse = bucket(start - base + 290, ["cpuLoad": [0]], state: nil)
        let read = try HistoryBlock.decode(HistoryBlock([full, sparse], start: start).encoded()).buckets(from: start)
        #expect(read.map(\.start) == [start + 20, start + 290])
        #expect(read[0].series["cpuLoad"]?.minimum == 12.3 && read[0].series["cpuLoad"]?.maximum == 80.1 && read[0].series["cpuLoad"]?.average == 46.2)
        #expect(read[0].series["diskFree"]?.average == 101_000_000_000)
        #expect(read[0].processes.map(\.name) == ["Xcode", "Safari"] && read[0].processes.first?.cpuPercent == 412)
        #expect(read[0].thermalState == .fair && read[0].onPower == false)
        #expect(read[1].series.count == 1 && read[1].series["cpuLoad"]?.maximum == 0 && read[1].thermalState == nil && read[1].onPower == nil)
    }

    @Test func aBlockIsWrittenOnceItIsOverAndWaitingReadingsAreVisible() async throws {
        let store = HistoryStore(url: temporary()), start = HistoryBlock.start(of: base) - base
        try await store.open()
        for offset in stride(from: 0, to: 300, by: 10) { try await store.write([bucket(start + offset, ["cpuLoad": [5]])], now: date(start + offset)) }
        #expect(try await store.scalar("SELECT count(*) FROM blocks") as? Int64 == 0)
        #expect(try await store.points("cpuLoad", range: .quarterHour, now: date(start + 300)).count == 30)
        try await store.write([bucket(start + 300, ["cpuLoad": [6]])], now: date(start + 300))
        #expect(try await store.scalar("SELECT count(*) FROM blocks") as? Int64 == 1)
        #expect(try await store.points("cpuLoad", range: .quarterHour, now: date(start + 300)).count == 31)
    }

    @Test func aRevisitedBlockKeepsBothPartsAndTrueExtremes() async throws {
        let store = HistoryStore(url: temporary()), start = HistoryBlock.start(of: base) - base
        try await store.open()
        try await store.write([bucket(start, ["cpuLoad": [10]]), bucket(start + 10, ["cpuLoad": [20]])], now: date(start + 20))
        try await store.flush(now: date(start + 20))
        try await store.write([bucket(start + 10, ["cpuLoad": [40]]), bucket(start + 20, ["cpuLoad": [30]])], now: date(start + 30))
        try await store.flush(now: date(start + 30))
        let points = try await store.points("cpuLoad", range: .quarterHour, now: date(start + 30))
        #expect(points.map(\.maximum) == [10, 40, 30] && points.map(\.minimum) == [10, 20, 30])
    }

    @Test func aRelaunchWithinABucketKeepsItsAppsStateAndPower() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        var first = bucket(0, ["cpuLoad": [10]], apps: [("Xcode", 90)], state: .fair)
        first.onPower = true
        try await store.write([first], now: date(5)); try await store.flush(now: date(5))
        try await store.write([bucket(0, ["cpuLoad": [30]], state: nil)], now: date(9)); try await store.flush(now: date(9))
        let merged = try #require(try await store.buckets(.quarterHour, now: date(10)).first)
        #expect(merged.processes.map(\.name) == ["Xcode"] && merged.thermalState == .fair && merged.onPower == true)
    }

    @Test func aDamagedBlockIsOnlyAGap() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        try await store.write([bucket(0, ["cpuLoad": [10]]), bucket(600, ["cpuLoad": [30]])], now: date(610))
        try await store.flush(now: date(610))
        try await store.execute("UPDATE blocks SET data = x'00' WHERE start = (SELECT min(start) FROM blocks)")
        #expect(try await store.points("cpuLoad", range: .quarterHour, now: date(610)).map(\.average) == [30])
    }

    @Test func aFailedWriteIsReportedAndClearsOnceItWorks() async throws {
        let store = HistoryStore(url: temporary())
        try await store.open()
        try await store.execute("ALTER TABLE blocks RENAME TO hidden")
        try await store.write([bucket(0, ["cpuLoad": [10]])], now: date(0))
        await #expect(throws: HistoryError.self) { try await store.flush(now: date(0)) }
        #expect(await store.problem != nil)
        try await store.execute("ALTER TABLE hidden RENAME TO blocks")
        try await store.flush(now: date(0))
        #expect(await store.problem == nil)
        #expect(try await store.scalar("SELECT count(*) FROM blocks") as? Int64 == 1)
    }

    @Test func olderFilesAreConvertedWithoutLosingReadings() async throws {
        let url = temporary()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try OlderFiles.make(at: url, version: 2, sql: """
        INSERT INTO series VALUES (1, 'cpuLoad'), (2, 'cpuTemperature');
        INSERT INTO samples VALUES (1, \(base), 5, 10, 90), (1, \(base + 600), 1, 2, 3), (2, \(base), 50, 51, 52);
        INSERT INTO states VALUES (\(base), 'serious');
        INSERT INTO apps VALUES (\(base), 0, 'Xcode', 300), (\(base), 1, 'Safari', 40);
        INSERT INTO battery VALUES (\(base), 77, 1);
        """)
        let store = HistoryStore(url: url)
        try await store.open()
        #expect(try await store.points("cpuLoad", range: .quarterHour, now: date(610)).map(\.maximum) == [90, 3])
        #expect(try await store.peak("cpuTemperature", from: date(0), to: date(610))?.value == 52)
        let moment = try await store.moment(at: date(0))
        #expect(moment?.apps.map(\.name) == ["Xcode", "Safari"] && moment?.thermalState == .serious)
        #expect(try await store.scalar("SELECT charge FROM battery") as? Double == 77)
        #expect(try await store.scalar("SELECT count(*) FROM sqlite_master WHERE name = 'samples'") as? Int64 == 0)
        #expect(try await store.scalar("PRAGMA user_version") as? Int64 == 3)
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

@Test func readingsFromBeforeSleepAreNotRecent() {
    var recent = RecentHistory()
    let night = MockSnapshots.referenceTime
    recent.append(.init(time: night, values: [.cpuTemperature: 90]))
    // Nine hours later on the clock, but only a minute of uptime.
    recent.append(.init(time: .init(date: night.date.addingTimeInterval(32_400), uptime: night.uptime + 60), values: [.cpuTemperature: 40]))
    #expect(recent.samples.map { $0.values[.cpuTemperature] } == [40])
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

/// Files as earlier versions of Therm wrote them.
enum OlderFiles {
    static func make(at url: URL, version: Int, sql: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw HistoryError.damaged }
        defer { sqlite3_close(handle) }
        let battery = version == 2 ? "CREATE TABLE battery (bucket INTEGER PRIMARY KEY, charge REAL NOT NULL, external INTEGER);" : ""
        let schema = """
        CREATE TABLE series (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
        CREATE TABLE samples (series INTEGER NOT NULL, bucket INTEGER NOT NULL, low REAL NOT NULL, mean REAL NOT NULL, high REAL NOT NULL, PRIMARY KEY (series, bucket)) WITHOUT ROWID;
        CREATE TABLE states (bucket INTEGER PRIMARY KEY, thermal TEXT NOT NULL);
        CREATE TABLE apps (bucket INTEGER NOT NULL, rank INTEGER NOT NULL, name TEXT NOT NULL, cpu REAL NOT NULL, PRIMARY KEY (bucket, rank)) WITHOUT ROWID;
        CREATE TABLE incidents (id TEXT PRIMARY KEY, rule TEXT NOT NULL, started REAL NOT NULL, recovered REAL, peak REAL, apps TEXT NOT NULL);
        """
        guard sqlite3_exec(handle, schema + battery + sql + "PRAGMA user_version=\(version)", nil, nil, nil) == SQLITE_OK else { throw HistoryError.damaged }
    }
}
