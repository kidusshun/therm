public enum NativeProviders {
    public static func make() -> [any MetricProvider] {
        [CPUProvider(), ProcessProvider(), MemoryProvider(), BatteryProvider(), BatteryHealthProvider(),
         NetworkProvider(), DiskIOProvider(), DiskCapacityProvider(), ThermalStateProvider(), SMCThermalProvider()]
    }
}
