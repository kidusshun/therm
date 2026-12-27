import AppKit
import SwiftUI
import ThermMonitoring
@testable import ThermUI

/// The details, settings and welcome windows, filled with a made-up day.
@MainActor enum WindowGallery {
    static let suite = "com.kidusshun.Therm.gallery"

    static func render(to output: URL) async throws {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = output.appending(path: "gallery-history.sqlite")
        try? FileManager.default.removeItem(at: file)

        let app = AppModel(defaults: defaults, historyURL: file)
        app.preferences.temperatureUnit = .celsius
        app.surfaces = [.details]
        try await app.history.store.open()
        let now = Date()
        // Older charge readings outlive the other series, exactly as they do in the app.
        try await app.history.store.write(Situation.batteryRecords(days: 30, endingAt: now).map { record in
            var bucket = HistoryBucket(start: Int(record.date.timeIntervalSince1970))
            bucket.series["batteryCharge"] = .init(record.charge)
            bucket.onPower = record.onPower
            return bucket
        }, now: now)
        try await app.history.store.write(day(endingAt: now), now: now)
        let started = SampleTime(date: now.addingTimeInterval(-5_400), uptime: 0)
        let incident = Incident(id: UUID(), ruleID: .highCPU, startedAt: started, recoveredAt: .init(date: started.date.addingTimeInterval(760), uptime: 0), peakValue: 94,
                                processes: zip(["Xcode", "Safari", "WindowServer"], [612.0, 88, 41]).map { .init(id: .init(pid: 1, startTime: 1), name: $0.0, cpuPercent: $0.1) })
        try await app.history.store.save(incident)
        await app.openHistory()
        app.apply(Situation.normal.snapshot(at: .now))
        _ = app.summary?.processes.map(AppIcons.shared.icon)

        let details = DetailsModel(app: app)
        for section in DetailSection.allCases {
            details.section = section
            details.range = .sixHours
            await details.load()
            try await save(DetailsView(details: details) {}, .init(width: 940, height: 860), "details-\(section.rawValue)", output)
        }
        details.section = .battery
        for range in [BatteryRange.week, .month] {
            details.batteryRange = range
            await details.load()
            try await save(DetailsView(details: details) {}, .init(width: 940, height: 860), "details-battery-\(range)", output)
        }
        await details.show(app.incidents[0])
        await details.load()
        try await save(DetailsView(details: details) {}, .init(width: 940, height: 860), "details-pinned", output)
        for style in InterfaceStyle.allCases {
            app.style = style
            try await save(DetailsView(details: details) {}, .init(width: 900, height: 640), "details-style-\(style.rawValue)", output, dark: [style == .console || style == .dial])
        }
        app.style = .quiet
        let route = SettingsRoute()
        for pane in SettingsPane.allCases {
            route.pane = pane
            try await save(SettingsView(app: app, route: route), .init(width: 820, height: pane == .style ? 1_500 : 720), "settings-\(pane.rawValue)", output)
        }
        try await save(WelcomeView(app: app) {}, nil, "welcome", output)
        await app.history.store.close()
        print("Rendered the windows to \(output.path)")
    }

    private static func save(_ view: some View, _ size: NSSize?, _ name: String, _ output: URL, dark: [Bool] = [false, true]) async throws {
        for dark in dark {
            try await ThermGallery.render(view, dark: dark, size: size, settle: 0.6).write(to: output.appending(path: "\(name)-\(dark ? "dark" : "light").png"))
        }
    }

    /// A quiet day with two busy stretches and one hour asleep.
    private static func day(endingAt now: Date) -> [HistoryBucket] {
        let end = Int(now.timeIntervalSince1970) / 10 * 10
        return stride(from: end - 86_000, to: end, by: 10).compactMap { start in
            let ago = Double(end - start)
            if (14_000...17_600).contains(ago) { return nil }
            func hump(_ centre: Double, _ width: Double) -> Double { exp(-pow((ago - centre) / width, 2)) }
            let busy = max(hump(5_000, 500), 0.8 * hump(52_000, 2_500))
            let wobble = sin(Double(start) * 0.013) + 0.6 * sin(Double(start) * 0.0031) + 0.4 * cos(Double(start) * 0.071)
            var bucket = HistoryBucket(start: start)
            func set(_ key: String, _ value: Double, _ spread: Double) {
                bucket.series[key] = .init(max(0, value - spread))
                bucket.series[key]?.add(value)
                bucket.series[key]?.add(value + spread)
            }
            set("cpuLoad", min(97, 14 + busy * 74 + wobble * 4), 3); set("cpuTemperature", 46 + busy * 44 + wobble * 2, 1)
            set("gpuTemperature", 41 + busy * 21 + wobble, 1); set("batteryTemperature", 30 + busy * 4, 0); set("memoryUsed", 58 + busy * 20 + wobble, 0)
            set("cpuSystem", min(20, 4 + busy * 10 + wobble), 0); set("diskFree", 183 * 1_073_741_824, 0)
            for key in ["networkReceive", "networkTransmit", "diskRead", "diskWrite"] { set(key, 40_000 + busy * 9_000_000 + max(0, wobble) * 900_000, 20_000) }
            set("sensor:cpu", 46 + busy * 44, 1); set("sensor:gpu", 41 + busy * 21, 1); set("sensor:battery", 30 + busy * 4, 0); set("sensor:fan1", busy * 3_500, 0); set("sensor:fan2", busy * 3_600, 0)
            bucket.thermalState = busy > 0.7 ? .fair : .nominal
            bucket.processes = [("Xcode", 40 + busy * 560), ("Safari", 12 + busy * 80), ("WindowServer", 9 + busy * 30), ("Spotify", 3), ("Terminal", 1)]
                .map { .init(id: .init(pid: 1, startTime: 1), name: $0.0, cpuPercent: $0.1) }
            return bucket
        }
    }
}
