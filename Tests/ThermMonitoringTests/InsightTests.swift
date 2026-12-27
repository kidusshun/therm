import Foundation
import Testing
@testable import ThermMonitoring

private func time(_ offset: Double) -> SampleTime { .init(date: Date(timeIntervalSince1970: 1_790_000_000 + offset), uptime: 1_000 + offset) }

private func snapshot(_ offset: Double, load: Double? = 5, apps: [(String, Double)]? = [("Xcode", 5)], thermal: ThermalState = .nominal,
                      battery: BatteryUsage? = nil, celsius: Double? = 45, freeGiB: Double? = nil, pressure: MemoryPressure? = nil) -> MetricSnapshot {
    let now = time(offset)
    func reading<T>(_ value: T) -> MetricReading<T> { .init(value, at: now, source: .mock, maximumAge: 6) }
    var updates: [MetricUpdate] = [.thermalState(reading(thermal))]
    if let load {
        updates.append(.cpu(reading(.init(overallPercent: load, perCorePercent: [], systemPercent: 0, userPercent: 0, idlePercent: 0,
                                          loadAverages: [], uptimeSeconds: 0))))
    }
    if let apps {
        updates.append(.processes(reading(.init(entries: apps.enumerated().map {
            .init(id: .init(pid: Int32($0.offset), startTime: 1), name: $0.element.0, cpuPercent: $0.element.1)
        }, deniedCount: 0, disappearedCount: 0))))
    } else { updates.append(.unavailable(.processes, status: .denied, at: now)) }
    if let battery { updates.append(.battery(reading(battery))) }
    if let celsius {
        updates.append(.sensors(reading([SensorReading(id: "cpu", label: "", location: .cpuZone, locationConfidence: "", unit: .celsius,
                                                      useForDefaultCPU: true, measurement: reading(celsius))])))
    }
    if let freeGiB { updates.append(.diskCapacity(reading(.init(totalBytes: 500 << 30, availableBytes: UInt64(freeGiB * 1_073_741_824))))) }
    if let pressure {
        updates.append(.memory(reading(.init(totalBytes: 1, usedBytes: 1, activeBytes: 0, inactiveBytes: 0, wiredBytes: 0, compressedBytes: 0,
                                             cachedBytes: 0, appBytes: 0, swap: nil, swapAvailability: .missing, pressure: pressure,
                                             pressureAvailability: .available))))
    }
    return .init(at: now, updates: updates)
}

private func battery(_ percent: Double, _ state: BatteryState) -> BatteryUsage {
    .init(chargePercent: percent, state: state, powerSource: state == .discharging ? .battery : .external, temperatureCelsius: nil, remainingSeconds: nil)
}

@Suite struct ExplainerTests {
    func run(_ snapshots: [(Double, MetricSnapshot)]) -> [String] {
        var explainer = Explainer()
        return snapshots.map { explainer.update($0.1, at: 1_000 + $0.0) }
    }

    @Test func loadMustLastBeforeItIsCalledSustained() {
        let apps = [("Xcode", 400.0), ("Safari", 60)]
        let text = run(stride(from: 0.0, through: 40, by: 5).map { ($0, snapshot($0, load: 80, apps: apps)) })
        #expect(text[0] == "CPU load just rose. Xcode and Safari are the busiest apps.")
        #expect(text[5].hasPrefix("CPU load just rose."))
        #expect(text[6] == "CPU load has stayed high. Xcode and Safari are the busiest apps.")
    }

    @Test func loadIsDescribedOnce() {
        let text = run(stride(from: 0.0, through: 60, by: 5).map { ($0, snapshot($0, load: $0 <= 40 ? 80 : 40)) })
        #expect(text[12].hasPrefix("CPU load has stayed high.") && !text[12].contains("moderate"))
    }

    @Test func aGapRestartsTheClock() {
        let text = run([(0, snapshot(0, load: 90)), (5, snapshot(5, load: 90)), (600, snapshot(600, load: 90))])
        #expect(text[2].hasPrefix("CPU load just rose."))
    }

