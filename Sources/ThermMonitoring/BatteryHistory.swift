import Foundation

/// Battery charge changes slowly and says most over days, so it is kept longer than other readings and more coarsely.
public enum BatteryRange: Int, CaseIterable, Identifiable, Sendable {
    case day = 86_400, week = 604_800, month = 2_592_000
    public var id: Int { rawValue }
    public var seconds: TimeInterval { TimeInterval(rawValue) }
    /// Seconds covered by one bar: 72, 84 or 90 bars.
    public var slot: Int {
        switch self {
        case .day: 1_200
        case .week: 7_200
        case .month: 28_800
        }
    }
}

/// Five minutes of battery. `onPower` is nil when the source was unknown.
public struct BatteryRecord: Equatable, Sendable {
    public static let length = 300
    public let date: Date
    public let charge: Double
    public let onPower: Bool?
    public init(date: Date, charge: Double, onPower: Bool?) { self.date = date; self.charge = charge; self.onPower = onPower }
}

/// A stretch of battery records, shaped for drawing.
public struct BatteryHistory: Equatable, Sendable {
    public struct Slot: Equatable, Identifiable, Sendable {
        public let id: Int
        public let start: Date
        /// Nil where nothing was recorded, such as during sleep.
        public let charge: Double?
        public let onPower: Bool?
    }

    public let range: BatteryRange
    public let slots: [Slot]
    /// When the Mac was connected to power.
    public let connected: [ClosedRange<Date>]
    /// The newest record on power, if the Mac runs on battery now.
    public let lastOnPower: BatteryRecord?
    public let secondsOnBattery: TimeInterval
    /// Percentage points used while on battery. Over several days this can pass 100.
    public let used: Double
    public var isEmpty: Bool { slots.allSatisfy { $0.charge == nil } }
    public var domain: ClosedRange<Date> { slots[0].start...slots[slots.count - 1].start.addingTimeInterval(Double(range.slot)) }

    /// `records` must be in time order.
    public init(range: BatteryRange, records all: [BatteryRecord], now: Date) {
        self.range = range
        let slot = range.slot, count = range.rawValue / slot
        let first = Int(now.timeIntervalSince1970) / slot - count + 1
        let records = all.filter { Int($0.date.timeIntervalSince1970) / slot >= first && $0.date <= now }
        let groups = Dictionary(grouping: records) { Int($0.date.timeIntervalSince1970) / slot }
        slots = (first..<first + count).map { index in
            let group = groups[index] ?? []
            let known = group.compactMap(\.onPower)
            return Slot(id: index, start: Date(timeIntervalSince1970: Double(index * slot)),
                        charge: group.isEmpty ? nil : group.map(\.charge).reduce(0, +) / Double(group.count),
                        onPower: known.isEmpty ? nil : known.count { $0 } * 2 >= known.count)
        }

        var stretches: [ClosedRange<Date>] = []
        var onBattery = 0.0, used = 0.0
        for (index, record) in records.enumerated() {
            let end = record.date.addingTimeInterval(Double(BatteryRecord.length))
            // A record or two can be missing without meaning the cable was pulled.
            let previous = index > 0 && record.date.timeIntervalSince(records[index - 1].date) <= Double(BatteryRecord.length) * 3 ? records[index - 1] : nil
            if record.onPower == true {
                if previous?.onPower == true, let last = stretches.last { stretches[stretches.count - 1] = last.lowerBound...end } else { stretches.append(record.date...end) }
            } else if record.onPower == false {
                onBattery += Double(BatteryRecord.length)
                if index > 0, records[index - 1].onPower != nil { used += max(0, records[index - 1].charge - record.charge) }
            }
        }
        connected = stretches
        secondsOnBattery = onBattery
        self.used = used
        lastOnPower = records.last?.onPower == false ? records.last { $0.onPower == true } : nil
    }

    /// Older versions stored the charge but not the power source. Only charging raises it and only use lowers it; a level stretch keeps the last answer.
    static func inferPower(_ charges: [(bucket: Int64, charge: Double)]) -> [Bool?] {
        var answer: Bool?
        var reference = charges.first?.charge
        return charges.map { item in
            if let level = reference, abs(item.charge - level) >= 0.5 { answer = item.charge > level; reference = item.charge }
            return answer
        }
    }
}
