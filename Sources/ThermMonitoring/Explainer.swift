import Foundation

/// Describes what the readings show, in at most two sentences. It names possible contributors, never proven causes,
/// and never calls the Mac safe. No AI and no network: the same readings always give the same words.
public struct Explainer: Sendable {
    static let highLoad = 50.0, calmLoad = 35.0, sustained: TimeInterval = 30, longestGap = SamplingConfiguration.gap
    /// Share of one core an app needs before it is worth naming.
    static let namedShare = 20.0

    private var highSince: TimeInterval?
    private var lastLoadAt: TimeInterval?
    private var lastProcessesAt: TimeInterval?
    private var shares: [String: Double] = [:]

    public init() {}

    public mutating func update(_ raw: MetricSnapshot, recent: RecentHistory = .init(), at uptime: TimeInterval) -> String {
        let snapshot = raw.invalidatingExpired(at: uptime)
        let load = snapshot.cpu.value?.overallPercent
        track(load: load, at: uptime)
        track(snapshot.processes)
        guard load != nil || snapshot.thermalState.value != nil else { return "Waiting for fresh readings." }

        var sentences: [String] = []
        let state = snapshot.thermalState.value
        if state == .critical { sentences.append("macOS reports critical thermal pressure.") }
        if state == .serious { sentences.append("macOS reports serious thermal pressure.") }

        let names = busiest
        var loadSaid = true
        if let highSince, uptime - highSince >= Self.sustained {
            sentences.append("CPU load has stayed high." + contributors(names, snapshot))
        } else if let load, load >= Self.highLoad {
            sentences.append("CPU load just rose." + contributors(names, snapshot))
        } else { loadSaid = false }
        if snapshot.battery.value?.state == .charging { sentences.append("Charging may be adding warmth.") }
        if let warming = warming(snapshot, recent, uptime) {
            sentences.append(state == .nominal ? "\(warming), though macOS reports a normal thermal state." : "\(warming).")
        }
        if state == .fair { sentences.append("macOS reports a slightly raised thermal state.") }
        if !loadSaid, sentences.count < 2, let load {
            sentences.append(load < 20 ? "CPU load is low." : "CPU load is moderate." + (sentences.isEmpty ? contributors(names, snapshot) : ""))
        }
        if sentences.count < 2, snapshot.hottestCPU(at: uptime) == nil { sentences.append("The CPU temperature isn’t available.") }
        return sentences.prefix(2).joined(separator: " ")
    }

    private mutating func track(load: Double?, at uptime: TimeInterval) {
        guard let load else { highSince = nil; lastLoadAt = nil; return }
        if let lastLoadAt, uptime - lastLoadAt > Self.longestGap { highSince = nil }
        lastLoadAt = uptime
        // Two thresholds, so a load hovering around one of them does not flip the sentence.
        if load >= Self.highLoad { highSince = highSince ?? uptime } else if load < Self.calmLoad { highSince = nil }
    }

    /// Smooths each app over several samples so the names hold still.
    private mutating func track(_ reading: MetricReading<ProcessSnapshot>) {
        guard let entries = reading.value?.entries else { shares = [:]; lastProcessesAt = nil; return }
        guard reading.sampledAt.uptime != lastProcessesAt else { return }
        let first = lastProcessesAt == nil
        lastProcessesAt = reading.sampledAt.uptime
        let current = Dictionary(entries.map { ($0.name, $0.cpuPercent) }, uniquingKeysWith: +)
        for name in Set(shares.keys).union(current.keys) {
            let value = current[name] ?? 0
            shares[name] = first ? value : (shares[name] ?? 0) * 0.6 + value * 0.4
        }
        shares = shares.filter { $0.value >= 1 }
    }

    private var busiest: [String] {
        shares.filter { $0.value >= Self.namedShare }.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(2).map(\.key)
    }

    private func contributors(_ names: [String], _ snapshot: MetricSnapshot) -> String {
        guard snapshot.processes.value != nil else {
            return snapshot.processes.availability == .denied ? " Therm can’t see which apps are busy." : ""
        }
        guard let first = names.first else { return "" }
        // Drawing work done for any app is counted against WindowServer, so it points to no app in particular.
        if first == "WindowServer" { return " Most of it is screen drawing, which can’t be tied to one app." }
        let others = names.filter { $0 != "WindowServer" }
        return others.count == 2 ? " \(others[0]) and \(others[1]) are the busiest apps." : " \(first) is the busiest app."
    }

    /// Compares the CPU zone with its own recent low, so no fixed “hot” temperature is implied.
    private func warming(_ snapshot: MetricSnapshot, _ recent: RecentHistory, _ uptime: TimeInterval) -> String? {
        guard let now = snapshot.hottestCPU(at: uptime),
              let low = recent.samples.compactMap({ $0.values[.cpuTemperature] }).min(), now - low >= 15 else { return nil }
        return "The CPU is well above its low of the last 15 minutes"
    }
}
