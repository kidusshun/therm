import Foundation

public enum AlertEvent: Equatable, Sendable {
    /// `notify` is false inside the cooldown. The incident is recorded either way.
    case opened(Incident, notify: Bool)
    case recovered(Incident)

    public var incident: Incident {
        switch self { case .opened(let incident, _), .recovered(let incident): incident }
    }
}

/// Turns readings into incidents. Durations add up only while fresh readings confirm the condition,
/// so missing data and sleep never count toward them.
public struct AlertEngine: Sendable {
    /// Longer pauses between evaluations are treated as gaps rather than as elapsed time.
    static let longestStep = SamplingConfiguration.gap

    private struct State: Sendable {
        var held: TimeInterval = 0
        var lastTrueAt: TimeInterval?
        var incident: Incident?
        var lastNotifiedAt: TimeInterval?
    }

    public var rules: [AlertRule]
    private var states: [AlertRule.ID: State] = [:]
    public init(rules: [AlertRule] = AlertRule.defaults) { self.rules = rules }

    public var active: [Incident] { rules.compactMap { states[$0.id]?.incident } }

    public mutating func evaluate(_ raw: MetricSnapshot, at time: SampleTime) -> [AlertEvent] {
        let snapshot = raw.invalidatingExpired(at: time.uptime)
        var events: [AlertEvent] = []
        for rule in rules {
            var state = states[rule.id] ?? State()
            defer { states[rule.id] = state }
            // A rule whose limit was cleared can't be judged, so it counts as switched off.
            guard rule.enabled, rule.threshold != nil || !rule.id.needsThreshold else {
                if let incident = state.incident { events.append(.recovered(incident.recovered(at: time))) }
                state = State(lastNotifiedAt: state.lastNotifiedAt)
                continue
            }
            let (value, holds) = Self.check(rule, snapshot, at: time.uptime, alreadyActive: state.incident != nil)
            switch holds {
            case nil:
                state.lastTrueAt = nil
            case false?:
                state.held = 0
                state.lastTrueAt = nil
                if let incident = state.incident { events.append(.recovered(incident.recovered(at: time))) }
                state.incident = nil
            case true?:
                if let last = state.lastTrueAt, time.uptime - last <= Self.longestStep { state.held += max(0, time.uptime - last) }
                state.lastTrueAt = time.uptime
                if let incident = state.incident {
                    state.incident = incident.updatingPeak(value, lowerIsWorse: rule.id == .lowDisk || rule.id == .lowBattery)
                } else if state.held >= rule.sustainedSeconds {
                    let incident = Incident(id: UUID(), ruleID: rule.id, startedAt: time, recoveredAt: nil, peakValue: value,
                                            processes: snapshot.processes.value?.entries ?? [])
                    state.incident = incident
                    let notify = state.lastNotifiedAt.map { time.uptime - $0 >= rule.cooldownSeconds } ?? true
                    if notify { state.lastNotifiedAt = time.uptime }
                    events.append(.opened(incident, notify: notify))
                }
            }
        }
        return events
    }

    /// Ends every open incident, for a normal quit.
    public mutating func finish(at time: SampleTime) -> [AlertEvent] {
        let open = active
        states = [:]
        return open.map { .recovered($0.recovered(at: time)) }
    }

    /// The measured value, and whether the condition holds. Nil means there is no fresh reading to judge.
    /// An open incident needs a little extra recovery, so a value resting on the threshold does not reopen it repeatedly.
    static func check(_ rule: AlertRule, _ snapshot: MetricSnapshot, at uptime: TimeInterval, alreadyActive: Bool) -> (Double?, Bool?) {
        switch rule.id {
        case .highCPU:
            guard let load = snapshot.cpu.value?.overallPercent, let limit = rule.threshold else { return (nil, nil) }
            return (load, load > (alreadyActive ? limit - 10 : limit))
        case .thermalPressure:
            guard let state = snapshot.thermalState.value, state != .unknown else { return (nil, nil) }
            return (nil, state == .serious || state == .critical)
        case .memoryPressure:
            guard let pressure = snapshot.memory.value?.pressure else { return (nil, nil) }
            return (nil, pressure == .critical)
        case .lowDisk:
            guard let free = snapshot.diskCapacity.value?.availableBytes, let limit = rule.threshold else { return (nil, nil) }
            return (Double(free), Double(free) < (alreadyActive ? limit * 1.1 : limit))
        case .lowBattery:
            guard let battery = snapshot.battery.value, let limit = rule.threshold else { return (nil, nil) }
            return (battery.chargePercent, battery.state == .discharging && battery.chargePercent < (alreadyActive ? limit + 3 : limit))
        case .temperature:
            guard let celsius = snapshot.hottestCPU(at: uptime), let limit = rule.threshold else { return (nil, nil) }
            return (celsius, celsius > (alreadyActive ? limit - 3 : limit))
        }
    }
}

private extension Incident {
    func recovered(at time: SampleTime) -> Self {
        .init(id: id, ruleID: ruleID, startedAt: startedAt, recoveredAt: time, peakValue: peakValue, processes: processes)
    }

    func updatingPeak(_ value: Double?, lowerIsWorse: Bool) -> Self {
        guard let value, let peak = peakValue else { return self }
        let worst = lowerIsWorse ? min(peak, value) : max(peak, value)
        return .init(id: id, ruleID: ruleID, startedAt: startedAt, recoveredAt: recoveredAt, peakValue: worst, processes: processes)
    }
}
