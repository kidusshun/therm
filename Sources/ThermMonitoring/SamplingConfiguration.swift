import Foundation

public struct SamplingConfiguration: Equatable, Sendable {
    public var profile: SamplingProfile
    public var popoverVisible: Bool
    public init(profile: SamplingProfile = .normal, popoverVisible: Bool = false) {
        self.profile = profile; self.popoverVisible = popoverVisible
    }
    public func interval(for id: MetricID) -> TimeInterval {
        switch id.samplingClass {
        case .fast: profile == .batterySaver ? 5 : popoverVisible ? 1 : 2
        case .processes: profile == .batterySaver ? 10 : 5
        case .capacity: 30
        }
    }
    public func maximumAge(for id: MetricID) -> TimeInterval { interval(for: id) * 3 }
}
