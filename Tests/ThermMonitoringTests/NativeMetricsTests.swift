import Foundation
import IOKit.ps
import Testing
@testable import ThermMonitoring

private func process(_ pid: Int32 = 10, birth: UInt64 = 1, user: UInt64, system: UInt64 = 0, read: UInt64 = 0) -> NativeProcessCounter {
    .init(id: .init(pid: pid, startTime: birth), name: "Observed process", userTicks: user, systemTicks: system,
          memoryBytes: 1024, readBytes: read, writeBytes: 0)
}

@Test func processCPUUsesMachTimebaseAndOneCorePercent() {
    let sampler = NativeProcessSampler()
    #expect(sampler.sample([process(user: 0)], at: 1, nanosecondsPerTick: 125.0 / 3).first?.cpuPercent == nil)
    let one = sampler.sample([process(user: 24_000_000)], at: 2, nanosecondsPerTick: 125.0 / 3)
    #expect(abs((one.first?.cpuPercent ?? 0) - 100) < 0.0001)
    let two = sampler.sample([process(user: 72_000_000)], at: 3, nanosecondsPerTick: 125.0 / 3)
    #expect(abs((two.first?.cpuPercent ?? 0) - 200) < 0.0001)
}

@Test func processReuseExitAndCounterResetRequireNewBaselines() {
    let sampler = NativeProcessSampler()
    _ = sampler.sample([process(user: 100, read: 100)], at: 1, nanosecondsPerTick: 1)
    #expect(sampler.sample([process(birth: 2, user: 500, read: 500)], at: 2, nanosecondsPerTick: 1).first?.cpuPercent == nil)
    #expect(sampler.sample([process(birth: 2, user: 10, read: 10)], at: 3, nanosecondsPerTick: 1).first?.cpuPercent == nil)
    #expect(sampler.sample([process(birth: 2, user: 20, read: 20)], at: 4, nanosecondsPerTick: 1).first?.readBytesPerSecond == 10)
    _ = sampler.sample([], at: 5, nanosecondsPerTick: 1)
    #expect(sampler.sample([process(birth: 2, user: 30)], at: 6, nanosecondsPerTick: 1).first?.cpuPercent == nil)
    sampler.reset()
    #expect(sampler.sample([process(birth: 2, user: 40)], at: 7, nanosecondsPerTick: 1).first?.cpuPercent == nil)
}

@Test func cpuIsNormalizedAcrossCoresAndResetsOnTopologyOrCounters() throws {
    var accumulator = CPUAccumulator()
    let zero = CPUTicks(user: 0, system: 0, idle: 0)
    #expect(accumulator.sample([zero, zero], loadAverages: [0, 0, 0], uptime: 1) == nil)
    let sampled = accumulator.sample([.init(user: 100, system: 0, idle: 0), .init(user: 0, system: 0, idle: 100)], loadAverages: [1, 2, 3], uptime: 2)
    let usage = try #require(sampled)
    #expect(usage.overallPercent == 50 && usage.perCorePercent == [100, 0])
    #expect(usage.systemPercent + usage.userPercent + usage.idlePercent == 100)
    #expect(accumulator.sample([zero, zero], loadAverages: [0, 0, 0], uptime: 3) == nil)
    #expect(accumulator.sample([zero], loadAverages: [0, 0, 0], uptime: 4) == nil)
}

private func interface(_ id: String = "1:en0", generation: String = "a", active: Bool = true, loopback: Bool = false,
                       received: UInt64, transmitted: UInt64 = 0) -> InterfaceCounters {
    .init(id: id, name: id, generation: generation, active: active, loopback: loopback, received: received, transmitted: transmitted)
}

