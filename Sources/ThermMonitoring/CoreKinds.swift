import Foundation
import IOKit

/// Apple silicon mixes two kinds of core. Empty wherever macOS doesn't say which is which.
public enum CoreKind: String, Codable, Sendable { case efficiency, performance }

enum CoreKinds {
    /// Read once: the layout can't change while the Mac runs.
    static let current: [CoreKind] = read()

    private static func read() -> [CoreKind] {
        let parent = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard parent != 0 else { return [] }
        defer { IOObjectRelease(parent) }
        var children: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &children) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(children) }
        var found: [Int: CoreKind] = [:]
        while case let child = IOIteratorNext(children), child != 0 {
            defer { IOObjectRelease(child) }
            func property(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(child, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let index = property("logical-cpu-id") as? Int, let type = property("cluster-type") as? Data else { return [] }
            switch type.first {
            case UInt8(ascii: "E"): found[index] = .efficiency
            case UInt8(ascii: "P"): found[index] = .performance
            default: return []
            }
        }
        return order(found)
    }

    /// Complete, or nothing at all.
    static func order(_ found: [Int: CoreKind]) -> [CoreKind] {
        let kinds = (0..<found.count).compactMap { found[$0] }
        return kinds.count == found.count ? kinds : []
    }
}
