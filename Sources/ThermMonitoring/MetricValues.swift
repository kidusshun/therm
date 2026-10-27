import Foundation

public struct CPUUsage: Codable, Equatable, Sendable {
    /// Machine-normalized 0...100, unlike process CPU which uses one core as 100%.
    public let overallPercent: Double
    public let perCorePercent: [Double]
    public let systemPercent: Double
    public let userPercent: Double
    public let idlePercent: Double
    public let loadAverages: [Double]
    public let uptimeSeconds: TimeInterval

    public init(overallPercent: Double, perCorePercent: [Double], systemPercent: Double, userPercent: Double,
                idlePercent: Double, loadAverages: [Double], uptimeSeconds: TimeInterval) {
        self.overallPercent = overallPercent
        self.perCorePercent = perCorePercent
        self.systemPercent = systemPercent
        self.userPercent = userPercent
        self.idlePercent = idlePercent
        self.loadAverages = loadAverages
        self.uptimeSeconds = uptimeSeconds
    }
}

public struct ProcessUsage: Codable, Equatable, Identifiable, Sendable {
    public typealias Identity = NativeProcessIdentity
    public let id: Identity
    public let name: String
    /// 100% means one fully occupied CPU core. May exceed 100%.
    public let cpuPercent: Double

    public init(id: Identity, name: String, cpuPercent: Double) {
        self.id = id
        self.name = name
        self.cpuPercent = cpuPercent
    }
}

public struct ProcessSnapshot: Codable, Equatable, Sendable {
    public let entries: [ProcessUsage]
    public let deniedCount: Int
    public let disappearedCount: Int
    public init(entries: [ProcessUsage], deniedCount: Int, disappearedCount: Int) {
        self.entries = entries; self.deniedCount = deniedCount; self.disappearedCount = disappearedCount
    }
}

public enum MemoryPressure: String, Codable, Sendable { case normal, warning, critical }
public struct SwapUsage: Codable, Equatable, Sendable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public init(totalBytes: UInt64, usedBytes: UInt64) { self.totalBytes = totalBytes; self.usedBytes = usedBytes }
}
public struct MemoryUsage: Codable, Equatable, Sendable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let activeBytes: UInt64
    public let inactiveBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedBytes: UInt64
    public let appBytes: UInt64
    public let swap: SwapUsage?
    public let swapAvailability: MetricAvailability
    public let pressure: MemoryPressure?
    public let pressureAvailability: MetricAvailability

    public init(totalBytes: UInt64, usedBytes: UInt64, activeBytes: UInt64, inactiveBytes: UInt64,
                wiredBytes: UInt64, compressedBytes: UInt64, cachedBytes: UInt64, appBytes: UInt64, swap: SwapUsage?, swapAvailability: MetricAvailability,
                pressure: MemoryPressure?, pressureAvailability: MetricAvailability) {
        self.totalBytes = totalBytes; self.usedBytes = usedBytes
        self.activeBytes = activeBytes; self.inactiveBytes = inactiveBytes
        self.wiredBytes = wiredBytes; self.compressedBytes = compressedBytes; self.cachedBytes = cachedBytes
        self.appBytes = appBytes; self.swap = swap; self.swapAvailability = swapAvailability
        self.pressure = pressure; self.pressureAvailability = pressureAvailability
    }
}

public enum PowerSource: String, Codable, Sendable { case battery, external, unknown }
public enum BatteryState: String, Codable, Sendable { case charging, discharging, full, pluggedIn, unknown }
public struct BatteryUsage: Codable, Equatable, Sendable {
    public let chargePercent: Double
    public let state: BatteryState
    public let powerSource: PowerSource
    public let temperatureCelsius: Double?
    public let remainingSeconds: TimeInterval?
    public init(chargePercent: Double, state: BatteryState, powerSource: PowerSource, temperatureCelsius: Double?,
                remainingSeconds: TimeInterval?) {
        self.chargePercent = chargePercent; self.state = state; self.powerSource = powerSource
        self.temperatureCelsius = temperatureCelsius; self.remainingSeconds = remainingSeconds
    }
}
public struct BatteryHealth: Codable, Equatable, Sendable {
    public let healthPercent: Double?
    public let cycleCount: Int?
    public init(healthPercent: Double?, cycleCount: Int?) { self.healthPercent = healthPercent; self.cycleCount = cycleCount }
}

public struct ByteRates: Codable, Equatable, Sendable {
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double
    public init(readBytesPerSecond: Double, writeBytesPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond; self.writeBytesPerSecond = writeBytesPerSecond
    }
}
public struct NetworkInterfaceUsage: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let isActive: Bool
    public let isLoopback: Bool
    public let rates: ByteRates?
    public let availability: MetricAvailability
    public init(id: String, name: String, isActive: Bool, isLoopback: Bool, rates: ByteRates?, availability: MetricAvailability) {
        self.id = id; self.name = name; self.isActive = isActive; self.isLoopback = isLoopback
        self.rates = rates; self.availability = availability
    }
}
public struct NetworkUsage: Codable, Equatable, Sendable {
    public let interfaces: [NetworkInterfaceUsage]
    /// Receive = read, transmit = write. Loopback is excluded.
    public let combinedRates: ByteRates?
    public let combinedAvailability: MetricAvailability
    public init(interfaces: [NetworkInterfaceUsage], combinedRates: ByteRates?, combinedAvailability: MetricAvailability) {
        self.interfaces = interfaces; self.combinedRates = combinedRates; self.combinedAvailability = combinedAvailability
    }
}
public struct DiskCapacity: Codable, Equatable, Sendable {
    public let totalBytes: UInt64
    public let availableBytes: UInt64
    public init(totalBytes: UInt64, availableBytes: UInt64) { self.totalBytes = totalBytes; self.availableBytes = availableBytes }
}
public enum ThermalState: String, Codable, Sendable { case nominal, fair, serious, critical, unknown }
