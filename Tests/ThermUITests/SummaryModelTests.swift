import Foundation
import Testing
@testable import ThermMonitoring
@testable import ThermUI

@Suite struct SummaryModelTests {
    let now = MockSnapshots.referenceTime

    func model(_ scenario: MockScenario, recent: RecentHistory = .init(), unit: TemperatureUnit = .celsius) -> SummaryModel {
        SummaryModel(snapshot: MockSnapshots.make(scenario), recent: recent, explanation: "", unit: unit, at: now.uptime)
    }

    @Test func missingTemperatureIsADashWithAReasonAndNeverAnotherSensor() {
        for (scenario, reason) in [(MockScenario.missingSensors, "Not supported on this Mac"), (.deniedAccess, "Access denied")] {
            let model = model(scenario)
            #expect(model.cpuTemperature.text == "—")
            #expect(model.cpuTemperature.value == nil)
            #expect(model.cpuTemperature.note == reason)
            #expect(model.cpuTemperature.spoken == reason)
        }
        #expect(model(.missingSensors).batteryTemperature.text == "28°")
    }

    @Test func staleReadingsShowNoOldNumbers() {
        let model = model(.staleData)
        for reading in [model.cpuTemperature, model.cpuLoad, model.memory, model.battery, model.networkDown, model.diskRead] {
            #expect(reading.text == "—")
            #expect(reading.note == "Out of date")
        }
        #expect(model.processes.isEmpty)
        #expect(model.thermalText == "Unknown")
    }

    @Test func deniedProcessesSayWhatWasDenied() {
        #expect(model(.deniedAccess).processNote == "App activity: access denied")
    }

    @Test func processBarsScaleToOneCoreOrTheBusiestApp() {
        #expect(model(.idle).processes.first?.share == 0.03)
        #expect(model(.elevatedLoad).processes.first?.share == 1)
        #expect(model(.elevatedLoad).processes.first?.text == "140%")
    }

    @Test func unitsConvertValuesAndTrends() {
        var recent = RecentHistory()
        recent.append(.init(time: now, values: [.cpuTemperature: 100]))
        let model = model(.idle, recent: recent, unit: .fahrenheit)
        #expect(model.cpuTemperature.text == "108°")
        #expect(model.trend.last?.temperature == 212)
        #expect(model.peakTemperature.text == "212°")
    }

    @Test func pausesBreakTheTrend() {
        var recent = RecentHistory()
        for offset in [0.0, 10, 20, 300, 310] {
            recent.append(.init(time: .init(date: now.date.addingTimeInterval(offset), uptime: now.uptime + offset), values: [.cpuTemperature: 50]))
        }
        #expect(model(.idle, recent: recent).trend.map { $0.temperature == nil } == [false, false, false, true, false, false])
    }

    @Test func recentHistoryIsBoundedAndAveragesTenSeconds() {
        var recent = RecentHistory()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func add(_ second: Int, _ values: [HistoryMetric: Double]) {
            recent.append(.init(time: .init(date: start.addingTimeInterval(Double(second)), uptime: Double(second)), values: values))
        }
        for second in stride(from: 0, to: 2_000, by: 2) { add(second, [.cpuLoad: Double(second % 10)]) }
        #expect(recent.samples.count == 91)
        #expect(recent.samples.first?.time.uptime == 1_090)
        // Finished samples hold the average of 0, 2, 4, 6 and 8. The newest still holds its first reading.
        #expect(recent.samples.dropLast().allSatisfy { $0.values == [.cpuLoad: 4] })
        #expect(recent.samples.last?.values == [.cpuLoad: 0])
        add(1_999, [.memoryUsed: 7])
        #expect(recent.samples.last?.values == [.cpuLoad: 0, .memoryUsed: 7])
        add(2_000, [.cpuLoad: 1])
        #expect(recent.samples.dropLast().last?.values == [.cpuLoad: 4, .memoryUsed: 7])
    }

    @Test func barsStackAppsAndSystemOnFixedTimes() throws {
        var recent = RecentHistory()
        for offset in stride(from: 0.0, through: 60, by: 5) {
            recent.append(.init(time: .init(date: now.date.addingTimeInterval(offset), uptime: now.uptime + offset), values: [.cpuLoad: 30, .cpuSystem: 10, .networkReceive: 500, .diskWrite: 70]))
        }
        let bars = model(.idle, recent: recent).bars
        #expect(bars.count == 90)
        let last = try #require(bars.last)
        #expect(last.apps == 20 && last.system == 10 && last.load == 30 && last.down == 500 && last.up == nil)
        #expect(last.written == 70 && last.read == nil)
        #expect(bars.first?.load == nil)
        #expect(bars.allSatisfy { Int($0.date.timeIntervalSince1970) % 10 == 0 })
        #expect(model(.idle).bars.isEmpty)
    }

    @Test func memoryPartsFillTheRing() {
        let parts = model(.idle).memoryParts
        #expect(parts.map(\.id) == [.apps, .wired, .compressed, .free])
        let whole = parts.reduce(0.0) { $0 + $1.fraction }
        #expect(abs(whole - 1) < 0.0001)
        #expect(model(.staleData).memoryParts.isEmpty)
    }

    @Test func hiddenCardsLeaveTheRestInOrder() {
        let model = SummaryModel(snapshot: MockSnapshots.make(.idle), explanation: "", hiddenCards: [.network, .cpu], at: now.uptime)
        #expect(model.cards == [.temperatures, .apps, .battery, .memory, .disk])
    }

    @Test func reasonsKeepTheCapitalInMac() {
        #expect(Format.midSentence("Not supported on this Mac") == "not supported on this Mac")
    }

    @Test func formatting() {
        #expect(Format.bytes(24 * 1_073_741_824) == "24 GB")
        #expect(Format.rate(100) == "0 KB/s")
        #expect(Format.rate(nil) == "—")
        #expect(Format.duration(7_260) == "2 hr 1 min")
    }
}
