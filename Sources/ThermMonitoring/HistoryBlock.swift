import Foundation

/// Five minutes of history as one small compressed record, written once. One row per reading would touch a different
/// part of the file for every series, and cost hundreds of times more writing.
struct HistoryBlock: Codable, Equatable {
    static let length = 300

    private struct Apps: Codable, Equatable { var names: [String] = []; var ranks: [[Int]] = []; var shares: [[Double]] = [] }

    /// Ten-second buckets, counted from the start of the block.
    private var slots: [Int] = []
    /// Averages, then lows and highs when any differ. Missing readings are null.
    private var series: [String: [[Double?]]] = [:]
    private var states: [String?] = []
    private var power: [Bool?] = []
    private var apps = Apps()

    static func start(of time: Int) -> Int { time / length * length }

    init(_ buckets: [HistoryBucket], start: Int) {
        slots = buckets.map { ($0.start - start) / HistoryBucket.length }
        for key in Set(buckets.flatMap(\.series.keys)) {
            let values = buckets.map { $0.series[key] }
            let columns = [\HistoryAggregate.average, \.minimum, \.maximum].map { path in values.map { $0.map { Self.short($0[keyPath: path]) } } }
            series[key] = columns[1] == columns[0] && columns[2] == columns[0] ? [columns[0]] : columns
        }
        states = buckets.map { $0.thermalState?.rawValue }
        power = buckets.map(\.onPower)
        apps.names = Array(Set(buckets.flatMap { $0.processes.prefix(5).map(\.name) })).sorted()
        let index = Dictionary(uniqueKeysWithValues: apps.names.enumerated().map { ($1, $0) })
        apps.ranks = buckets.map { $0.processes.prefix(5).compactMap { index[$0.name] } }
        apps.shares = buckets.map { $0.processes.prefix(5).map { Self.short($0.cpuPercent) } }
    }

    /// Three digits, as many as any screen shows.
    private static func short(_ value: Double) -> Double {
        guard value != 0, value.isFinite else { return 0 }
        let unit = pow(10, (log10(abs(value))).rounded(.down) - 2)
        // Dividing by a whole power of ten keeps the written number short.
        return unit < 1 ? (value * (1 / unit).rounded()).rounded() / (1 / unit).rounded() : (value / unit).rounded() * unit
    }

    func buckets(from start: Int) -> [HistoryBucket] {
        slots.indices.map { index in
            var bucket = HistoryBucket(start: start + slots[index] * HistoryBucket.length)
            for (key, columns) in series {
                guard let average = columns[0][index] else { continue }
                bucket.series[key] = columns.count == 3 ? .init(low: columns[1][index] ?? average, average: average, high: columns[2][index] ?? average) : .init(average)
            }
            bucket.thermalState = states[index].flatMap(ThermalState.init)
            bucket.onPower = power[index]
            bucket.processes = zip(apps.ranks[index], apps.shares[index]).map { .init(id: .init(pid: 0, startTime: 0), name: apps.names[$0], cpuPercent: $1) }
            return bucket
        }
    }

    func encoded() throws -> Data { try (JSONEncoder().encode(self) as NSData).compressed(using: .lzma) as Data }
    static func decode(_ data: Data) throws -> Self { try JSONDecoder().decode(Self.self, from: (data as NSData).decompressed(using: .lzma) as Data) }
}
