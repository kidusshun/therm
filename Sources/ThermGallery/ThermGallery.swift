import AppKit
import SwiftUI
import ThermMonitoring
@testable import ThermUI

/// Mock situations the panel must survive. No sensor is read here.
enum Situation: String, CaseIterable {
    case normal, busy, serious, charging, denied, missingTemperature, longNames, emptyHistory, stale

    var explanation: String {
        switch self {
        case .busy, .longNames: "CPU load has stayed high. Xcode and Safari are the busiest apps."
        case .serious: "CPU load has stayed high, and macOS reports serious thermal pressure."
        case .charging: "Charging may be adding warmth. CPU load is low."
        case .denied: "Therm can’t see which apps are busy."
        case .missingTemperature: "CPU load is low. The CPU temperature isn’t available."
        case .stale: "Waiting for fresh readings."
        default: "Nothing unusual. CPU load is low."
        }
    }

    var hot: Bool { self == .busy || self == .serious || self == .longNames }

    func snapshot(at now: SampleTime = MockSnapshots.referenceTime) -> MetricSnapshot {
        let sampled = self == .stale ? SampleTime(date: now.date.addingTimeInterval(-120), uptime: now.uptime - 120) : now
        func reading<T>(_ value: T, _ age: TimeInterval = 90) -> MetricReading<T> { .init(value, at: sampled, source: .mock, maximumAge: age) }
        func sensor(_ key: String, _ location: SensorLocation, _ value: Double) -> SensorReading {
            .init(id: key, label: key, location: location, locationConfidence: "mock", unit: location == .fan ? .rpm : .celsius,
                  useForDefaultCPU: location == .cpuZone, measurement: reading(value))
        }
        let names = self == .longNames
            ? ["com.apple.WebKit.WebContent.Development.SafariTechnologyPreview", "Adobe Media Encoder 2026 Render Helper (Background)",
"WindowServer", "Google Chrome Helper (Renderer)", "kernel_task"]
            : ["Xcode", "Safari", "WindowServer", "Spotify", "Terminal"]
        let shares: [Double] = hot ? [412, 128, 46, 12, 7] : [18, 9, 6, 3, 1]
        let cores: [Double] = hot ? [64, 71, 58, 77, 98, 100, 92, 96, 88, 99, 73, 81] : [22, 31, 14, 9, 6, 18, 3, 2, 11, 4, 1, 0]
        let load = cores.reduce(0, +) / Double(cores.count)
        let cpuTemperature = self == .serious ? 97.0 : hot ? 84.0 : 47.0
        let gib = 1_073_741_824.0
        let kinds: [CoreKind] = Array(repeating: .efficiency, count: 4) + Array(repeating: .performance, count: 8)
        let rates = ByteRates(readBytesPerSecond: hot ? 38_400_000 : 48_000, writeBytesPerSecond: hot ? 12_100_000 : 9_000)
        let cpu = CPUUsage(overallPercent: load, perCorePercent: cores, systemPercent: load * 0.2, userPercent: load * 0.8,
                           idlePercent: 100 - load, loadAverages: [3.1, 2.8, 2.4], uptimeSeconds: 270_000,
                           coreKinds: kinds)
        let memory = MemoryUsage(totalBytes: UInt64(24 * gib), usedBytes: UInt64((hot ? 19.6 : 14.2) * gib), activeBytes: 0, inactiveBytes: 0,
                                 wiredBytes: UInt64(2.9 * gib), compressedBytes: UInt64(1.8 * gib), cachedBytes: UInt64(5.1 * gib), appBytes: UInt64((hot ? 14.9 : 9.5) * gib),
                                 swap: .init(totalBytes: UInt64(2 * gib), usedBytes: UInt64(0.4 * gib)), swapAvailability: .available,
                                 pressure: .normal, pressureAvailability: .available)
        let battery = BatteryUsage(chargePercent: self == .charging ? 58 : 76, state: self == .charging ? .charging : .discharging,
                                   powerSource: self == .charging ? .external : .battery, temperatureCelsius: self == .charging ? 35 : 30,
                                   remainingSeconds: self == .charging ? nil : 15_600,
                                   watts: self == .charging ? 41.2 : hot ? -38.4 : -6.3)
        let state: ThermalState = self == .serious ? .serious : hot ? .fair : .nominal
        var updates: [MetricUpdate] = [
            .cpu(reading(cpu)), .memory(reading(memory)), .battery(reading(battery)),
            .batteryHealth(reading(.init(healthPercent: 97, cycleCount: 112))),
            .network(reading(.init(interfaces: [.init(id: "en0", name: "en0", isActive: true, isLoopback: false, rates: rates, availability: .available)], combinedRates: rates, combinedAvailability: .available))),
            .diskIO(reading(rates)), .diskCapacity(reading(.init(totalBytes: UInt64(494 * gib), availableBytes: UInt64(183 * gib)))),
            .thermalState(reading(state))
        ]
        updates.append(self == .denied ? .unavailable(.processes, status: .denied, at: now)
            : .processes(reading(.init(entries: zip(names, shares).enumerated().map {
                .init(id: .init(pid: Int32($0.offset + 100), startTime: 1), name: $0.element.0, cpuPercent: $0.element.1)
            }, byMemory: zip(names, [6.2, 2.4, 1.1, 0.6, 0.2]).enumerated().map {
                .init(id: .init(pid: Int32($0.offset + 100), startTime: 1), name: $0.element.0, cpuPercent: 0, memoryBytes: UInt64($0.element.1 * gib))
            }, deniedCount: 0, disappearedCount: 0))))
        if self == .denied { updates.append(.unavailable(.sensors, status: .denied, at: now)) } else {
            var sensors = [sensor("gpu", .gpuZone, hot ? 68 : 41), sensor("battery", .battery, 30), sensor("fan1", .fan, hot ? 3_480 : 0), sensor("fan2", .fan, hot ? 3_610 : 0)]
            if self != .missingTemperature { sensors.append(sensor("cpu", .cpuZone, cpuTemperature)) }
            updates.append(.sensors(reading(sensors)))
        }
        return .init(at: now, updates: updates)
    }

