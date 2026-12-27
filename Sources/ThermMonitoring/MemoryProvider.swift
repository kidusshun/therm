import Foundation
import Darwin

public actor MemoryProvider: MetricProvider {
    public nonisolated let id: MetricID = .memory
    public nonisolated let source: MetricSource = .mach
    public init() {}

    public func read(at time: SampleTime) async throws -> MetricUpdate {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { throw ProviderFailure(.failed) }
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { throw ProviderFailure(.failed) }
        let bytes = UInt64(pageSize)
        let active = UInt64(stats.active_count) * bytes, inactive = UInt64(stats.inactive_count) * bytes
        let wired = UInt64(stats.wire_count) * bytes, compressed = UInt64(stats.compressor_page_count) * bytes
        let cached = (UInt64(stats.purgeable_count) + UInt64(stats.external_page_count)) * bytes
        let pageable = active + inactive + UInt64(stats.speculative_count) * bytes
        let app = pageable >= cached ? pageable - cached : 0
        let total = ProcessInfo.processInfo.physicalMemory
        let used = min(total, app + wired + compressed)
        var pressureCode: UInt32 = 0, pressureSize = MemoryLayout<UInt32>.size
        let pressureResult = sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureCode, &pressureSize, nil, 0)
        let pressureError = errno
        let pressure: MemoryPressure? = switch pressureCode { case 1: .normal; case 2: .warning; case 4: .critical; default: nil }
        let pressureAvailability: MetricAvailability = pressureResult == 0 ? (pressure == nil ? .unsupported : .available) : Self.failure(pressureError)
        var swap = xsw_usage(), swapSize = MemoryLayout<xsw_usage>.size
        let swapResult = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        let swapAvailability: MetricAvailability = swapResult == 0 ? .available : Self.failure(errno)
        let value = MemoryUsage(totalBytes: total, usedBytes: used, activeBytes: active, inactiveBytes: inactive,
                                wiredBytes: wired, compressedBytes: compressed, cachedBytes: cached, appBytes: app,
                                swap: swapResult == 0 ? SwapUsage(totalBytes: swap.xsu_total, usedBytes: swap.xsu_used) : nil,
                                swapAvailability: swapAvailability, pressure: pressureResult == 0 ? pressure : nil,
                                pressureAvailability: pressureAvailability)
        return .memory(.init(value, at: time, source: source, maximumAge: id.samplingClass.defaultMaximumAge))
    }

    private static func failure(_ error: Int32) -> MetricAvailability { error == EPERM || error == EACCES ? .denied : .failed }
}
