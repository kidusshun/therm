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

    /// The point under the pointer, or nothing inside a gap.
    func point(near date: Date) -> HistoryPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            .flatMap { abs($0.date.timeIntervalSince(date)) <= Double(range.step) * 2.5 ? $0 : nil }
    }
}

/// What the details window shows, and the history it has read.
@MainActor @Observable
final class DetailsModel {
    struct Query: Hashable { let section: DetailSection; let range: HistoryRange; let sensor: String; let revision: Int }
    /// A moment the user chose to look into. It stays while they move between sections.
    struct Pin: Equatable { let date: Date; let moment: HistoryMoment? }

    let app: AppModel
    var section: DetailSection = .cpu
    var range: HistoryRange = .hour
    /// The series charted under Temperatures.
    var sensor = HistoryMetric.cpuTemperature.key
    private(set) var charts: [String: ChartData] = [:]
    private(set) var sensorPeaks: [String: HistoryPeak] = [:]
    private(set) var pin: Pin?

    init(app: AppModel) { self.app = app }

    var query: Query { .init(section: section, range: range, sensor: sensor, revision: app.historyRevision) }

    private var keys: [String] {
        switch section {
        case .cpu: [HistoryMetric.cpuLoad.key]
        case .memory: [HistoryMetric.memoryUsed.key]
        case .sensors: [sensor]
        case .battery: [HistoryMetric.batteryCharge.key, HistoryMetric.batteryTemperature.key]
        case .network: [HistoryMetric.networkReceive.key, HistoryMetric.networkTransmit.key]
        case .disk: [HistoryMetric.diskRead.key, HistoryMetric.diskWrite.key]
        case .incidents: []
        }
    }

    /// Runs until the section, range or window changes. A new point appears at most once per step, so reading faster is wasted.
    func follow() async {
        while !Task.isCancelled {
            await load()
            try? await Task.sleep(for: .seconds(range.step))
        }
    }

    func load(now: Date = Date()) async {
        let wanted = query, keys = keys
        await app.history.writeFinished()
        let store = app.history.store
        var loaded: [String: ChartData] = [:]
        for key in keys {
            loaded[key] = ChartData(range: wanted.range, end: now, points: (try? await store.points(key, range: wanted.range, now: now)) ?? [],
                                    peak: (try? await store.peak(key, range: wanted.range, now: now)) ?? nil)
        }
        var peaks: [String: HistoryPeak] = [:]
        if wanted.section == .sensors {
            let listed = [HistoryMetric.cpuTemperature.key] + (app.snapshot.sensors.value ?? []).map(\.historyKey)
            for key in listed { peaks[key] = (try? await store.peak(key, range: wanted.range, now: now)) ?? nil }
        }
        // A newer choice is already loading; its answer wins.
        guard wanted == query else { return }
        charts = loaded
        if wanted.section == .sensors { sensorPeaks = peaks }
    }

    /// Looks up what was running at a chart point. Wide ranges cover minutes per point, so this first finds the highest reading inside it.
    func investigate(_ key: String, at date: Date) async {
        let store = app.history.store
        let span = Double(max(0, (charts[key]?.range.step ?? 0) - HistoryBucket.length))
        let exact = ((try? await store.peak(key, from: date, to: date.addingTimeInterval(span))) ?? nil)?.date ?? date
        pin = Pin(date: exact, moment: (try? await store.moment(at: exact)) ?? nil)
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