    /// Used through the day, charged in the evening, with nights and one meeting asleep.
    static func batteryRecords(days: Int, endingAt now: Date, charging: Bool = false) -> [BatteryRecord] {
        var charge = 96.0, records: [BatteryRecord] = []
        let end = Int(now.timeIntervalSince1970) / 300 * 300
        for start in stride(from: end - days * 86_400, through: end, by: 300) {
            let ago = Double(end - start) / 3_600, hour = (24 - ago.truncatingRemainder(dividingBy: 24)).truncatingRemainder(dividingBy: 24)
            let plugged = (5.5..<8).contains(hour) || (18.6..<20.4).contains(hour) || (charging && ago < 0.8)
            charge = min(100, max(9, charge + (plugged ? 3.4 : -0.52 - 0.2 * sin(Double(start) / 40_000))))
            if (9.5..<13).contains(hour) || (16..<16.8).contains(hour) { charge += plugged ? 0 : 0.6; continue }
            records.append(.init(date: Date(timeIntervalSince1970: Double(start)), charge: charge, onPower: plugged))
        }
        return records
    }

    @MainActor func model() -> SummaryModel {
        let now = MockSnapshots.referenceTime
        let snapshot = snapshot()
        let load = snapshot.cpu.value?.overallPercent ?? 10
        let cpuTemperature = self == .serious ? 97.0 : hot ? 84.0 : 47.0
        var recent = RecentHistory()
        if self != .emptyHistory {
            for step in 0...300 {
                let fraction = Double(step) / 300
                let wobble = sin(Double(step) * 0.31) * 1.6 + sin(Double(step) * 0.083) * 2.4 + cos(Double(step) * 0.97) * 0.8
                let rise = hot ? 1 / (1 + exp(-(fraction - 0.45) * 16)) : 0
                let time = SampleTime(date: now.date.addingTimeInterval(fraction * 900 - 900), uptime: now.uptime + fraction * 900 - 900)
                var values: [HistoryMetric: Double] = [.cpuLoad: min(100, max(1, hot ? 14 + rise * (load - 14) + wobble * 2.2 : load + wobble * 1.6 + (step % 97 < 5 ? 24 : 0)))]
                values[.cpuSystem] = (values[.cpuLoad] ?? 0) * (0.18 + 0.05 * sin(Double(step) * 0.2))
                let burst = exp(-pow((fraction - 0.62) / 0.09, 2)) + 0.5 * exp(-pow((fraction - 0.2) / 0.03, 2))
                values[.networkReceive] = 40_000 + (hot ? max(burst, rise) : burst) * 38_000_000 * (0.9 + 0.1 * sin(Double(step))) + abs(wobble) * 60_000
                values[.networkTransmit] = 12_000 + (hot ? rise * 12_000_000 : burst * 900_000) + (step % 41 < 3 ? 420_000 : 0)
                values[.diskRead] = 120_000 + abs(wobble) * 900_000 + (step % 67 < 9 ? 14_000_000 : 0)
                values[.diskWrite] = 90_000 + abs(wobble) * 500_000 + (step % 83 < 6 ? 6_000_000 : 0)
                if self != .missingTemperature, self != .denied {
                    values[.cpuTemperature] = hot ? 49 + rise * (cpuTemperature - 49) + wobble * (1 - fraction * 0.8) : cpuTemperature + wobble * (1 - fraction) * 1.3
                }
                recent.append(.init(time: time, values: values))
            }
        }
        return SummaryModel(snapshot: snapshot, recent: recent, explanation: explanation,
                            activeIncidents: self == .serious ? ["Serious thermal pressure for 2 minutes"] : [], unit: .celsius,
                            batteryHistory: self == .emptyHistory ? nil : .init(range: .day, records: Self.batteryRecords(days: 1, endingAt: now.date, charging: self == .charging), now: now.date), at: now.uptime)
    }
}

