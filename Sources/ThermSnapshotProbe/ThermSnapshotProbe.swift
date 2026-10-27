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
        if CommandLine.arguments.contains("--coordinator") {
            let stream = await store.updates()
            let output = Task {
                for await snapshot in stream {
                    print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
                }
            }
            await collector.start()
            try await Task.sleep(for: .seconds(32))
            await collector.configure(.init(popoverVisible: true))
            try await Task.sleep(for: .seconds(3))
            await collector.configure(.init(profile: .batterySaver))
            try await Task.sleep(for: .seconds(12))
            await collector.setSuspended(true)
            try await Task.sleep(for: .seconds(2))
            await collector.configure(.init())
            await collector.setSuspended(false)
            try await Task.sleep(for: .seconds(6))
            await collector.stop()
            output.cancel()
            _ = try await output.value
            return
        }
        // Two bounded passes establish native rate baselines without any production polling command.
        for index in 0..<2 {
            if index > 0 { try await Task.sleep(for: .seconds(2)) }
            await collector.collectOnce()
            let snapshot = await store.current(at: ProcessInfo.processInfo.systemUptime)
            print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
        }
    }
}
