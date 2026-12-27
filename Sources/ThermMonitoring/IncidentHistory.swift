import Foundation
import SQLite3

/// An incident as stored: names and CPU shares only.
public struct StoredIncident: Equatable, Identifiable, Sendable {
    public let id: String
    public let rule: AlertRule.ID
    public let startedAt: Date
    public let recoveredAt: Date?
    public let peakValue: Double?
    public let apps: [HistoryMoment.App]
}

public extension StoredIncident {
    init(_ incident: Incident) {
        self.init(id: incident.id.uuidString, rule: incident.ruleID, startedAt: incident.startedAt.date, recoveredAt: incident.recoveredAt?.date,
                  peakValue: incident.peakValue, apps: incident.processes.enumerated().map { .init(id: $0.offset, name: $0.element.name, cpuPercent: $0.element.cpuPercent) })
    }
}

public extension HistoryStore {
    private struct App: Codable { let name: String; let cpu: Double }

    func save(_ incident: Incident) throws {
        let apps = String(data: try JSONEncoder().encode(incident.processes.map { App(name: $0.name, cpu: $0.cpuPercent) }), encoding: .utf8) ?? "[]"
        try run("INSERT OR REPLACE INTO incidents VALUES (?, ?, ?, ?, ?, ?)",
                [incident.id.uuidString, incident.ruleID.rawValue, incident.startedAt.date.timeIntervalSince1970,
                 incident.recoveredAt?.date.timeIntervalSince1970, incident.peakValue, apps])
    }

    /// Newest first.
    func incidents() throws -> [StoredIncident] {
        var incidents: [StoredIncident] = []
        try query("SELECT id, rule, started, recovered, peak, apps FROM incidents ORDER BY started DESC LIMIT 200") { row in
            guard let rule = AlertRule.ID(rawValue: Self.text(row, 1)) else { return }
            let apps = (try? JSONDecoder().decode([App].self, from: Data(Self.text(row, 5).utf8))) ?? []
            func number(_ column: Int32) -> Double? { sqlite3_column_type(row, column) == SQLITE_NULL ? nil : sqlite3_column_double(row, column) }
            incidents.append(.init(id: Self.text(row, 0), rule: rule, startedAt: Date(timeIntervalSince1970: sqlite3_column_double(row, 2)),
                                   recoveredAt: number(3).map(Date.init(timeIntervalSince1970:)), peakValue: number(4),
                                   apps: apps.enumerated().map { .init(id: $0.offset, name: $0.element.name, cpuPercent: $0.element.cpu) }))
        }
        return incidents
    }

    /// Incidents left open by a crash end at the last moment anything was recorded.
    func closeAbandonedIncidents() throws {
        try run("UPDATE incidents SET recovered = max(started, coalesce(?, started)) WHERE recovered IS NULL", [try newest()?.timeIntervalSince1970])
    }
}