@main @MainActor struct ThermGallery {
    static func main() async throws {
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/gallery")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        // Mock process numbers belong to other things on this Mac, so icons come from the mock names.
        let apps = [100: "/Applications/Xcode.app", 101: "/Applications/Safari.app", 103: "/Applications/Spotify.app", 104: "/System/Applications/Utilities/Terminal.app"]
        AppIcons.shared.bundle = { apps[Int($0)].flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } }
        if CommandLine.arguments.contains("--icon") { return try AppIcon.write(to: output) }
        if CommandLine.arguments.contains("--windows") { return try await WindowGallery.render(to: output) }
        var pictures: [(String, SummaryModel, SummaryCard?)] = Situation.allCases.map { ($0.rawValue, $0.model(), nil) }
        pictures += SummaryCard.allCases.filter { $0 != .apps }.map { ("open-\($0.rawValue)", Situation.normal.model(), $0) }
        for (name, model, card) in pictures {
            for dark in [false, true] {
                try await render(SummaryView(model: model, open: .constant(card)), dark: dark).write(to: output.appending(path: "panel-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        print("Rendered \(pictures.count * 2) images to \(output.path)")
    }

    static func render(_ view: some View, dark: Bool, size fixed: NSSize? = nil, settle: Double = 0.05) async throws -> Data {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        NSApp.appearance = appearance
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: .init(origin: .init(x: -9_000, y: -9_000), size: fixed ?? host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Suspending lets SwiftUI tasks inside the view finish.
        try await Task.sleep(for: .seconds(settle))
        window.setContentSize(fixed ?? host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let size = host.bounds.size
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw CocoaError(.fileWriteUnknown) }
        image.size = size
        host.cacheDisplay(in: host.bounds, to: image)
        guard let data = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        window.close()
        return data
    }
}
