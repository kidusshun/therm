import Foundation

private final class ThermalEvents {
    let stream: AsyncStream<Void>
    private let token: NSObjectProtocol
    private let continuation: AsyncStream<Void>.Continuation
    init() {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.stream = stream; self.continuation = continuation
        token = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            continuation.yield(())
        }
    }
    deinit { NotificationCenter.default.removeObserver(token); continuation.finish() }
}

public actor ThermalStateProvider: MetricProvider {
    public nonisolated let id: MetricID = .thermalState
    public nonisolated let source: MetricSource = .processInfo
    private let events = ThermalEvents()
    private var observation: Task<Void, Never>?
    private var latest = ThermalState.unknown
    public init() {}
    deinit { observation?.cancel() }

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        if observation == nil {
            let stream = events.stream
            observation = Task { [weak self] in
                for await _ in stream { await self?.changed() }
            }
        }
        changed()
        return .thermalState(.init(latest, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
    }
    private func changed() { latest = Self.map(ProcessInfo.processInfo.thermalState) }
    static func map(_ state: ProcessInfo.ThermalState) -> ThermalState {
        switch state { case .nominal: .nominal; case .fair: .fair; case .serious: .serious; case .critical: .critical; @unknown default: .unknown }
    }
}
