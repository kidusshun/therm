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
    func measure() async throws {
        try await wait(26)
        try await cost("closed", limit: 2)
        controller.showSummary()
        try await wait(3)
        try await cost("panel open", limit: 5)
        controller.popover.performClose(nil)
        controller.openDetails(.cpu)
        try await wait(3)
        try await cost("details open", limit: 5)
        controller.windows[.details]?.close()
        try await wait(3)
        try await cost("closed again", limit: 2)
    }

    private func cost(_ state: String, limit: Double) async throws {
        let start = Date(), before = Self.cpuSeconds()
        try await wait(60)
        let percent = (Self.cpuSeconds() - before) / Date().timeIntervalSince(start) * 100
        let (resident, footprint) = Self.memory()
        check(percent < limit && resident > 0 && resident < 150,
              "\(state): \(String(format: "%.2f", percent))% of one core, \(Int(resident)) MB resident, \(Int(footprint)) MB footprint")
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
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
