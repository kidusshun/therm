import Foundation
import Observation
import ThermMonitoring

/// One stored series over one range, ready to draw. Keeps the range it was read for, so a chart never mixes old data with a new axis.
struct ChartData: Equatable, Sendable {
    let range: HistoryRange
    let end: Date
    let points: [HistoryPoint]
    let peak: HistoryPeak?

    var domain: ClosedRange<Date> { end.addingTimeInterval(-range.seconds)...end }
    var low: Double? { points.map(\.minimum).min() }
    var average: Double? { points.isEmpty ? nil : points.map(\.average).reduce(0, +) / Double(points.count) }

    /// Unbroken stretches. Sleep and quitting stay visible as gaps.
    var runs: [[HistoryPoint]] {
        var runs: [[HistoryPoint]] = []
        for point in points {
            if let last = runs.last?.last, point.date.timeIntervalSince(last.date) <= Double(range.step) * 2.5 {
                runs[runs.count - 1].append(point)
            } else { runs.append([point]) }
        }
        return runs
    }

    /// Wider bars than the stored points, so each one stays readable.
    var bars: [ChartBar] {
        let length = range.bar
        let groups: [Int: [HistoryPoint]] = Dictionary(grouping: points) { Int($0.date.timeIntervalSince1970 / length) }
        let bars = groups.map { index, group -> ChartBar in
            let total = group.reduce(0.0) { $0 + $1.average }, highest = group.map(\.maximum).max() ?? 0
            return ChartBar(start: Date(timeIntervalSince1970: Double(index) * length), length: length, average: total / Double(group.count), maximum: highest)
        }
        return bars.sorted { $0.start < $1.start }
    }

    /// The point under the pointer, or nothing inside a gap.
    func point(near date: Date) -> HistoryPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            .flatMap { abs($0.date.timeIntervalSince(date)) <= Double(range.step) * 2.5 ? $0 : nil }
    }
}

extension HistoryRange {
    /// Seconds covered by one bar: about ninety across a chart, and never less than a stored point.
    var bar: TimeInterval { max(Double(step), seconds / 90) }
}

struct ChartBar: Equatable, Identifiable, Sendable {
    let start: Date
    let length: TimeInterval
    let average, maximum: Double
    var id: Date { start }
    var end: Date { start.addingTimeInterval(length) }
}

/// What the details window shows, and the history it has read.
@MainActor @Observable
final class DetailsModel {
    struct Query: Hashable { let section: DetailSection; let range: HistoryRange; let sensor: String; let battery: BatteryRange; let revision: Int }
    /// A moment the user chose to look into. It stays while they move between sections.
    struct Pin: Equatable { let date: Date; let moment: HistoryMoment? }

    let app: AppModel
    var section: DetailSection = .cpu
    var range: HistoryRange = .hour
    var batteryRange: BatteryRange = .day
    private(set) var battery: BatteryHistory?
    /// The series charted under Temperatures.
    var sensor = HistoryMetric.cpuTemperature.key
    private(set) var charts: [String: ChartData] = [:]
    private(set) var sensorPeaks: [String: HistoryPeak] = [:]
    private(set) var pin: Pin?

    init(app: AppModel) { self.app = app }

    var query: Query { .init(section: section, range: range, sensor: sensor, battery: batteryRange, revision: app.historyRevision) }

    /// Battery has ranges of its own. Its temperature is kept for a day, like every other reading.
    private var shownRange: HistoryRange { section == .battery ? .day : range }

    private var keys: [String] {
        switch section {
        case .cpu: [HistoryMetric.cpuLoad.key, HistoryMetric.cpuSystem.key]
        case .memory: [HistoryMetric.memoryUsed.key]
        case .sensors: [sensor]
        case .battery: [HistoryMetric.batteryTemperature.key]
        case .network: [HistoryMetric.networkReceive.key, HistoryMetric.networkTransmit.key]
        case .disk: [HistoryMetric.diskRead.key, HistoryMetric.diskWrite.key]
        case .incidents: []
        }
    }

    /// Runs until the section, range or window changes. A bar needs its whole length to fill, so reading at every stored point is wasted, but no chart falls more than its step or a minute behind.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(section == .battery ? 60 : max(Double(range.step), min(60, range.bar))))
        }
    }

    func load(now: Date = Date()) async {
        let wanted = query, keys = keys, range = shownRange
        let store = app.history.store
        // Read once for every series on the page.
        let buckets = keys.isEmpty ? [] : (try? await store.buckets(range, now: now)) ?? []
        let loaded = Dictionary(uniqueKeysWithValues: keys.map { key in
            (key, ChartData(range: range, end: now, points: buckets.points(key, step: range.step), peak: buckets.peak(key)))
        })
        let listed = wanted.section == .sensors ? [HistoryMetric.cpuTemperature.key] + (app.snapshot.sensors.value ?? []).map(\.historyKey) : []
        let peaks = Dictionary(uniqueKeysWithValues: listed.compactMap { key in buckets.peak(key).map { (key, $0) } })
        let battery = wanted.section == .battery ? try? await store.battery(wanted.battery, now: now) : nil
        // A newer choice is already loading; its answer wins.
        guard wanted == query else { return }
        charts = loaded
        if let battery { self.battery = battery }
        if wanted.section == .sensors { sensorPeaks = peaks }
    }

    /// Looks up what was running at a chart point. Wide ranges cover minutes per point, so this first finds the highest reading inside it.
    func investigate(_ key: String, at date: Date) async {
        let store = app.history.store
        let span = Double(max(0, (charts[key]?.range.step ?? 0) - HistoryBucket.length))
        let exact = ((try? await store.peak(key, from: date, to: date.addingTimeInterval(span))) ?? nil)?.date ?? date
        pin = Pin(date: exact, moment: (try? await store.moment(at: exact)) ?? nil)
    }

    /// The busiest moment inside a battery bar. Apps are kept for a day, so older bars have nothing to show.
    func investigate(_ slot: BatteryHistory.Slot) async {
        let store = app.history.store, length = Double(batteryRange.slot)
        let busiest = ((try? await store.peak(HistoryMetric.cpuLoad.key, from: slot.start, to: slot.start.addingTimeInterval(length))) ?? nil)?.date ?? slot.start
        pin = Pin(date: busiest, moment: (try? await store.moment(at: busiest)) ?? nil)
    }

    func unpin() { pin = nil }

    /// Opens the section behind an incident, with a range wide enough to show when it began.
    func show(_ incident: StoredIncident, now: Date = Date()) async {
        section = incident.rule.section
        range = HistoryRange.allCases.first { now.timeIntervalSince(incident.startedAt) < $0.seconds * 0.95 } ?? .day
        let stored = (try? await app.history.store.moment(at: incident.startedAt)) ?? nil
        pin = Pin(date: incident.startedAt, moment: .init(date: incident.startedAt, thermalState: stored?.thermalState,
                                                         apps: incident.apps.isEmpty ? stored?.apps ?? [] : incident.apps))
    }
}
