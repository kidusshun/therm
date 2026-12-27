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

/// The last fifteen minutes in memory, bounded by both age and count.
public struct RecentHistory: Equatable, Sendable {
    public static let span: TimeInterval = 900
    static let limit = 1_000
    public private(set) var samples: [RecentSample] = []
    public init() {}

    /// Fills the trend from stored history at launch. Stored values keep their own times and never become current readings.
    public mutating func seed(_ series: [HistoryMetric: [HistoryPoint]], now: SampleTime) {
        guard samples.isEmpty else { return }
        var byDate: [Date: [HistoryMetric: Double]] = [:]
        for (metric, points) in series { for point in points { byDate[point.date, default: [:]][metric] = point.average } }
        samples = byDate.filter { $0.key <= now.date && now.date.timeIntervalSince($0.key) <= Self.span }
            .sorted { $0.key < $1.key }
            .map { .init(time: .init(date: $0.key, uptime: now.uptime - now.date.timeIntervalSince($0.key)), values: $0.value) }
    }

    /// Several providers publish within one tick, so samples closer than a second replace each other.
    public mutating func append(_ sample: RecentSample) {
        if let last = samples.last, sample.time.uptime - last.time.uptime < 0.9 {
            guard sample.time.uptime >= last.time.uptime else { return }
            let merged = last.values.merging(sample.values) { _, new in new }
            samples[samples.count - 1] = RecentSample(time: last.time, values: merged)
        } else {
            samples.append(sample)
        }
        let cutoff = sample.time.uptime - Self.span
        let expired = samples.prefix { $0.time.uptime < cutoff }.count
        samples.removeFirst(max(expired, samples.count - Self.limit))
    }
}
