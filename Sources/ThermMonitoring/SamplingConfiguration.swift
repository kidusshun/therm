import Foundation

public struct SamplingConfiguration: Equatable, Sendable {
    /// Readings further apart than this are a gap, not a slow slope. Longer than the slowest cadence below.
    public static let gap: TimeInterval = 25

    public var profile: SamplingProfile
    public var popoverVisible: Bool
    public init(profile: SamplingProfile = .normal, popoverVisible: Bool = false) {
        self.profile = profile; self.popoverVisible = popoverVisible
    }

    /// How often anything is read at all. Slower readings use multiples of it, so they share a wakeup instead of adding one.
    public var tick: TimeInterval {
        switch (profile, popoverVisible) {
        case (.normal, true): 2
        case (.batterySaver, true): 5
        case (.normal, false): 10
        case (.batterySaver, false): 20
        }
    }

    public func interval(for id: MetricID) -> TimeInterval {
        switch id.samplingClass {
        case .fast: tick
        case .processes: tick * 3
        case .capacity: max(60, tick * 6)
        }
    }
    public func maximumAge(for id: MetricID) -> TimeInterval { interval(for: id) * 3 }

    /// Seconds until the next tick. Ticks sit a third of the way into each interval of the clock, so every ten-second bucket of history gets its reading.
    func delay(after time: SampleTime) -> TimeInterval {
        let place = (time.date.timeIntervalSince1970 - tick / 3).truncatingRemainder(dividingBy: tick)
        let left = tick - (place < 0 ? place + tick : place)
        // Woken a moment early, or just after a manual read: skip to the tick after.
        return left < tick / 4 ? left + tick : left
    }
}
