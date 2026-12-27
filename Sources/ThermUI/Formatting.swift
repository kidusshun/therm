import Foundation
import ThermMonitoring

public enum Format {
    public static let missing = "—"

    public static func temperature(_ celsius: Double?, unit: TemperatureUnit) -> String {
        guard let celsius, celsius.isFinite else { return missing }
        return "\(Int(display(celsius, unit: unit).rounded()))°"
    }

    /// Converts for charts and axis labels.
    public static func display(_ celsius: Double, unit: TemperatureUnit) -> Double {
        unit.usesFahrenheit ? celsius * 9 / 5 + 32 : celsius
    }

    public static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return missing }
        return "\(Int(value.rounded()))%"
    }

    public static func bytes(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return missing }
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var amount = value, index = 0
        while amount >= 1024, index < units.count - 1 { amount /= 1024; index += 1 }
        let digits = index == 0 || amount >= 100 ? 0 : 1
        return "\(amount.formatted(.number.precision(.fractionLength(0...digits)))) \(units[index])"
    }

    public static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return missing }
        return value < 1024 ? "0 KB/s" : bytes(value) + "/s"
    }

    public static func watts(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(value < 100 ? 1 : 0)))) W"
    }

    public static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return missing }
        let minutes = Int(seconds / 60)
        if minutes >= 2_880 { return "\(minutes / 1440) days" }
        return minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
    }

    /// Round clock times inside a span, for chart axes: 8:15 and 8:30 rather than 8:16 and 8:31.
    static func clockMarks(_ span: ClosedRange<Date>, every seconds: TimeInterval, calendar: Calendar = .current) -> [Date] {
        let midnight = calendar.startOfDay(for: span.lowerBound)
        let first = (span.lowerBound.timeIntervalSince(midnight) / seconds).rounded(.up)
        return stride(from: midnight.addingTimeInterval(first * seconds), through: span.upperBound, by: seconds).map(\.self)
    }

    /// For joining a sentence onto another. Only the first letter changes, so “Mac” keeps its capital.
    static func midSentence(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    public static func note(_ status: MetricAvailability) -> String? {
        switch status {
        case .available: nil
        case .missing: "Waiting for a reading"
        case .unsupported: "Not supported on this Mac"
        case .denied: "Access denied"
        case .failed: "Couldn’t be read"
        case .stale: "Out of date"
        }
    }

    public static func thermalState(_ state: ThermalState?) -> String {
        switch state {
        case .nominal: "Normal"
        case .fair: "Slightly raised"
        case .serious: "Serious"
        case .critical: "Critical"
        case .unknown, nil: "Unknown"
        }
    }
}