    @Test func namesHoldStillThroughOneNoisySample() {
        var explainer = Explainer()
        for offset in stride(from: 0.0, through: 60, by: 5) {
            _ = explainer.update(snapshot(offset, load: 80, apps: [("Xcode", 300), ("Safari", 90)]), at: 1_000 + offset)
        }
        let text = explainer.update(snapshot(65, load: 80, apps: [("Xcode", 280), ("mdworker", 95), ("Safari", 60)]), at: 1_065)
        #expect(text.contains("Xcode and Safari"))
    }

    @Test func windowServerIsNotBlamedOnAnApp() {
        let text = run([(0, snapshot(0, load: 70, apps: [("WindowServer", 180), ("Zen", 40)]))])[0]
        #expect(text == "CPU load just rose. Most of it is screen drawing, which can’t be tied to one app.")
    }

    @Test func chargingIsOnlyAPossibleContributor() {
        #expect(run([(0, snapshot(0, battery: battery(50, .charging)))])[0] == "Charging may be adding warmth. CPU load is low.")
        #expect(run([(0, snapshot(0, battery: battery(80, .pluggedIn)))])[0] == "CPU load is low.")
    }

    @Test func pressureLeadsAndTwoSentencesAreTheLimit() {
        let text = run([(0, snapshot(0, load: 90, apps: [("Xcode", 400)], thermal: .serious, battery: battery(50, .charging)))])[0]
        #expect(text == "macOS reports serious thermal pressure. CPU load just rose. Xcode is the busiest app.")
    }

    @Test func missingDataIsAdmitted() {
        #expect(run([(0, snapshot(0, load: 90, apps: nil))])[0].hasSuffix("Therm can’t see which apps are busy."))
        #expect(run([(0, snapshot(0, celsius: nil))])[0] == "CPU load is low. The CPU temperature isn’t available.")
        #expect(run([(100, snapshot(0, load: 90))])[0] == "Waiting for fresh readings.")
    }

    @Test func warmingComparesWithTheRecentLow() {
        var recent = RecentHistory()
        recent.append(.init(time: time(-300), values: [.cpuTemperature: 45]))
        var explainer = Explainer()
        let text = explainer.update(snapshot(0, celsius: 70), recent: recent, at: 1_000)
        #expect(text.hasPrefix("The CPU is well above its low of the last 15 minutes, though macOS reports a normal thermal state."))
    }

    @Test func neverClaimsSafety() {
        for scenario in MockScenario.allCases {
            var explainer = Explainer()
            let text = explainer.update(MockSnapshots.make(scenario), at: MockSnapshots.referenceTime.uptime).lowercased()
            #expect(!text.isEmpty)
            for word in ["safe", "caused by", "healthy", "nothing wrong"] { #expect(!text.contains(word)) }
        }
    }
}

@Suite struct AlertEngineTests {
    func opened(_ events: [AlertEvent]) -> [AlertRule.ID] { events.compactMap { if case .opened(let incident, _) = $0 { incident.ruleID } else { nil } } }

    @Test func highCPUOpensOnceAfterThirtySecondsAndNeedsRecovery() {
        var engine = AlertEngine()
        var openings: [Double] = [], recoveries: [Double] = []
        for second in stride(from: 0.0, through: 100, by: 2) {
            let load = second < 60 ? 95.0 : second < 70 ? 75 : 20
            for event in engine.evaluate(snapshot(second, load: load), at: time(second)) {
                switch event {
                case .opened: openings.append(second)
                case .recovered(let incident): recoveries.append(second); #expect(incident.peakValue == 95)
                }
            }
        }
        #expect(openings == [30])
        #expect(recoveries == [70])
    }

