import ThermMonitoring
import Foundation

@main
struct ThermSnapshotProbeMain {
    static func main() async throws {
        let store = SnapshotStore()
        let collector = MonitoringCollector(providers: NativeProviders.make(), store: store)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        // Two bounded passes establish native rate baselines without any production polling command.
        for index in 0..<2 {
            if index > 0 { try await Task.sleep(for: .seconds(2)) }
            await collector.collectOnce()
            let snapshot = await store.current(at: ProcessInfo.processInfo.systemUptime)
            print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
        }
    }
}