@Test func networkRatesUseElapsedTimeAndExcludeLoopback() {
    var accumulator = NetworkAccumulator()
    #expect(accumulator.sample([interface(received: 100)], at: 1).combinedRates == nil)
    _ = accumulator.sample([interface(received: 100), interface("2:lo0", loopback: true, received: 0)], at: 2)
    let usage = accumulator.sample([interface(received: 300, transmitted: 100), interface("2:lo0", loopback: true, received: 1_000_000)], at: 4)
    #expect(usage.combinedRates == ByteRates(readBytesPerSecond: 100, writeBytesPerSecond: 50))
    #expect(usage.interfaces.first { $0.isLoopback }?.rates?.readBytesPerSecond == 500_000)
}

@Test func tunnelledTrafficIsCountedOnce() {
    func named(_ name: String, _ received: UInt64) -> InterfaceCounters { .init(id: name, name: name, generation: "a", active: true, loopback: false, received: received, transmitted: 0) }
    var accumulator = NetworkAccumulator()
    _ = accumulator.sample([named("en0", 0), named("utun4", 0), named("bridge100", 0)], at: 1)
    let usage = accumulator.sample([named("en0", 1_000), named("utun4", 950), named("bridge100", 500)], at: 2)
    #expect(usage.combinedRates?.readBytesPerSecond == 1_000)
    #expect(usage.interfaces.count == 3)
    // Without any hardware interface, what is left still counts.
    var tunnelOnly = NetworkAccumulator()
    _ = tunnelOnly.sample([named("utun4", 0)], at: 1)
    #expect(tunnelOnly.sample([named("utun4", 10)], at: 2).combinedRates?.readBytesPerSecond == 10)
}

