import Foundation
import Observation

@MainActor @Observable
public final class MonitoringPresentation {
    public private(set) var snapshot: MetricSnapshot

    public init(at time: SampleTime = .now) { snapshot = MetricSnapshot(at: time) }

    public func apply(_ snapshot: MetricSnapshot) { self.snapshot = snapshot }

    public func currentSnapshot(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> MetricSnapshot {
        snapshot.invalidatingExpired(at: uptime)
    }

}
