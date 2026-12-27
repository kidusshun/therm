import Foundation
import Observation
import ThermMonitoring

/// Main-actor state for every window. Collection runs elsewhere and only hands over finished snapshots.
@MainActor @Observable
public final class AppModel {
    enum Surface: Hashable { case summary, details, settings }

    public var preferences: MonitoringPreferences {
        didSet {
            guard preferences != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(preferences), forKey: "Therm_preferences")
            engine.rules = preferences.alertRules
            preferencesChanged()
            refreshSummary()
        }
    }
    /// Set once the welcome window has been closed.
    var welcomed: Bool {
        didSet { defaults.set(welcomed, forKey: "Therm_welcomed") }
    }
    public private(set) var snapshot = MetricSnapshot(at: .now)
    public private(set) var recent = RecentHistory()
    /// Built only while something is on screen, so a closed panel costs nothing to draw.
    public private(set) var summary: SummaryModel?
    public private(set) var historyProblem: HistoryError?
    /// Newest first. Kept in memory too, so incidents still appear when history cannot be stored.
    public private(set) var incidents: [StoredIncident] = []
    /// The last day of battery, for the panel.
    public private(set) var batteryHistory: BatteryHistory?
    /// Changes when stored history was cleared or replaced, so open charts reload.
    private(set) var historyRevision = 0
    public let history: HistoryRecorder
    public let access: SystemAccess
    var surfaces: Set<Surface> = [] {
        didSet {
            guard surfaces != oldValue else { return }
            refreshSummary()
            if surfaces.contains(.summary), !oldValue.contains(.summary) { Task { await refreshBattery() } }
        }
    }
    var visible: Bool { !surfaces.isEmpty }
    /// The panel card whose graph is showing. Not stored: the panel always opens on the plain summary.
    var openCard: SummaryCard?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var preferencesChanged: () -> Void = {}
    @ObservationIgnored private var explainer = Explainer()
    @ObservationIgnored private var engine: AlertEngine
    @ObservationIgnored private var batteryReadAt: TimeInterval = 0
    @ObservationIgnored private var explanation = "Waiting for fresh readings."

    public init(defaults: UserDefaults = .standard, historyURL: URL = HistoryStore.defaultURL, access: SystemAccess = .none) {
        self.defaults = defaults
        self.access = access
        history = HistoryRecorder(store: HistoryStore(url: historyURL))
        let saved = defaults.data(forKey: "Therm_preferences").flatMap { try? JSONDecoder().decode(MonitoringPreferences.self, from: $0) } ?? .init()
        preferences = saved
        engine = AlertEngine(rules: saved.alertRules)
        welcomed = defaults.bool(forKey: "Therm_welcomed")
    }

    // MARK: History

    func openHistory() async {
        do {
            try await history.store.open()
            var series: [HistoryMetric: [HistoryPoint]] = [:]
            let buckets = try await history.store.buckets(.quarterHour)
            for metric in HistoryMetric.allCases { series[metric] = buckets.points(metric.key, step: HistoryRange.quarterHour.step) }
            recent.seed(series, now: .now)
            try await history.store.closeAbandonedIncidents()
            batteryHistory = try await history.store.battery(.day)
            incidents += try await history.store.incidents().filter { stored in !incidents.contains { $0.id == stored.id } }
            dropOldIncidents(now: Date())
        } catch { historyProblem = await history.store.problem }
    }

    func clearHistory() async {
        await history.discardPending()
        do { try await history.store.clear(); historyProblem = nil } catch { historyProblem = await history.store.problem }
        recent = .init()
        batteryHistory = nil
        // A condition that still holds is part of the present, not of the past.
        incidents.removeAll { $0.recoveredAt != nil }
        historyRevision += 1
        refreshSummary()
    }

    func rebuildHistory() async {
        do { try await history.store.rebuild(); historyProblem = nil } catch { historyProblem = await history.store.problem }
        historyRevision += 1
    }

    /// A battery bar covers twenty minutes, so once a minute is often enough.
    func refreshBattery(now: Date = Date()) async {
        batteryReadAt = ProcessInfo.processInfo.systemUptime
        batteryHistory = try? await history.store.battery(.day, now: now)
        refreshSummary()
    }

    // MARK: Readings

    @discardableResult
    public func apply(_ snapshot: MetricSnapshot, at time: SampleTime = .now) -> [AlertEvent] {
        self.snapshot = snapshot
        recent.append(.init(time: time, values: snapshot.numericValues(at: time.uptime)))
        explanation = explainer.update(snapshot, recent: recent, at: time.uptime)
        let events = engine.evaluate(snapshot, at: time)
        note(events)
        dropOldIncidents(now: time.date)
        refreshSummary()
        if surfaces.contains(.summary), time.uptime - batteryReadAt > 60 { Task { await refreshBattery() } }
        return events
    }

    /// Stores incident changes. Notifications go out only when the user turned them on.
    func handle(_ events: [AlertEvent]) async {
        for event in events {
            if case .opened(let incident, true) = event, preferences.notificationsEnabled {
                access.notify(incident.id.uuidString, incident.ruleID.title, incident.ruleID.notification(incident, unit: preferences.temperatureUnit))
            }
            try? await history.store.save(event.incident)
        }
    }

    /// Ends open incidents before quitting.
    func finish(at time: SampleTime = .now) async {
        let events = engine.finish(at: time)
        note(events)
        await handle(events)
    }

    private func note(_ events: [AlertEvent]) {
        for event in events {
            let incident = StoredIncident(event.incident)
            if let index = incidents.firstIndex(where: { $0.id == incident.id }) { incidents[index] = incident } else { incidents.insert(incident, at: 0) }
        }
    }

    private func dropOldIncidents(now: Date) {
        let old: (StoredIncident) -> Bool = { now.timeIntervalSince($0.recoveredAt ?? now) > HistoryStore.retention }
        // Checked first, because any change to the list redraws the windows that show it.
        if incidents.contains(where: old) { incidents.removeAll(where: old) }
    }

    /// Stores a snapshot, and learns whether storing still works. A full disk or a damaged file can turn up at any time.
    func record(_ snapshot: MetricSnapshot, at time: SampleTime = .now) async {
        await history.record(snapshot, at: time)
        let problem = await history.store.problem
        if problem != historyProblem { historyProblem = problem }
    }

    private func refreshSummary() {
        guard visible else { summary = nil; return }
        let active = engine.active.map { "\($0.ruleID.title) since \($0.startedAt.date.formatted(date: .omitted, time: .shortened))" }
        summary = SummaryModel(snapshot: snapshot, recent: recent, explanation: explanation, activeIncidents: active, unit: preferences.temperatureUnit,
                               batteryHistory: batteryHistory, hiddenCards: preferences.hiddenCards)
    }

    struct MenuBarItem: Equatable { let label, text, spoken: String }

    func menuBarItems(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [MenuBarItem] {
        let values = snapshot.numericValues(at: uptime)
        func item(_ label: String, _ name: String, _ text: String) -> MenuBarItem {
            .init(label: label, text: text, spoken: "\(name) \(text == Format.missing ? "unavailable" : text)")
        }
        return preferences.menuBarMetrics.map { metric in
            switch metric {
            case .cpuTemperature: item("Temp", "CPU hottest zone", Format.temperature(values[.cpuTemperature], unit: preferences.temperatureUnit))
            case .cpuUsage: item("CPU", "CPU load", Format.percent(values[.cpuLoad]))
            case .memory: item("Memory", "Memory", Format.percent(values[.memoryUsed]))
            case .network: item("Down", "Download", Format.rate(values[.networkReceive]))
            case .battery: item("Battery", "Battery", Format.percent(values[.batteryCharge]))
            }
        }
    }

    /// Text and spoken text for the menu bar.
    public func menuBar(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (text: String, spoken: String) {
        let items = menuBarItems(at: uptime)
        return (items.map(\.text).joined(separator: "  "), items.map(\.spoken).joined(separator: ", "))
    }
}