@Test func timeSinceRestartIncludesSleep() { #expect(CPUProvider.sinceRestart >= ProcessInfo.processInfo.systemUptime - 1) }

@Test func networkReplacementReconnectDecreaseAndNewInterfaceInvalidateCombinedRate() {
    var accumulator = NetworkAccumulator()
    _ = accumulator.sample([interface(received: 100)], at: 1)
    #expect(accumulator.sample([interface(generation: "b", received: 10_000)], at: 2).combinedRates == nil)
    #expect(accumulator.sample([interface(generation: "b", received: 1)], at: 3).combinedRates == nil)
    _ = accumulator.sample([interface(active: false, received: 1)], at: 4)
    #expect(accumulator.sample([interface(received: 20)], at: 5).combinedRates == nil)
    let usage = accumulator.sample([interface(received: 40), interface("3:en1", received: 100)], at: 6)
    #expect(usage.interfaces.first?.rates != nil)
    #expect(usage.combinedAvailability == .missing && usage.combinedRates == nil)
}

@Test func routingParserAcceptsShortAddressMessagesAndRejectsTruncation() throws {
    let bytes: [UInt8] = [8, 0, 5, 12, 0, 0, 0, 0, 4, 0, 5, 12]
    #expect(try NetworkProvider.messageRanges(bytes[...]) == [0..<8, 8..<12])
    #expect(throws: ProviderFailure.self) { try NetworkProvider.messageRanges([0, 0, 5, 12]) }
    #expect(throws: ProviderFailure.self) { try NetworkProvider.messageRanges([8, 0, 5, 12]) }
}

@Test func interfaceNamesComeFromTheLinkAddress() {
    let address: [UInt8] = [20, UInt8(AF_LINK), 4, 0, 6, 3, 6, 0] + Array("en0".utf8) + [1, 2, 3, 4, 5, 6]
    #expect(NetworkProvider.name(address[...]) == "en0")
    #expect(NetworkProvider.name(address[..<9]) == nil)
    #expect(NetworkProvider.name([20, UInt8(AF_INET), 4, 0, 6, 3, 6, 0]) == nil)
}

@Test func storageRatesDeduplicateIDsAndAncestry() {
    var accumulator = DiskIOAccumulator()
    let parent = StorageCounters(id: 1, ancestors: [], readBytes: 0, writeBytes: 0)
    let child = StorageCounters(id: 2, ancestors: [1], readBytes: 0, writeBytes: 0)
    #expect(accumulator.sample([parent, parent, child], at: 1) == nil)
    let next = StorageCounters(id: 1, ancestors: [], readBytes: 200, writeBytes: 100)
    let nextChild = StorageCounters(id: 2, ancestors: [1], readBytes: 200, writeBytes: 100)
    #expect(accumulator.sample([next, next, nextChild], at: 3) == ByteRates(readBytesPerSecond: 100, writeBytesPerSecond: 50))
    #expect(accumulator.sample([parent], at: 4) == nil)
    #expect(accumulator.sample([StorageCounters(id: 3, ancestors: [], readBytes: 999, writeBytes: 999)], at: 5) == nil)
}

@Test func batteryTransitionsAndMissingValuesDoNotBecomeZeroEstimates() throws {
    var values: [String: Any] = [kIOPSCurrentCapacityKey: 50, kIOPSMaxCapacityKey: 100,
                                kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSTimeToEmptyKey: 120]
    let discharging = try BatteryProvider.parse(description: values, registry: ["IsCharging": false])
    #expect(discharging.state == .discharging && discharging.chargePercent == 50 && discharging.remainingSeconds == 7200)
    values[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
    values[kIOPSTimeToFullChargeKey] = 30
    #expect(try BatteryProvider.parse(description: values, registry: ["IsCharging": true]).remainingSeconds == 1800)
    #expect(try BatteryProvider.parse(description: values, registry: ["IsCharging": false]).remainingSeconds == nil)
    values.removeValue(forKey: kIOPSCurrentCapacityKey)
    #expect(throws: ProviderFailure.self) { try BatteryProvider.parse(description: values, registry: nil) }
}

@Test func batteryHealthUsesNestedCapacitiesWithMatchingUnits() throws {
    let fields: [String: Any] = ["MaxCapacity": 100, "CycleCount": 122,
                               "BatteryData": ["DesignCapacity": 6249, "NominalChargeCapacity": 6088, "FullChargeCapacity": 5936]]
    let health = BatteryHealthProvider.parse(fields)
    let percent = try #require(health.healthPercent), expected: Double = 6088.0 / 6249.0 * 100.0
    #expect(abs(percent - expected) < 0.0001)
    #expect(health.cycleCount == 122)
    #expect(BatteryHealthProvider.parse(["MaxCapacity": 100]).healthPercent == nil)
    #expect(BatteryHealthProvider.parse(["DesignCapacity": 6000, "AppleRawMaxCapacity": 0]).healthPercent == nil)
    #expect(NativeNumbers.unsigned(true) == nil)
}

@Test func batteryTemperaturePreservesItsSourceWithoutBecomingCPUFallback() {
    let time = MockSnapshots.referenceTime
    let snapshot = MockSnapshots.make(.idle)
    let noRegistryTemperature = BatteryUsage(chargePercent: 50, state: .discharging, powerSource: .battery,
                                             temperatureCelsius: nil, remainingSeconds: nil)
    let derived = snapshot.applying(.battery(.init(noRegistryTemperature, at: time, source: .ioKit, maximumAge: 6)), at: time)
    #expect(derived.batteryTemperature(at: time.uptime)?.measurement.source == .mock)
    #expect(derived.batteryTemperature(at: time.uptime + 7) == nil)
    #expect(derived.hottestCPU(at: time.uptime) == 42)
}

@Test func thermalPressureRemainsIndependentOfTemperature() {
    #expect(ThermalStateProvider.map(.nominal) == .nominal)
    #expect(ThermalStateProvider.map(.fair) == .fair)
    #expect(ThermalStateProvider.map(.serious) == .serious)
    #expect(ThermalStateProvider.map(.critical) == .critical)
}

@Test func processNamesCarryNoPathSeparators() throws {
    let names = try NativeProcessAccess.read().counters.map(\.name)
    #expect(!names.isEmpty)
    #expect(!names.contains { $0.hasPrefix("/") })
}
