import Foundation
import Testing
@testable import ThermMonitoring
@testable import ThermUI

@MainActor @Suite struct WindowModelTests {
    let suite = "com.kidusshun.Therm.tests.\(UUID().uuidString)"
    let file = FileManager.default.temporaryDirectory.appending(path: "therm-\(UUID().uuidString).sqlite")
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    func makeApp(_ access: SystemAccess = .none) -> AppModel { AppModel(defaults: defaults, historyURL: file, access: access) }
    func cleanUp() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file)
    }
    func bucket(_ date: Date, load: Double, app name: String) -> HistoryBucket {
        var bucket = HistoryBucket(start: Int(date.timeIntervalSince1970) / 10 * 10)
        bucket.series[HistoryMetric.cpuLoad.key] = .init(load)
        bucket.thermalState = .fair
        bucket.processes = [.init(id: .init(pid: 1, startTime: 1), name: name, cpuPercent: load)]
        return bucket
    }

    @Test func aSpikeInsideAWideRangeLeadsToTheAppsRecordedThen() async throws {
        defer { cleanUp() }
        let now = Date()
        let app = makeApp()
        try await app.history.store.open()
        // One busy bucket among quiet ones. At 24 hours it shares a chart point with its neighbours.
        let buckets = (0..<600).map { index -> HistoryBucket in
            let date = now.addingTimeInterval(Double(index * 10 - 20_000))
            return index == 300 ? bucket(date, load: 95, app: "Spike") : bucket(date, load: 5, app: "Quiet")
        }
        try await app.history.store.write(buckets, now: now)

        let details = DetailsModel(app: app)
        details.range = .day
        await details.load(now: now)
        let data = try #require(details.charts[HistoryMetric.cpuLoad.key])
        #expect(data.peak?.value == 95)
        let point = try #require(data.points.first { $0.maximum == 95 })
        await details.investigate(HistoryMetric.cpuLoad.key, at: point.date)
        #expect(details.pin?.moment?.apps.map(\.name) == ["Spike"])
        #expect(details.pin?.moment?.thermalState == .fair)

        // The pinned moment stays while the user looks at other sections.
        details.section = .memory
        #expect(details.pin != nil)
        await app.history.store.close()
    }

    @Test func storedMomentsSurviveARelaunch() async throws {
        defer { cleanUp() }
        let now = Date()
        let first = makeApp()
        await first.openHistory()
        try await first.history.store.write([bucket(now.addingTimeInterval(-300), load: 70, app: "Before")], now: now)
        await first.history.store.close()

        let second = makeApp()
        await second.openHistory()
        let details = DetailsModel(app: second)
        await details.load(now: now)
        let peak = try #require(details.charts[HistoryMetric.cpuLoad.key]?.peak)
        await details.investigate(HistoryMetric.cpuLoad.key, at: peak.date)
        #expect(details.pin?.moment?.apps.first?.name == "Before")
        await second.history.store.close()
    }

    @Test func gapsSplitTheLineAndHaveNoPointUnderThePointer() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let points = [0.0, 10, 20, 400, 410].map { HistoryPoint(date: start.addingTimeInterval($0), minimum: 1, average: 2, maximum: 3) }
        let data = ChartData(range: .quarterHour, end: start.addingTimeInterval(500), points: points, peak: nil)
        #expect(data.runs.map(\.count) == [3, 2])
        #expect(data.point(near: start.addingTimeInterval(200)) == nil)
        #expect(data.point(near: start.addingTimeInterval(396))?.date == points[3].date)
    }

    @Test func timeAxesUseRoundClockTimes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 5 * 3_600 + 1_800)!
        let start = calendar.date(from: .init(year: 2026, month: 3, day: 4, hour: 8, minute: 12))!
        let marks = Format.clockMarks(start...start.addingTimeInterval(900), every: 300, calendar: calendar)
        #expect(marks.map { calendar.component(.minute, from: $0) } == [15, 20, 25])
    }

    @Test func barsCoverTheirPointsAndKeepTheHighestReading() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let points = (0..<60).map { HistoryPoint(date: start.addingTimeInterval(Double($0) * 60), minimum: 1, average: 10, maximum: $0 == 30 ? 90 : 12) }
        let bars = ChartData(range: .sixHours, end: start.addingTimeInterval(3_600), points: points, peak: nil).bars
        #expect(bars.count <= 16)
        #expect(bars.map(\.maximum).max() == 90)
        #expect(bars.allSatisfy { abs($0.average - 10) < 0.001 && $0.length == 240 })
    }

    @Test func menuBarNamesEveryReading() {
        defer { cleanUp() }
        let app = makeApp()
        app.preferences.temperatureUnit = .celsius
        app.preferences.menuBarMetrics = [.cpuTemperature, .battery]
        let time = SampleTime.now
        app.apply(MockSnapshots.make(.idle, at: time), at: time)
        #expect(app.menuBarItems(at: time.uptime).map(\.label) == ["Temp", "Battery"])
        #expect(app.menuBar(at: time.uptime).text == "42°  64%")
        #expect(MenuBarImage.draw(app.menuBarItems(at: time.uptime)).size.width > 40)
    }

    @Test func scalesStayPutAcrossRanges() {
        #expect(ChartScale.percent.limits(12, 3) == 0...100)
        #expect(ChartScale.temperature(.celsius, 20...100).limits(60, 40) == 20...100)
        #expect(ChartScale.temperature(.celsius, 20...100).limits(104, 40) == 20...110)
        #expect(ChartScale.rate.limits(3 * 1_048_576, 0) == 0...(5 * 1_048_576))
    }

    @Test func incidentsAppearAndAreStoredButNotifyOnlyWhenAllowed() async throws {
        defer { cleanUp() }
        var sent: [String] = []
        var access = SystemAccess.none
        access.notify = { _, title, _ in sent.append(title) }
        let app = makeApp(access)
        await app.openHistory()
        app.surfaces = [.summary]

        func run(_ scenario: MockScenario, seconds: ClosedRange<Int>) async {
            for second in seconds {
                let time = SampleTime(date: Date(), uptime: ProcessInfo.processInfo.systemUptime + Double(second))
                await app.handle(app.apply(MockSnapshots.make(scenario, at: time), at: time))
            }
        }
        await run(.elevatedLoad, seconds: 0...40)
        #expect(app.incidents.map(\.rule) == [.highCPU])
        #expect(sent.isEmpty)
        #expect(try await app.history.store.incidents().count == 1)

        await run(.idle, seconds: 41...42)
        #expect(app.incidents.first?.recoveredAt != nil)
        #expect(try await app.history.store.incidents().first?.recoveredAt != nil)

        // The cooldown began with the first incident, so allowing notifications now stays quiet until it ends.
        app.preferences.notificationsEnabled = true
        await run(.elevatedLoad, seconds: 700...740)
        #expect(sent == ["High CPU load"])
        #expect(app.incidents.count == 2)
        await app.history.store.close()
    }

    @Test func incidentsLeaveTheListAfterADay() async throws {
        defer { cleanUp() }
        let old = SampleTime(date: Date().addingTimeInterval(-200_000), uptime: 0)
        let first = makeApp()
        await first.openHistory()
        try await first.history.store.save(.init(id: UUID(), ruleID: .highCPU, startedAt: old, recoveredAt: old, peakValue: 90, processes: []))
        await first.history.store.close()

        let app = makeApp()
        await app.openHistory()
        #expect(app.incidents.isEmpty)
        let time = SampleTime.now
        app.preferences.alertRules[0].sustainedSeconds = 0
        app.apply(MockSnapshots.make(.elevatedLoad, at: time), at: time)
        app.apply(MockSnapshots.make(.idle, at: time), at: time)
        #expect(app.incidents.first?.recoveredAt != nil)
        let later = SampleTime(date: time.date.addingTimeInterval(90_000), uptime: time.uptime + 10)
        app.apply(MockSnapshots.make(.idle, at: later), at: later)
        #expect(app.incidents.isEmpty)
        await app.history.store.close()
    }

    @Test func oneUnknownRuleLeavesTheOthersAlone() throws {
        let saved = Data(#"{"alertRules":[{"id":"fromTheFuture","enabled":true},{"id":"highCPU","enabled":false,"threshold":65,"sustainedSeconds":30,"cooldownSeconds":600}]}"#.utf8)
        let rules = try JSONDecoder().decode(MonitoringPreferences.self, from: saved).alertRules
        #expect(rules.count == AlertRule.defaults.count)
        #expect(rules.first { $0.id == .highCPU }.map { !$0.enabled && $0.threshold == 65 } == true)
    }

    @Test func preferencesSurviveRelaunchAndIgnoreUnknownOrDamagedFields() throws {
        defer { cleanUp() }
        let app = makeApp()
        app.preferences.temperatureUnit = .fahrenheit
        app.preferences.alertRules[0].threshold = 65
        app.preferences.hiddenCards = [.disk]
        app.preferences.menuBarLabels = false
        let relaunched = makeApp()
        #expect(relaunched.preferences.temperatureUnit == .fahrenheit)
        #expect(relaunched.preferences.alertRules[0].threshold == 65)
        #expect(relaunched.preferences.hiddenCards == [.disk] && !relaunched.preferences.menuBarLabels)
        #expect(!relaunched.preferences.notificationsEnabled)

        let old = Data(#"{"temperatureUnit":"celsius","samplingProfile":"warp","loginStartupEnabled":true}"#.utf8)
        let decoded = try JSONDecoder().decode(MonitoringPreferences.self, from: old)
        #expect(decoded.temperatureUnit == .celsius)
        #expect(decoded.samplingProfile == .normal)
        #expect(decoded.alertRules == AlertRule.defaults)
        #expect(decoded.hiddenCards.isEmpty && decoded.menuBarLabels)
    }

    @Test func clearingHistoryKeepsSettingsAndRemovesPastIncidents() async throws {
        defer { cleanUp() }
        let app = makeApp()
        app.preferences.temperatureUnit = .fahrenheit
        try await app.history.store.open()
        let time = SampleTime.now
        try await app.history.store.save(.init(id: UUID(), ruleID: .lowDisk, startedAt: time, recoveredAt: time, peakValue: 1, processes: []))
        await app.openHistory()
        #expect(app.incidents.count == 1)
        await app.clearHistory()
        #expect(app.incidents.isEmpty)
        #expect(try await app.history.store.incidents().isEmpty)
        #expect(app.preferences.temperatureUnit == .fahrenheit)
        await app.history.store.close()
    }
}
