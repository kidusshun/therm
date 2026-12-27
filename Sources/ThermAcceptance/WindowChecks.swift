import AppKit
import SwiftUI
@testable import ThermMonitoring
@testable import ThermUI

extension ThermAcceptance {
    func checkWindows() async throws {
        let model = controller.model
        controller.openDetails(.sensors)
        try await wait(2)
        let details = controller.windows[.details]
        check(details?.isVisible == true && model.surfaces == [.details], "details open and sampling speeds up")
        controller.details.range = .quarterHour
        for section in DetailSection.allCases {
            controller.details.section = section
            try await wait(0.8)
            try capture(details, "live-details-\(section.rawValue)")
        }
        controller.details.section = .cpu
        try await wait(0.8)
        if let peak = controller.details.charts[HistoryMetric.cpuLoad.key]?.peak {
            await controller.details.investigate(HistoryMetric.cpuLoad.key, at: peak.date)
            check(controller.details.pin?.moment?.apps.isEmpty == false, "a recorded peak leads to the apps busy then")
        } else { check(false, "the CPU chart has a peak") }

        controller.showSettings()
        try await wait(1.5)
        let settings = controller.windows[.settings]
        check(settings?.isVisible == true, "settings open")
        for pane in SettingsPane.allCases {
            controller.settingsRoute.pane = pane
            try await wait(0.8)
            try capture(settings, "live-settings-\(pane.rawValue)")
        }
        settings?.close()
        details?.close()
        try await wait(1)
        check(controller.windows.isEmpty && !model.visible, "closing the windows returns to the slower rate")
    }

    // MARK: Cost

    /// CPU as a share of one core over a minute in each state. The first half minute is left out as launch work.
    /// `--only=panel` or `--only=details` measures one state.
    func measure() async throws {
        let only = CommandLine.arguments.first { $0.hasPrefix("--only=") }?.dropFirst(7)
        try await wait(26)
        if only == nil || only == "closed" { try await cost("closed", limit: 0.5) }
        if only == "closed" { return }
        if only != "details" {
            controller.popover.behavior = .applicationDefined
            controller.showSummary()
            try await wait(3)
            try await cost("panel open", limit: 2.5, surfaces: [.summary])
            controller.model.openCard = .cpu
            try await cost("panel with a graph open", limit: 2.5, surfaces: [.summary])
            controller.popover.performClose(nil)
        }
        if only != "panel" {
            controller.openDetails(.cpu)
            // Above other windows, because a covered one drops to the slower rate and would look cheaper than it is.
            controller.windows[.details]?.level = .floating
            try await wait(3)
            try await cost("details open", limit: 2.5, surfaces: [.details])
            controller.windows[.details]?.close()
        }
        try await wait(3)
        if only == nil { try await cost("closed again", limit: 0.5) }
    }

    private func cost(_ state: String, limit: Double, surfaces: Set<AppModel.Surface> = []) async throws {
        let start = Date(), before = Self.cpuSeconds(), first = Self.usage()
        try await wait(60)
        check(controller.model.surfaces == surfaces, "\(state): nothing else was open\(controller.model.surfaces == surfaces ? "" : ", but \(controller.model.surfaces)")")
        let percent = (Self.cpuSeconds() - before) / Date().timeIntervalSince(start) * 100
        // Time per instruction depends on which cores macOS picks and how fast they run. The count does not.
        let last = Self.usage(), seconds = Date().timeIntervalSince(start)
        let millions = Double(last.ri_instructions - first.ri_instructions) / seconds / 1_000_000
        let wakeups = Double(last.ri_interrupt_wkups - first.ri_interrupt_wkups) / seconds
        let written = Double(last.ri_diskio_byteswritten - first.ri_diskio_byteswritten) / seconds * 60 / 1_024
        let (resident, footprint) = Self.memory()
        check(percent < limit && resident > 0 && resident < 150,
              "\(state): \(String(format: "%.2f", percent))% of one core, \(String(format: "%.1f", millions)) million instructions and \(String(format: "%.1f", wakeups)) wakeups a second, \(Int(written)) KB written a minute, \(Int(resident)) MB resident, \(Int(footprint)) MB footprint")
    }

    /// `--providers`: what each reading costs, to find what is worth making cheaper.
    func measureProviders() async throws {
        var total = 0.0
        for provider in NativeProviders.make() {
            _ = try? await provider.read(at: .now)
            let before = Self.instructions(), start = Self.cpuSeconds()
            for _ in 0..<20 { _ = try? await provider.read(at: .now) }
            let work = Double(Self.instructions() - before) / 20_000
            total += work
            print("\(provider.id.rawValue): \(Int(work)) thousand instructions, \(String(format: "%.2f", (Self.cpuSeconds() - start) * 50)) ms")
        }
        print("one round: \(Int(total)) thousand instructions")
    }

