// Compiled into ThermMonitoring and the transitional Kit readers. No UI or preference dependencies.
import Foundation
import Darwin

public enum NativeReadError: Error { case denied, failed, unsupported }

public struct NativeProcessIdentity: Equatable, Hashable, Codable, Sendable {
    public let pid: Int32
    /// Opaque native process birth token, paired with PID to detect reuse.
    public let startTime: UInt64
    public init(pid: Int32, startTime: UInt64) { self.pid = pid; self.startTime = startTime }
}

public struct NativeProcessCounter: Sendable {
    public let id: NativeProcessIdentity
    public let name: String
    public let userTicks: UInt64
    public let systemTicks: UInt64
    public let memoryBytes: UInt64
    public let readBytes: UInt64
    public let writeBytes: UInt64
    public init(id: NativeProcessIdentity, name: String, userTicks: UInt64, systemTicks: UInt64,
                memoryBytes: UInt64, readBytes: UInt64, writeBytes: UInt64) {
        self.id = id; self.name = name; self.userTicks = userTicks; self.systemTicks = systemTicks
        self.memoryBytes = memoryBytes; self.readBytes = readBytes; self.writeBytes = writeBytes
    }
}

public struct NativeProcessBatch: Sendable {
    public let counters: [NativeProcessCounter]
    public let deniedCount: Int
    public let disappearedCount: Int
    public init(counters: [NativeProcessCounter], deniedCount: Int = 0, disappearedCount: Int = 0) {
        self.counters = counters; self.deniedCount = deniedCount; self.disappearedCount = disappearedCount
    }
}

public enum NativeProcessAccess {
    public static func nanosecondsPerTick() throws -> Double {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { throw NativeReadError.failed }
        return Double(info.numer) / Double(info.denom)
    }

    public static func pids() throws -> [Int32] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { throw errno == EPERM || errno == EACCES ? NativeReadError.denied : .failed }
        // Leave room for concurrent launches. A bounded retry handles a full buffer.
        var capacity = Int(estimate) + 256
        for _ in 0..<3 {
            var pids = [Int32](repeating: 0, count: capacity)
            let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
            guard count >= 0 else { throw NativeReadError.failed }
            if count < capacity { return pids.prefix(Int(count)).filter { $0 >= 0 } }
            capacity *= 2
        }
        throw NativeReadError.failed
    }

    public static func name(_ pid: Int32) -> String {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let count = bytes.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
        guard count > 0 else { return "Process \(pid)" }
        let value = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        guard !value.isEmpty else { return "Process \(pid)" }
        // proc_name cuts long names short. The file name completes them; the rest of the path is dropped here.
        if value.utf8.count >= 31, let full = executableName(pid), full.hasPrefix(value) { return full }
        return value
    }

    /// Nil once that process has ended, even if its number was given to another.
    static func name(of id: NativeProcessIdentity) -> String? {
        let name = name(id.pid)
        return usage(id.pid)?.ri_proc_start_abstime == id.startTime ? name : nil
    }

    /// The app a process belongs to, so its icon can be shown. Used at once and never stored.
    public static func appBundle(_ pid: Int32) -> String? { path(pid).flatMap(appBundle(inside:)) }

    /// Helpers live inside the app they serve, so the outermost bundle wins.
    static func appBundle(inside path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    private static func executableName(_ pid: Int32) -> String? { path(pid)?.split(separator: "/").last.map(String.init) }

    private static func path(_ pid: Int32) -> String? {
        var bytes = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let count = bytes.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard count > 0 else { return nil }
        return String(decoding: bytes.prefix(Int(count)), as: UTF8.self)
    }

    private static func usage(_ pid: Int32) -> rusage_info_v4? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
        }
        return result == 0 ? usage : nil
    }

    /// A name is several calls per process, so a caller that needs only a few names reads without them and uses `name(of:)`.
    public static func read(names: Bool = true) throws -> NativeProcessBatch {
        var counters: [NativeProcessCounter] = []
        var denied = 0, disappeared = 0
        for pid in try pids() {
            guard let first = usage(pid) else {
                if errno == EPERM || errno == EACCES { denied += 1 } else { disappeared += 1 }
                continue
            }
            let name = names ? name(pid) : ""
            // The PID can exit/reappear while its name is being read. Never join two lifetimes.
            guard !names || usage(pid)?.ri_proc_start_abstime == first.ri_proc_start_abstime else {
                disappeared += 1
                continue
            }
            counters.append(.init(id: .init(pid: pid, startTime: first.ri_proc_start_abstime), name: name,
                                  userTicks: first.ri_user_time, systemTicks: first.ri_system_time,
                                  memoryBytes: first.ri_phys_footprint, readBytes: first.ri_diskio_bytesread,
                                  writeBytes: first.ri_diskio_byteswritten))
        }
        return NativeProcessBatch(counters: counters, deniedCount: denied, disappearedCount: disappeared)
    }
}

public struct NativeProcessUsage: Sendable {
    public let counter: NativeProcessCounter
    public let cpuPercent: Double?
    public let readBytesPerSecond: Double?
    public let writeBytesPerSecond: Double?
}

/// Mutable baselines belong to one actor or a legacy reader's read lock.
public final class NativeProcessSampler {
    private var previous: [NativeProcessIdentity: NativeProcessCounter] = [:]
    private var previousTime: TimeInterval?
    public init() {}
    public func reset() { previous = [:]; previousTime = nil }

    public func read(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime, names: Bool = true) throws -> (NativeProcessBatch, [NativeProcessUsage]) {
        let batch = try NativeProcessAccess.read(names: names)
        return (batch, sample(batch.counters, at: uptime, nanosecondsPerTick: try NativeProcessAccess.nanosecondsPerTick()))
    }

    public func sample(_ counters: [NativeProcessCounter], at uptime: TimeInterval, nanosecondsPerTick: Double) -> [NativeProcessUsage] {
        let elapsed = previousTime.map { uptime - $0 }
        defer {
            previous = Dictionary(counters.map { ($0.id, $0) }, uniquingKeysWith: { _, newest in newest })
            previousTime = uptime
        }
        return counters.map { counter in
            var cpu: Double?, read: Double?, write: Double?
            if let old = previous[counter.id], let elapsed, elapsed > 0, elapsed.isFinite {
                if counter.userTicks >= old.userTicks, counter.systemTicks >= old.systemTicks,
                   nanosecondsPerTick > 0, nanosecondsPerTick.isFinite {
                    let ticks = Double(counter.userTicks - old.userTicks) + Double(counter.systemTicks - old.systemTicks)
                    cpu = ticks * nanosecondsPerTick / 1_000_000_000 / elapsed * 100
                }
                if counter.readBytes >= old.readBytes { read = Double(counter.readBytes - old.readBytes) / elapsed }
                if counter.writeBytes >= old.writeBytes { write = Double(counter.writeBytes - old.writeBytes) / elapsed }
            }
            return NativeProcessUsage(counter: counter, cpuPercent: cpu, readBytesPerSecond: read, writeBytesPerSecond: write)
        }
    }
}
