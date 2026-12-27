import AppKit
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
        if only == nil { try await cost("closed", limit: 2) }
        if only != "details" {
            controller.showSummary()
            try await wait(3)
            try await cost("panel open", limit: 5, surfaces: [.summary])
            controller.model.openCard = .cpu
            try await cost("panel with a graph open", limit: 5, surfaces: [.summary])
            controller.popover.performClose(nil)
        }
        if only != "panel" {
            controller.openDetails(.cpu)
            // Above other windows, because a covered one drops to the slower rate and would look cheaper than it is.
            controller.windows[.details]?.level = .floating
            try await wait(3)
            try await cost("details open", limit: 5, surfaces: [.details])
            controller.windows[.details]?.close()
        }
        try await wait(3)
        if only == nil { try await cost("closed again", limit: 2) }
    }

    private func cost(_ state: String, limit: Double, surfaces: Set<AppModel.Surface> = []) async throws {
        let start = Date(), before = Self.cpuSeconds(), work = Self.instructions()
        try await wait(60)
        check(controller.model.surfaces == surfaces, "\(state): nothing else was open")
        let percent = (Self.cpuSeconds() - before) / Date().timeIntervalSince(start) * 100
        // Time per instruction depends on which cores macOS picks and how fast they run. The count does not.
        let millions = Double(Self.instructions() - work) / Date().timeIntervalSince(start) / 1_000_000
        let (resident, footprint) = Self.memory()
        check(percent < limit && resident > 0 && resident < 150,
              "\(state): \(String(format: "%.2f", percent))% of one core, \(Int(millions)) million instructions a second, \(Int(resident)) MB resident, \(Int(footprint)) MB footprint")
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func instructions() -> UInt64 {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info.ri_instructions : 0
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
