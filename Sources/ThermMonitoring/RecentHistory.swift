import Foundation

/// Numeric series shared by the in-memory trend buffer and the stored history.
public enum HistoryMetric: String, Codable, CaseIterable, Sendable {
    case cpuTemperature, gpuTemperature, batteryTemperature, cpuLoad, cpuSystem, memoryUsed, batteryCharge, diskFree
    case networkReceive, networkTransmit, diskRead, diskWrite
}

public extension MetricSnapshot {
    /// Only current readings appear. A missing or expired reading has no entry, never a zero.
    func numericValues(at uptime: TimeInterval) -> [HistoryMetric: Double] {
        var values: [HistoryMetric: Double] = [:]
        values[.cpuTemperature] = hottestCPU(at: uptime)
        values[.gpuTemperature] = hottest(.gpuZone, at: uptime)
        values[.batteryTemperature] = batteryTemperature(at: uptime)?.measurement.currentValue(at: uptime)
        values[.cpuLoad] = cpu.currentValue(at: uptime)?.overallPercent
        values[.cpuSystem] = cpu.currentValue(at: uptime)?.systemPercent
        if let memory = memory.currentValue(at: uptime), memory.totalBytes > 0 {
            values[.memoryUsed] = Double(memory.usedBytes) / Double(memory.totalBytes) * 100
        }
        values[.batteryCharge] = battery.currentValue(at: uptime)?.chargePercent
        values[.diskFree] = diskCapacity.currentValue(at: uptime).map { Double($0.availableBytes) }
        if let rates = network.currentValue(at: uptime)?.combinedRates {
            values[.networkReceive] = rates.readBytesPerSecond
            values[.networkTransmit] = rates.writeBytesPerSecond
        }
        if let rates = diskIO.currentValue(at: uptime) {
            values[.diskRead] = rates.readBytesPerSecond
            values[.diskWrite] = rates.writeBytesPerSecond
        }
        return values.filter { $0.value.isFinite }
    }

    func hottest(_ location: SensorLocation, at uptime: TimeInterval) -> Double? {
        sensors.currentValue(at: uptime)?.filter { $0.location == location }
            .compactMap { $0.measurement.currentValue(at: uptime) }.max()
    }
}

public struct RecentSample: Equatable, Sendable {
    public let time: SampleTime
    public let values: [HistoryMetric: Double]
    public init(time: SampleTime, values: [HistoryMetric: Double]) { self.time = time; self.values = values }
}

/// The last fifteen minutes in memory, one sample per ten seconds, like the stored history.
public struct RecentHistory: Equatable, Sendable {
    public static let span: TimeInterval = 900
    private static let limit = Int(span) / HistoryBucket.length + 1

    /// The newest sample holds its first reading until its ten seconds are over, and then their average.
    /// Charts drawn from these samples therefore change once every ten seconds, not with every reading.
    public private(set) var samples: [RecentSample] = []
    private struct Total: Equatable, Sendable { var sum: Double; var count: Double }
    private var totals: [HistoryMetric: Total] = [:]
    public init() {}

    /// Fills the trend from stored history at launch. Stored values keep their own times and never become current readings.
    public mutating func seed(_ series: [HistoryMetric: [HistoryPoint]], now: SampleTime) {
        guard samples.isEmpty else { return }
        var byDate: [Date: [HistoryMetric: Double]] = [:]
        for (metric, points) in series { for point in points { byDate[point.date, default: [:]][metric] = point.average } }
        samples = byDate.filter { $0.key <= now.date && now.date.timeIntervalSince($0.key) <= Self.span }
            .sorted { $0.key < $1.key }
            .map { .init(time: .init(date: $0.key, uptime: now.uptime - now.date.timeIntervalSince($0.key)), values: $0.value) }
        totals = samples.last?.values.mapValues { .init(sum: $0, count: 1) } ?? [:]
    }

    public mutating func append(_ sample: RecentSample) {
        if let last = samples.last, last.slot == sample.slot {
            for (metric, value) in sample.values { totals[metric, default: .init(sum: 0, count: 0)].sum += value; totals[metric]?.count += 1 }
            // A metric that had no reading yet shows up at once.
            let values = last.values.merging(sample.values) { first, _ in first }
            if values.count != last.values.count { samples[samples.count - 1] = .init(time: last.time, values: values) }
            return
        }
        if let last = samples.last { samples[samples.count - 1] = .init(time: last.time, values: totals.mapValues { $0.sum / $0.count }) }
        totals = sample.values.mapValues { .init(sum: $0, count: 1) }
        samples.append(sample)
        // By the clock on the wall: uptime stands still during sleep, so last night would still look recent in the morning.
        let recent = sample.time.date.addingTimeInterval(-Self.span)...sample.time.date
        samples = samples.filter { recent.contains($0.time.date) }.suffix(Self.limit)
    }
}

public extension RecentSample { var slot: Int { Int(time.date.timeIntervalSince1970) / HistoryBucket.length } }