    @Test func missingDataAndSleepDoNotCount() {
        var engine = AlertEngine()
        for second in stride(from: 0.0, through: 20, by: 2) { #expect(engine.evaluate(snapshot(second, load: 95), at: time(second)).isEmpty) }
        for second in stride(from: 22.0, through: 60, by: 2) { #expect(engine.evaluate(snapshot(second, load: nil), at: time(second)).isEmpty) }
        #expect(engine.evaluate(snapshot(62, load: 95), at: time(62)).isEmpty)
        #expect(engine.evaluate(snapshot(500, load: 95), at: time(500)).isEmpty)
        #expect(engine.evaluate(snapshot(504, load: 95), at: time(504)).isEmpty)
        #expect(opened(engine.evaluate(snapshot(510, load: 95), at: time(510))) == [.highCPU])
    }

    @Test func staleReadingsNeverTrigger() {
        var engine = AlertEngine()
        #expect(engine.evaluate(snapshot(0, freeGiB: 1), at: time(60)).isEmpty)
    }

    @Test func cooldownSilencesNotificationsButStillRecords() {
        var engine = AlertEngine()
        var notified: [Bool] = []
        for (second, percent) in [(0.0, 15.0), (10, 30), (20, 15), (30, 30), (700, 15)] {
            for case .opened(_, let notify) in engine.evaluate(snapshot(second, battery: battery(percent, .discharging)), at: time(second)) { notified.append(notify) }
        }
        #expect(notified == [true, false, true])
    }

    @Test func eachDefaultRuleMatchesTheRequirements() {
        var engine = AlertEngine()
        #expect(opened(engine.evaluate(snapshot(0, battery: battery(10, .charging), freeGiB: 9.9), at: time(0))) == [.lowDisk])
        for second in stride(from: 1.0, through: 9, by: 2) { #expect(engine.evaluate(snapshot(second, thermal: .critical), at: time(second)).isEmpty) }
        #expect(opened(engine.evaluate(snapshot(11, thermal: .serious), at: time(11))) == [.thermalPressure])
        for second in stride(from: 12.0, through: 40, by: 2) { _ = engine.evaluate(snapshot(second, pressure: .critical), at: time(second)) }
        #expect(opened(engine.evaluate(snapshot(42, pressure: .critical), at: time(42))) == [.memoryPressure])
        #expect(!AlertRule.defaults.first { $0.id == .temperature }!.enabled)
    }

    @Test func disablingARuleEndsItsIncident() {
        var engine = AlertEngine()
        _ = engine.evaluate(snapshot(0, freeGiB: 1), at: time(0))
        #expect(engine.active.count == 1)
        engine.rules = AlertRule.defaults.map { var rule = $0; rule.enabled = false; return rule }
        #expect(engine.evaluate(snapshot(2, freeGiB: 1), at: time(2)).count == 1)
        #expect(engine.active.isEmpty)
    }

    @Test func clearingALimitEndsItsIncident() {
        var rule = AlertRule.defaults.first { $0.id == .temperature }!
        (rule.enabled, rule.threshold, rule.sustainedSeconds) = (true, 70, 0)
        var engine = AlertEngine(rules: [rule])
        #expect(opened(engine.evaluate(snapshot(0, celsius: 90), at: time(0))) == [.temperature])
        engine.rules[0].threshold = nil
        #expect(engine.evaluate(snapshot(2, celsius: 90), at: time(2)).count == 1)
        #expect(engine.active.isEmpty)
    }

    @Test func incidentsSurviveARestartAndCrashesAreClosed() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "therm-tests/\(UUID().uuidString)/history.sqlite")
        let store = HistoryStore(url: url)
        try await store.open()
        var engine = AlertEngine()
        guard case .opened(let incident, _)? = engine.evaluate(snapshot(0, apps: [("Xcode", 90)], freeGiB: 1), at: time(0)).first else { Issue.record("no incident"); return }
        try await store.save(incident)
        #expect(try await store.incidents().first?.recoveredAt == nil)
        try await store.closeAbandonedIncidents()
        let stored = try await store.incidents()
        #expect(stored.count == 1)
        #expect(stored[0].recoveredAt == time(0).date)
        #expect(stored[0].apps.map(\.name) == ["Xcode"])
        try await store.clear()
        #expect(try await store.incidents().isEmpty)
    }
}
