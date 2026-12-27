import Foundation
import IOKit

func sysctlString(_ key: String) -> String {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return "unknown" }
    return String(cString: bytes)
}

struct ProbeFrame: Encodable {
    let hardware: String
    let chip: String
    let os: String
    let context: String
    let timestamp: Date
    let onExternalPower: Bool?
    let isCharging: Bool?
    let batteryCelsius: Double?
    let hidBatteryCelsius: Double?
    let upstreamReferenceValues: [String: Double]
    let samples: [ThermalSample]
    let candidateKeys: [String]
}

let arguments = CommandLine.arguments
let context = arguments.dropFirst().first ?? "unspecified"
let count = min(max(Int(arguments.dropFirst(2).first ?? "3") ?? 3, 1), 30)
let smc = SMC()
let reader = ThermalSensorReader(smc: smc)
let keys = smc.getAllKeys()
let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
func batteryProperty(_ name: String) -> CFTypeRef? {
    guard battery != 0 else { return nil }
    return IORegistryEntryCreateCFProperty(battery, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
encoder.outputFormatting = [.sortedKeys]
for index in 0..<count {
    let samples = reader.read()
    let hid = AppleSiliconSensors(0xff00, 5, 15)
    let hidBattery = (hid?["gas gauge battery"] as? NSNumber)?.doubleValue
    let references = Dictionary(uniqueKeysWithValues: ThermalSensorCatalog.m4Pro.compactMap { sensor -> (String, Double)? in
        guard let value = smc.getValue(sensor.key), value.isFinite else { return nil }
        return (sensor.key, value)
    })
    let temperature = (batteryProperty("Temperature") as? NSNumber)?.doubleValue
    let frame = ProbeFrame(hardware: sysctlString("hw.model"), chip: sysctlString("machdep.cpu.brand_string"),
                           os: ProcessInfo.processInfo.operatingSystemVersionString, context: context, timestamp: Date(),
                           onExternalPower: batteryProperty("ExternalConnected") as? Bool,
                           isCharging: batteryProperty("IsCharging") as? Bool,
                           batteryCelsius: temperature.map { $0 / 100 }, hidBatteryCelsius: hidBattery,
                           upstreamReferenceValues: references, samples: samples,
                           candidateKeys: keys.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") || $0.hasPrefix("Tg") })
    print(String(decoding: try encoder.encode(frame), as: UTF8.self))
    if index + 1 < count { Thread.sleep(forTimeInterval: 1) }
}
if battery != 0 { IOObjectRelease(battery) }

AppleSiliconSensorsReset()
