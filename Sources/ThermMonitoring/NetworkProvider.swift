import Foundation
import Darwin

public struct InterfaceCounters: Sendable {
    public let id: String
    public let name: String
    public let generation: String
    public let active: Bool
    public let loopback: Bool
    public let received: UInt64
    public let transmitted: UInt64
    public init(id: String, name: String, generation: String, active: Bool, loopback: Bool, received: UInt64, transmitted: UInt64) {
        self.id = id; self.name = name; self.generation = generation; self.active = active; self.loopback = loopback
        self.received = received; self.transmitted = transmitted
    }
}

public struct NetworkAccumulator: Sendable {
    private var previous: [String: (InterfaceCounters, TimeInterval)] = [:]
    public init() {}
    public mutating func reset() { previous = [:] }
    public mutating func sample(_ counters: [InterfaceCounters], at uptime: TimeInterval) -> NetworkUsage {
        defer { previous = Dictionary(counters.filter { $0.active }.map { ($0.id, ($0, uptime)) }, uniquingKeysWith: { _, last in last }) }
        let interfaces = counters.sorted { $0.id < $1.id }.map { current in
            var rates: ByteRates?
            if current.active, let (old, sampledAt) = previous[current.id], old.generation == current.generation,
               current.received >= old.received, current.transmitted >= old.transmitted {
                let elapsed = uptime - sampledAt
                if elapsed > 0, elapsed.isFinite {
                    rates = ByteRates(readBytesPerSecond: Double(current.received - old.received) / elapsed,
                                      writeBytesPerSecond: Double(current.transmitted - old.transmitted) / elapsed)
                }
            }
            return NetworkInterfaceUsage(id: current.id, name: current.name, isActive: current.active,
                                         isLoopback: current.loopback, rates: rates, availability: rates == nil ? .missing : .available)
        }
        let active = interfaces.filter { $0.isActive && !$0.isLoopback }
        var combined: ByteRates?
        if !active.isEmpty, active.allSatisfy({ $0.rates != nil }) {
            combined = ByteRates(readBytesPerSecond: active.compactMap(\.rates?.readBytesPerSecond).reduce(0, +),
                                 writeBytesPerSecond: active.compactMap(\.rates?.writeBytesPerSecond).reduce(0, +))
        }
        return NetworkUsage(interfaces: interfaces, combinedRates: combined, combinedAvailability: combined == nil ? .missing : .available)
    }
}

public actor NetworkProvider: MetricProvider {
    public nonisolated let id: MetricID = .network
    public nonisolated let source: MetricSource = .sysctl
    private var accumulator = NetworkAccumulator()
    public init() {}
    public func resetBaseline() { accumulator.reset() }
    public func read(at time: SampleTime) async throws -> MetricUpdate {
        do {
            let usage = accumulator.sample(try Self.counters(), at: time.uptime)
            return .network(.init(usage, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
        } catch { accumulator.reset(); throw error }
    }

    private static func counters() throws -> [InterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { throw ProviderFailure(.failed) }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &bytes, &size, nil, 0) == 0 else { throw ProviderFailure(.failed) }
        bytes = Array(bytes.prefix(size))
        var result: [InterfaceCounters] = []
        for message in try messageRanges(bytes) {
            let offset = message.lowerBound, length = message.count
            guard Int32(bytes[offset + 3]) == RTM_IFINFO2 else { continue }
            guard length >= MemoryLayout<if_msghdr2>.size else { throw ProviderFailure(.failed) }
            let entry = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self) }
            var nameBytes = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
            guard if_indextoname(UInt32(entry.ifm_index), &nameBytes) != nil else { continue }
            let name = String(decoding: nameBytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let generation = "\(entry.ifm_data.ifi_lastchange.tv_sec):\(entry.ifm_data.ifi_lastchange.tv_usec)"
            result.append(InterfaceCounters(id: "\(entry.ifm_index):\(name)", name: name, generation: generation,
                                             active: entry.ifm_flags & IFF_UP != 0 && entry.ifm_flags & IFF_RUNNING != 0,
                                             loopback: entry.ifm_flags & IFF_LOOPBACK != 0,
                                             received: entry.ifm_data.ifi_ibytes, transmitted: entry.ifm_data.ifi_obytes))
        }
        return result
    }

    static func messageRanges(_ bytes: [UInt8]) throws -> [Range<Int>] {
        // Routing address messages can be shorter than if_msghdr. Only their first four bytes are shared.
        var offset = 0, ranges: [Range<Int>] = []
        while offset + 4 <= bytes.count {
            let length = Int(bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self) })
            guard length >= 4, offset + length <= bytes.count else { throw ProviderFailure(.failed) }
            ranges.append(offset..<(offset + length)); offset += length
        }
        guard offset == bytes.count else { throw ProviderFailure(.failed) }
        return ranges
    }
}
