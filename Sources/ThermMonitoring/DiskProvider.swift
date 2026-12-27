import Foundation
import IOKit
import IOKit.storage

public struct StorageCounters: Sendable {
    public let id: UInt64
    public let ancestors: Set<UInt64>
    public let readBytes: UInt64
    public let writeBytes: UInt64
    public init(id: UInt64, ancestors: Set<UInt64>, readBytes: UInt64, writeBytes: UInt64) {
        self.id = id; self.ancestors = ancestors; self.readBytes = readBytes; self.writeBytes = writeBytes
    }
}

public struct DiskIOAccumulator: Sendable {
    private var previous: [UInt64: StorageCounters] = [:]
    private var previousTime: TimeInterval?
    public init() {}
    public mutating func reset() { previous = [:]; previousTime = nil }
    public mutating func sample(_ counters: [StorageCounters], at uptime: TimeInterval) -> ByteRates? {
        let unique = Dictionary(counters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(unique.keys)
        let roots = unique.values.filter { $0.ancestors.isDisjoint(with: ids) }
        defer { previous = Dictionary(roots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }); previousTime = uptime }
        guard !roots.isEmpty, let previousTime else { return nil }
        let elapsed = uptime - previousTime
        guard elapsed > 0, elapsed.isFinite else { return nil }
        var read = 0.0, write = 0.0
        for current in roots {
            guard let old = previous[current.id], current.readBytes >= old.readBytes, current.writeBytes >= old.writeBytes else { return nil }
            read += Double(current.readBytes - old.readBytes) / elapsed
            write += Double(current.writeBytes - old.writeBytes) / elapsed
        }
        return ByteRates(readBytesPerSecond: read, writeBytesPerSecond: write)
    }
}

public actor DiskIOProvider: MetricProvider {
    public nonisolated let id: MetricID = .diskIO
    public nonisolated let source: MetricSource = .ioKit
    private var accumulator = DiskIOAccumulator()
    /// A driver's place in the device tree never changes, and a new device gets a new number.
    private var ancestors: [UInt64: Set<UInt64>] = [:]
    public init() {}
    public func resetBaseline() { accumulator.reset(); ancestors = [:] }
    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let counters = try counters()
            guard !counters.isEmpty else { return .unavailable(.diskIO, status: .unsupported, at: time, source: source) }
            guard let rates = accumulator.sample(counters, at: time.uptime) else {
                return .unavailable(.diskIO, status: .missing, at: time, source: source)
            }
            return .diskIO(.init(rates, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch { accumulator.reset(); throw error }
    }

    private func counters() throws -> [StorageCounters] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOBlockStorageDriverClass), &iterator) == KERN_SUCCESS else { throw ProviderFailure(.failed) }
        defer { IOObjectRelease(iterator) }
        var counters: [StorageCounters] = []
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            let current = entry
            defer { IOObjectRelease(current) }
            entry = IOIteratorNext(iterator)
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(current, &id) == KERN_SUCCESS,
                  let stats = IORegistryEntryCreateCFProperty(current, kIOBlockStorageDriverStatisticsKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let read = NativeNumbers.unsigned(stats[kIOBlockStorageDriverStatisticsBytesReadKey]),
                  let write = NativeNumbers.unsigned(stats[kIOBlockStorageDriverStatisticsBytesWrittenKey]) else { throw ProviderFailure(.failed) }
            let above = try ancestors[id] ?? Self.ancestorIDs(current)
            ancestors[id] = above
            counters.append(.init(id: id, ancestors: above, readBytes: read, writeBytes: write))
        }
        guard IOIteratorIsValid(iterator) != 0 else { throw ProviderFailure(.failed) }
        return counters
    }

    private static func ancestorIDs(_ driver: io_registry_entry_t) throws -> Set<UInt64> {
        IOObjectRetain(driver)
        var queue = [driver], index = 0
        defer { queue.forEach { IOObjectRelease($0) } }
        var visited: Set<UInt64> = []
        var ancestors: Set<UInt64> = []
        while index < queue.count {
            let entry = queue[index]; index += 1
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { throw ProviderFailure(.failed) }
            guard visited.insert(id).inserted else { continue }
            guard visited.count <= 512 else { throw ProviderFailure(.failed) }
            if entry != driver { ancestors.insert(id) }
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { throw ProviderFailure(.failed) }
            defer { IOObjectRelease(iterator) }
            var parent = IOIteratorNext(iterator)
            while parent != 0 { queue.append(parent); parent = IOIteratorNext(iterator) }
            guard IOIteratorIsValid(iterator) != 0 else { throw ProviderFailure(.failed) }
        }
        return ancestors
    }
}

public actor DiskCapacityProvider: MetricProvider {
    public nonisolated let id: MetricID = .diskCapacity
    public nonisolated let source: MetricSource = .foundation
    public init() {}
    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let values = try URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
            guard let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity,
                  total > 0, available >= 0, available <= total else { throw ProviderFailure(.failed) }
            return .diskCapacity(.init(DiskCapacity(totalBytes: UInt64(total), availableBytes: UInt64(available)), at: time,
                                       source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch { throw ProviderFailure(.failed) }
    }
}
