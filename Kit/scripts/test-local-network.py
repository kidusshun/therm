#!/usr/bin/env python3
"""Exercise the production local-counter reader with mocked OS counter/clock boundaries."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / "Modules/Net/readers.swift").read_text().replace("import Kit\n", "")
source = source.replace("ProcessInfo.processInfo.systemUptime", "Clock.now")
source = source.replace("SCDynamicStoreCopyValue(", "mockDynamicStore(")
source = source.replace("sysctl(", "mockSysctl(")
fixture = r'''
import Foundation
import Darwin
import SystemConfiguration
struct Bandwidth { var upload: Int64 = 0; var download: Int64 = 0 }
struct Network_interface { var status: Bool; var displayName: String; var BSDName: String }
struct Network_Usage {
    var bandwidth = Bandwidth(); var total = Bandwidth()
    var interface: Network_interface?; var status = false
}
enum ModuleType { case network }
class Reader<T> {
    var receive: (T?) -> Void
    init(_ type: ModuleType, callback: @escaping (T?) -> Void) { receive = callback }
    func callback(_ value: T) { receive(value) }
    func stop() {}; func pause() {}; func read() {}
}
class Store {
    static let shared = Store(); var selected = ""
    func string(key: String, defaultValue: String) -> String { selected }
}
enum Clock { static var now: Double = 100 }
var available = true
var bytes = Bandwidth(upload: 100, download: 200)
func mockDynamicStore(_ store: SCDynamicStore?, _ key: CFString) -> CFPropertyList? {
    return ["PrimaryInterface": "lo0"] as CFDictionary
}
func mockSysctl(_ mib: UnsafeMutablePointer<Int32>, _ length: UInt32,
                _ out: UnsafeMutableRawPointer?, _ size: UnsafeMutablePointer<Int>?,
                _ new: UnsafeMutableRawPointer?, _ newSize: Int) -> Int32 {
    guard available else { return -1 }
    size?.pointee = MemoryLayout<if_msghdr2>.size
    if let out {
        var header = if_msghdr2()
        header.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size)
        header.ifm_type = UInt8(RTM_IFINFO2)
        header.ifm_index = UInt16(if_nametoindex("lo0"))
        header.ifm_data.ifi_obytes = UInt64(bytes.upload)
        header.ifm_data.ifi_ibytes = UInt64(bytes.download)
        withUnsafePointer(to: &header) { out.copyMemory(from: $0, byteCount: MemoryLayout<if_msghdr2>.size) }
    }
    return 0
}
var samples: [Network_Usage] = []
let reader = UsageReader(.network) { if let value = $0 { samples.append(value) } }
func expect(_ condition: Bool, _ message: String) {
    guard condition else { fatalError(message) }
    print("PASS: \(message)")
}
reader.read()
expect(samples.last!.bandwidth.upload == 0, "initial counter sample is a baseline")
Clock.now += 2; bytes = Bandwidth(upload: 300, download: 600); reader.read()
expect(samples.last!.bandwidth.upload == 100 && samples.last!.bandwidth.download == 200, "rates use elapsed seconds")
expect(samples.last!.total.upload == 200 && samples.last!.total.download == 400, "totals count bytes rather than rates")
Clock.now += 1; bytes = Bandwidth(upload: 10, download: 20); reader.read()
expect(samples.last!.bandwidth.upload == 0 && samples.last!.bandwidth.download == 0, "counter reset cannot produce negative rates")
reader.stop(); Clock.now += 20; bytes = Bandwidth(upload: 1000, download: 2000); reader.read()
expect(samples.last!.bandwidth.upload == 0, "resume starts with a fresh baseline")
available = false; Clock.now += 1; reader.read()
expect(!samples.last!.status && samples.last!.interface == nil, "unavailable counters clear interface status")
available = true; Clock.now += 1; reader.read()
expect(samples.last!.bandwidth.upload == 0, "counter recovery starts with a fresh baseline")
reader.pause(); Clock.now += 5; bytes = Bandwidth(upload: 1500, download: 3000); reader.read()
expect(samples.last!.bandwidth.upload == 0, "pause clears the sampling baseline")
Store.shared.selected = "therm_missing_interface"; Clock.now += 1; reader.read()
expect(!samples.last!.status, "missing selected interface is unavailable")
'''
with tempfile.TemporaryDirectory(prefix="therm-local-network-") as directory:
    main = Path(directory) / "main.swift"
    main.write_text(source + fixture)
    binary = Path(directory) / "test-network"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
