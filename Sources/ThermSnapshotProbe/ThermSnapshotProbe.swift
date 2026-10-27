import ThermMonitoring
import Foundation

@main
struct ThermSnapshotProbeMain {
    static func main() async throws {
        let store = SnapshotStore()
        let collector = MonitoringCollector(providers: [SMCThermalProvider()], store: store)
        await collector.collectOnce()
        let snapshot = await store.current(at: ProcessInfo.processInfo.systemUptime)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
    }
}
