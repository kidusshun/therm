import Foundation
import Testing
@testable import ThermMonitoring

@Suite struct BatteryHistoryTests {
    let now = Date(timeIntervalSince1970: 1_790_001_000)
    func record(_ minutesAgo: Double, _ charge: Double, _ onPower: Bool?) -> BatteryRecord { .init(date: now.addingTimeInterval(-minutesAgo * 60), charge: charge, onPower: onPower) }
    func temporary() -> URL { FileManager.default.temporaryDirectory.appending(path: "therm-tests/\(UUID().uuidString)/history.sqlite") }
    func bucket(_ start: Int, _ charge: Double, _ onPower: Bool?) -> HistoryBucket {
        var bucket = HistoryBucket(start: start)
        bucket.series[HistoryMetric.batteryCharge.key] = .init(charge)
        bucket.onPower = onPower
        return bucket
    }

    @Test func everyRangeEndsNowAndKeepsGapsEmpty() {
        for range in BatteryRange.allCases {
            let history = BatteryHistory(range: range, records: [record(5, 70, false)], now: now)
            #expect(history.slots.count == range.rawValue / range.slot)
            #expect(history.domain.contains(now))
            #expect(history.slots.last?.charge == 70 && history.slots.last?.onPower == false)
            #expect(history.slots.dropLast().allSatisfy { $0.charge == nil && $0.onPower == nil })
        }
        #expect(BatteryHistory(range: .day, records: [], now: now).isEmpty)
    }

    @Test func chargingStretchesAndUseAreCounted() {
        // On battery, forty minutes on power, then on battery again after an hour asleep.
        var records = stride(from: 200.0, through: 160, by: -5).map { record($0, 40 + ($0 - 160) / 5, false) }
        records += stride(from: 155.0, through: 115, by: -5).map { record($0, 90 - $0 / 5 + 23, true) }
        records += stride(from: 55.0, through: 0, by: -5).map { record($0, 80 + $0 / 5, false) }
        let history = BatteryHistory(range: .day, records: records, now: now)
        #expect(history.connected.count == 1)
        #expect(history.connected.first.map { $0.upperBound.timeIntervalSince($0.lowerBound) } == 2_700.0)
        #expect(history.secondsOnBattery == Double(9 + 12) * 300)
        #expect(history.used == 8 + 11)
        #expect(history.lastOnPower?.date == records.last { $0.onPower == true }?.date)
        #expect(BatteryHistory(range: .day, records: Array(records.prefix(12)), now: now).lastOnPower == nil)
    }

    @Test func sleepWhileConnectedBreaksTheStripButAMissedRecordDoesNot() {
        let history = BatteryHistory(range: .day, records: [record(100, 80, true), record(90, 81, true), record(20, 100, true)], now: now)
        #expect(history.connected.count == 2)
    }

    @Test func powerIsInferredOnlyFromRealChanges() {
        let charges: [(bucket: Int64, charge: Double)] = [80, 80.2, 79, 79, 82, 90, 90, 89].enumerated().map { (Int64($0.offset * 300), $0.element) }
        #expect(BatteryHistory.inferPower(charges) == [nil, nil, false, false, true, true, true, false])
        #expect(BatteryHistory.inferPower([]).isEmpty)
    }

    @Test func batteryOutlivesOtherReadingsAndIsPurgedAfterAMonth() async throws {
        let store = HistoryStore(url: temporary()), end = Int(now.timeIntervalSince1970) / 300 * 300
        try await store.open()
        try await store.write([bucket(end - 31 * 86_400, 10, false), bucket(end - 20 * 86_400, 50, true), bucket(end - 60, 71, false), bucket(end, 70, false)], now: now)
        try await store.flush(now: now)
        #expect(try await store.scalar("SELECT count(*) FROM blocks") as? Int64 == 2)
        #expect(try await store.battery(.day, now: now).slots.compactMap(\.charge).count == 1)
        let month = try await store.battery(.month, now: now)
        #expect(month.slots.compactMap(\.charge) == [50, 70.5])
        #expect(month.lastOnPower?.charge == 50)
        #expect(try await store.scalar("SELECT count(*) FROM battery") as? Int64 == 3)
        try await store.clear()
        #expect(try await store.battery(.month, now: now).isEmpty)
    }

    @Test func filesFromTheFirstVersionKeepTheirDayOfCharge() async throws {
        let url = temporary(), end = Int(now.timeIntervalSince1970) / 300 * 300
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rows = (0..<12).map { index -> String in
            let charge = index < 6 ? 60 - index : 55 + index
            return "(1, \(end - (11 - index) * 300), \(charge), \(charge), \(charge))"
        }
        try OlderFiles.make(at: url, version: 1, sql: "INSERT INTO series VALUES (1, 'batteryCharge'); INSERT INTO samples VALUES \(rows.joined(separator: ", "));")

        let upgraded = HistoryStore(url: url)
        try await upgraded.open()
        #expect(try await upgraded.scalar("PRAGMA user_version") as? Int64 == 3)
        #expect(try await upgraded.points(HistoryMetric.batteryCharge.key, range: .day, now: now).count == 12)
        let day = try await upgraded.battery(.day, now: now)
        #expect(day.slots.compactMap(\.onPower).first == false)
        #expect(day.slots.last?.onPower == true)
    }

    @Test func theAggregatorRecordsThePowerSource() {
        var aggregator = HistoryAggregator()
        let time = MockSnapshots.referenceTime
        _ = aggregator.add(MockSnapshots.make(.charging), at: time)
        #expect(aggregator.finish()?.onPower == true)
        _ = aggregator.add(MockSnapshots.make(.idle), at: time)
        #expect(aggregator.finish()?.onPower == false)
    }
}

@Test func batteryPowerReadsWrappedNegativeCurrents() {
    #expect(BatteryProvider.watts(["Voltage": 12_000, "InstantAmperage": NSNumber(value: UInt64(bitPattern: -500))]) == -6)
    #expect(BatteryProvider.watts(["Voltage": 12_000, "Amperage": 3_000]) == 36)
    #expect(BatteryProvider.watts(["Voltage": 12_000]) == nil)
    #expect(BatteryProvider.watts(["Voltage": 12_000, "InstantAmperage": 9_000_000]) == nil)
}

@Test func coreKindsAreCompleteOrAbsent() {
    #expect(CoreKinds.order([0: .efficiency, 1: .performance]) == [.efficiency, .performance])
    #expect(CoreKinds.order([0: .efficiency, 2: .performance]).isEmpty)
    let usage = CPUUsage(overallPercent: 1, perCorePercent: [1, 2], systemPercent: 0, userPercent: 1, idlePercent: 99, loadAverages: [], uptimeSeconds: 1, coreKinds: [.efficiency])
    #expect(usage.coreKinds.isEmpty)
}

@Test func helpersBelongToTheOutermostApp() {
    #expect(NativeProcessAccess.appBundle(inside: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper") == "/Applications/Browser.app")
    #expect(NativeProcessAccess.appBundle(inside: "/usr/libexec/tool") == nil)
}