    /// `--redraws`: the same made-up updates every time, so two builds can be compared while the Mac is in use.
    func measureRedraws() async throws {
        let model = controller.model
        func feed(_ step: Int, changing: Bool) {
            let time = SampleTime(date: Date(), uptime: ProcessInfo.processInfo.systemUptime + Double(step) * 2)
            let base = MockSnapshots.make(.idle, at: time), wave = changing ? Double(step * 7 % 23) : 0
            let gib = 1_073_741_824.0
            let shift = changing ? step * 3 : 0
            let cores = (0..<12).map { core -> Double in Double((core * 5 + shift) % 40) }
            let rates = ByteRates(readBytesPerSecond: 40_000 + wave * 9_000, writeBytesPerSecond: 9_000 + wave * 2_000)
            let sensors = (base.sensors.value ?? []).map { sensor in
                SensorReading(id: sensor.id, label: sensor.label, location: sensor.location, locationConfidence: "mock", unit: sensor.unit, useForDefaultCPU: sensor.useForDefaultCPU,
                              measurement: .init((sensor.measurement.value ?? 0) + wave / 4, at: time, source: .mock, maximumAge: 60))
            }
            let updates: [MetricUpdate] = [
                .cpu(.init(.init(overallPercent: 8 + wave, perCorePercent: cores, systemPercent: 2 + wave / 5, userPercent: 6 + wave * 0.8, idlePercent: 92 - wave, loadAverages: [2, 2, 2],
                                 uptimeSeconds: 9_000), at: time, source: .mock, maximumAge: 60)),
                .processes(.init(.init(entries: (0..<5).map { .init(id: .init(pid: Int32($0 + 1), startTime: 1), name: "Example \($0)", cpuPercent: 30 - Double($0) * 5 + (step % 3 == 0 ? wave / 4 : 0)) },
                                       byMemory: [], deniedCount: 0, disappearedCount: 0), at: time, source: .mock, maximumAge: 90)),
                .network(.init(.init(interfaces: [], combinedRates: rates, combinedAvailability: .available), at: time, source: .mock, maximumAge: 60)),
                .diskIO(.init(rates, at: time, source: .mock, maximumAge: 60)),
                .diskCapacity(.init(.init(totalBytes: UInt64(494 * gib), availableBytes: UInt64(183 * gib)), at: time, source: .mock, maximumAge: 180)),
                .sensors(.init(sensors, at: time, source: .mock, maximumAge: 60)), base[.memory], base[.battery], base[.batteryHealth], base[.thermalState]
            ]
            model.apply(.init(at: time, updates: updates), at: time)
        }
        // `--slow` spaces the updates as the app does.
        let pause = CommandLine.arguments.contains("--slow") ? 1.0 : 0.05
        func run(_ name: String, _ steps: Range<Int>, changing: Bool = true) async throws {
            for step in steps.prefix(10) { feed(step, changing: changing); try await wait(0.05) }
            let before = Self.usage().ri_instructions, count = steps.count - 10
            for step in steps.dropFirst(10) { feed(step, changing: changing); try await wait(pause) }
            print("\(name): \(String(format: "%.1f", Double(Self.usage().ri_instructions - before) / Double(count) / 1_000_000)) million instructions per update")
        }
        func show(_ view: some View) -> NSWindow {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.level = .floating
            window.setFrameOrigin(.init(x: 40, y: 40))
            window.orderFrontRegardless()
            return window
        }
        try await run("no window", 0..<60)
        model.surfaces = [.summary]
        let panel = show(SummaryPanel(model: model, actions: .init(), room: 1_000) { _ in })
        try await wait(1)
        try await run("panel, nothing new", 100..<160, changing: false)
        try await run("panel", 200..<260)
        if pause == 1 {
            // Without any window or update: what the time itself costs while a window is up.
            let before = Self.usage().ri_instructions
            try await wait(40)
            print("panel, left alone: \(String(format: "%.1f", Double(Self.usage().ri_instructions - before) / 40_000_000)) million instructions a second")
            return
        }
        for (index, card) in SummaryCard.allCases.enumerated() where card != .apps {
            model.openCard = card
            try await wait(0.3)
            try await run("panel, \(card.rawValue) open", (index * 100 + 300)..<(index * 100 + 360))
        }
        try capture(panel, "redraws-panel")
        panel.close()
        model.surfaces = [.details]
        for section in [DetailSection.cpu, .sensors, .battery] {
            controller.details.section = section
            let window = show(DetailsView(details: controller.details) {})
            window.setContentSize(.init(width: 940, height: 680))
            try await wait(1)
            try await run("details, \(section.rawValue)", 2_000..<2_060)
            window.close()
        }
        model.surfaces = []
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func instructions() -> UInt64 { usage().ri_instructions }

    private static func usage() -> rusage_info_v4 {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return info
    }

    private static func memory() -> (resident: Double, footprint: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.resident_size) / 1_048_576, Double(info.phys_footprint) / 1_048_576)
    }
}
