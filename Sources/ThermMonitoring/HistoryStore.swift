import Foundation
import SQLite3

/// Ten seconds of one series.
public struct HistoryAggregate: Equatable, Sendable {
    public private(set) var minimum: Double, maximum: Double
    private var total: Double, count: Int
    public var average: Double { total / Double(count) }
    public init(_ value: Double) { minimum = value; maximum = value; total = value; count = 1 }
    init(low: Double, average: Double, high: Double) { minimum = low; maximum = high; total = average; count = 1 }
    /// Two parts of the same ten seconds, from before and after a relaunch or clock change. Keeps the true extremes.
    func joined(_ other: Self) -> Self { .init(low: min(minimum, other.minimum), average: (average + other.average) / 2, high: max(maximum, other.maximum)) }
    public mutating func add(_ value: Double) {
        minimum = min(minimum, value); maximum = max(maximum, value); total += value; count += 1
    }
}

/// Everything stored for one ten-second bucket. App names and CPU shares only; never paths, arguments or destinations.
public struct HistoryBucket: Equatable, Sendable {
    public static let length = 10
    public let start: Int
    public var series: [String: HistoryAggregate] = [:]
    public var thermalState: ThermalState?
    /// Nil when the power source is unknown.
    public var onPower: Bool?
    public var processes: [ProcessUsage] = []
    public init(start: Int) { self.start = start }
}

public struct HistoryPoint: Equatable, Sendable, Identifiable {
    public let date: Date
    public let minimum, average, maximum: Double
    public var id: Date { date }
}

public struct HistoryPeak: Equatable, Sendable { public let date: Date; public let value: Double }

/// What was recorded around one moment.
public struct HistoryMoment: Equatable, Sendable {
    public struct App: Equatable, Sendable, Identifiable { public let id: Int; public let name: String; public let cpuPercent: Double }
    public let date: Date
    public let thermalState: ThermalState?
    public let apps: [App]
    public init(date: Date, thermalState: ThermalState?, apps: [App]) { self.date = date; self.thermalState = thermalState; self.apps = apps }
}

public enum HistoryRange: Int, CaseIterable, Identifiable, Sendable {
    case quarterHour = 900, hour = 3_600, sixHours = 21_600, day = 86_400
    public var id: Int { rawValue }
    public var seconds: TimeInterval { TimeInterval(rawValue) }
    /// At most 360 points for any range.
    public var step: Int { max(HistoryBucket.length, rawValue / 360 / HistoryBucket.length * HistoryBucket.length) }
}

public extension HistoryMetric { var key: String { rawValue } }
public extension SensorReading { var historyKey: String { "sensor:\(id)" } }

public extension HistoryBucket { var date: Date { Date(timeIntervalSince1970: Double(start)) } }

public extension [HistoryBucket] {
    /// One point per step, keeping the true extremes.
    func points(_ key: String, step: Int) -> [HistoryPoint] {
        var points: [HistoryPoint] = [], group: [HistoryAggregate] = [], start: Int?
        func finish() {
            guard let start, let first = group.first else { return }
            points.append(.init(date: Date(timeIntervalSince1970: Double(start)), minimum: group.reduce(first.minimum) { Swift.min($0, $1.minimum) },
                                average: group.reduce(0) { $0 + $1.average } / Double(group.count), maximum: group.reduce(first.maximum) { Swift.max($0, $1.maximum) }))
        }
        for bucket in self {
            guard let value = bucket.series[key] else { continue }
            let place = bucket.start / step * step
            if place != start { finish(); group = []; start = place }
            group.append(value)
        }
        finish()
        return points
    }

    /// The newest of the highest readings.
    func peak(_ key: String) -> HistoryPeak? {
        var peak: HistoryPeak?
        for bucket in self { if let high = bucket.series[key]?.maximum, high >= peak?.value ?? -.infinity { peak = .init(date: bucket.date, value: high) } }
        return peak
    }
}

/// Folds snapshots into ten-second buckets. A bucket with no readings is never created, so sleep stays a gap.
public struct HistoryAggregator: Sendable {
    private var current: HistoryBucket?
    public init() {}

    /// Returns the previous bucket once a new one begins.
    public mutating func add(_ snapshot: MetricSnapshot, at time: SampleTime) -> HistoryBucket? {
        let start = Int(time.date.timeIntervalSince1970) / HistoryBucket.length * HistoryBucket.length
        var finished: HistoryBucket?
        if let current, current.start != start { finished = current; self.current = nil }
        var bucket = current ?? HistoryBucket(start: start)
        var values = Dictionary(uniqueKeysWithValues: snapshot.numericValues(at: time.uptime).map { ($0.key.key, $0.value) })
        for sensor in snapshot.sensors.currentValue(at: time.uptime) ?? [] { values[sensor.historyKey] = sensor.measurement.currentValue(at: time.uptime) }
        for (key, value) in values where value.isFinite {
            if bucket.series[key] == nil { bucket.series[key] = .init(value) } else { bucket.series[key]?.add(value) }
        }
        if let state = snapshot.thermalState.currentValue(at: time.uptime) { bucket.thermalState = state }
        switch snapshot.battery.currentValue(at: time.uptime)?.powerSource {
        case .external: bucket.onPower = true
        case .battery: bucket.onPower = false
        case .unknown, nil: break
        }
        if let entries = snapshot.processes.currentValue(at: time.uptime)?.entries { bucket.processes = Array(entries.prefix(5)) }
        current = bucket.series.isEmpty && bucket.thermalState == nil ? nil : bucket
        return finished
    }

    public mutating func finish() -> HistoryBucket? { defer { current = nil }; return current }
}

public enum HistoryError: Error, Equatable, Sendable {
    case damaged, newerVersion, unavailable(String)
}

/// The only owner of the database file. Never touched from the main actor.
public actor HistoryStore {
    public static let retention: TimeInterval = 86_400
    /// Charge and power source only.
    public static let batteryRetention = BatteryRange.month.seconds
    public static let sizeLimit = 50 * 1_048_576
    static let schemaVersion = 3

    private final class Connection {
        let handle: OpaquePointer
        init(_ handle: OpaquePointer) { self.handle = handle }
        deinit { sqlite3_close_v2(handle) }
    }

    private let url: URL
    private let pageLimit: Int
    private var connection: Connection?
    /// Buckets of the block still filling. Readers see them too. Up to five minutes are lost if the Mac loses power.
    private var pending: [HistoryBucket] = []
    /// Fifteen minutes, for when the file can't be written.
    private static let pendingLimit = 90
    public private(set) var problem: HistoryError?

    /// `sizeLimit` covers the database and its rollback journal, which can briefly hold copies of changed pages.
    public init(url: URL, sizeLimit: Int = HistoryStore.sizeLimit) {
        self.url = url
        pageLimit = max(64, sizeLimit * 8 / 10 / 4_096)
    }

    public static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "Therm/history.sqlite")
    }

    // MARK: Opening

    public func open() throws {
        guard connection == nil else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var handle: OpaquePointer?
            let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
            guard let handle else { throw HistoryError.unavailable("SQLite could not start") }
            let connection = Connection(handle)
            guard result == SQLITE_OK else { throw Self.error(handle) }
            self.connection = connection
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            sqlite3_busy_timeout(handle, 2_000)
            try prepareSchema()
            problem = nil
        } catch let error as HistoryError {
            connection = nil
            problem = error
            throw error
        } catch {
            problem = .unavailable(error.localizedDescription)
            throw problem!
        }
    }

    private func prepareSchema() throws {
        guard try scalar("PRAGMA quick_check(1)") as? String == "ok" else { throw HistoryError.damaged }
        let version = Int(try scalar("PRAGMA user_version") as? Int64 ?? 0)
        guard version <= Self.schemaVersion else { throw HistoryError.newerVersion }
        try execute("PRAGMA page_size=4096; PRAGMA auto_vacuum=INCREMENTAL; PRAGMA journal_mode=TRUNCATE; PRAGMA synchronous=NORMAL; PRAGMA secure_delete=ON; PRAGMA max_page_count=\(pageLimit)")
        if version < 3 {
            try transaction {
                try execute("""
                CREATE TABLE IF NOT EXISTS incidents (id TEXT PRIMARY KEY, rule TEXT NOT NULL, started REAL NOT NULL, recovered REAL, peak REAL, apps TEXT NOT NULL);
                CREATE TABLE IF NOT EXISTS battery (bucket INTEGER PRIMARY KEY, charge REAL NOT NULL, external INTEGER);
                CREATE TABLE blocks (start INTEGER PRIMARY KEY, data BLOB NOT NULL);
                """)
                if version > 0 { try convertRows(from: version) }
                try execute("PRAGMA user_version=3")
            }
            try execute("PRAGMA incremental_vacuum")
        }
    }

    /// Versions 1 and 2 kept a row for every reading.
    private func convertRows(from version: Int) throws {
        var buckets: [Int: HistoryBucket] = [:]
        try query("SELECT bucket, key, low, mean, high FROM samples JOIN series ON series.id = samples.series") {
            let start = Int(sqlite3_column_int64($0, 0))
            buckets[start, default: .init(start: start)].series[Self.text($0, 1)] =
                .init(low: sqlite3_column_double($0, 2), average: sqlite3_column_double($0, 3), high: sqlite3_column_double($0, 4))
        }
        try query("SELECT bucket, thermal FROM states") { buckets[Int(sqlite3_column_int64($0, 0))]?.thermalState = ThermalState(rawValue: Self.text($0, 1)) }
        try query("SELECT bucket, name, cpu FROM apps ORDER BY bucket, rank") {
            buckets[Int(sqlite3_column_int64($0, 0))]?.processes.append(.init(id: .init(pid: 0, startTime: 0), name: Self.text($0, 1), cpuPercent: sqlite3_column_double($0, 2)))
        }
        let ordered = buckets.values.sorted { $0.start < $1.start }
        for (start, group) in Self.grouped(ordered) { try insert(group, in: start) }
        if version < 2 {
            // The first version kept no power source, so it is judged from the charge rising or falling.
            let charges = Self.grouped(ordered).compactMap { start, group -> (bucket: Int64, charge: Double)? in
                let values = group.compactMap { $0.series[HistoryMetric.batteryCharge.key]?.average }
                return values.isEmpty ? nil : (Int64(start), values.reduce(0, +) / Double(values.count))
            }
            for (item, onPower) in zip(charges, BatteryHistory.inferPower(charges)) { try insertBattery(item.bucket, item.charge, onPower) }
        }
        try execute("DROP TABLE samples; DROP TABLE series; DROP TABLE states; DROP TABLE apps")
    }

    private static func grouped(_ buckets: [HistoryBucket]) -> [(start: Int, buckets: [HistoryBucket])] {
        Dictionary(grouping: buckets) { HistoryBlock.start(of: $0.start) }.map { ($0.key, $0.value) }.sorted { $0.start < $1.start }
    }

    private func insertBattery(_ bucket: Int64, _ charge: Double, _ onPower: Bool?) throws {
        try run("INSERT OR REPLACE INTO battery VALUES (?, ?, ?)", [bucket, charge, onPower.map { Int64($0 ? 1 : 0) }])
    }

    /// Replaces a damaged or unreadable file. Called only when the user asks for it.
    public func rebuild() throws {
        connection = nil
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let path = url.path + suffix
            if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
        }
        try open()
    }

    public func close() { try? flush(now: pending.last?.date ?? Date()); connection = nil }

    /// Removes every measurement and incident. Preferences live elsewhere and are untouched.
    public func clear() throws {
        pending = []
        guard connection != nil else { return try rebuild() }
        try transaction { for table in ["blocks", "incidents", "battery"] { try execute("DELETE FROM \(table)") } }
        try execute("PRAGMA incremental_vacuum")
    }

    public var fileSize: Int {
        ["", "-journal"].reduce(0) { total, suffix in
            total + ((try? FileManager.default.attributesOfItem(atPath: url.path + suffix)[.size] as? Int) ?? 0)
        }
    }

    // MARK: Writing

    /// Holds buckets until their five minutes are over, then writes them together.
    public func write(_ buckets: [HistoryBucket], now: Date = Date()) throws {
        pending += buckets
        guard let newest = pending.last else { return }
        let open = HistoryBlock.start(of: newest.start)
        try save(pending.filter { HistoryBlock.start(of: $0.start) != open }, now: now)
    }

    /// Writes what is waiting. Before sleep and at quit.
    public func flush(now: Date = Date()) throws { try save(pending, now: now) }

    private func save(_ buckets: [HistoryBucket], now: Date) throws {
        guard !buckets.isEmpty else { return }
        do {
            guard connection != nil else { throw problem ?? .unavailable("History is closed") }
            do {
                try insert(buckets, now: now)
            } catch HistoryError.unavailable(let reason) where reason == Self.full {
                try trimOldestQuarter()
                try insert(buckets, now: now)
            }
        } catch {
            pending = Array(pending.suffix(Self.pendingLimit))
            if connection != nil { problem = error as? HistoryError ?? .unavailable(error.localizedDescription) }
            throw error
        }
        problem = nil
        let saved = Set(buckets.map(\.start))
        pending.removeAll { saved.contains($0.start) }
        if try pages("page_count") - pages("freelist_count") > pageLimit * 9 / 10 { try trimOldestQuarter() }
        // Freed pages are soon used again, so the file shrinks only when there is something to gain.
        if try pages("freelist_count") > 64 { try execute("PRAGMA incremental_vacuum") }
    }

    /// One transaction for the new blocks and for whatever has become too old.
    private func insert(_ buckets: [HistoryBucket], now: Date) throws {
        let cutoff = now.timeIntervalSince1970 - Self.retention
        try transaction {
            for (start, group) in Self.grouped(buckets) {
                try insert(group, in: start)
                // The newest reading stands for the whole five minutes.
                if let last = group.last(where: { $0.series[HistoryMetric.batteryCharge.key] != nil }), let charge = last.series[HistoryMetric.batteryCharge.key]?.average {
                    try insertBattery(Int64(start), charge, last.onPower)
                }
            }
            try run("DELETE FROM blocks WHERE start < ?", [Int64(cutoff)])
            try run("DELETE FROM battery WHERE bucket < ?", [Int64(now.timeIntervalSince1970 - Self.batteryRetention)])
            try run("DELETE FROM incidents WHERE coalesce(recovered, started) < ?", [cutoff])
        }
    }

    private func insert(_ buckets: [HistoryBucket], in start: Int) throws {
        var merged = Dictionary(try blocks(from: start, to: start).map { ($0.start, $0) }) { first, _ in first }
        for bucket in buckets {
            var bucket = bucket
            if let old = merged[bucket.start] {
                bucket.series.merge(old.series) { $0.joined($1) }
                bucket.thermalState = bucket.thermalState ?? old.thermalState
                bucket.onPower = bucket.onPower ?? old.onPower
                if bucket.processes.isEmpty { bucket.processes = old.processes }
            }
            merged[bucket.start] = bucket
        }
        try run("INSERT OR REPLACE INTO blocks VALUES (?, ?)", [Int64(start), try HistoryBlock(merged.values.sorted { $0.start < $1.start }, start: start).encoded()])
    }

    private func trimOldestQuarter() throws {
        guard let oldest = try scalar("SELECT min(start) FROM blocks") as? Int64, let newest = try scalar("SELECT max(start) FROM blocks") as? Int64 else { return }
        try run("DELETE FROM blocks WHERE start < ?", [oldest + max(Int64(HistoryBlock.length), (newest - oldest) / 4)])
    }

    // MARK: Reading

    private func blocks(from start: Int, to end: Int) throws -> [HistoryBucket] {
        var buckets: [HistoryBucket] = []
        try query("SELECT start, data FROM blocks WHERE start BETWEEN ? AND ? ORDER BY start", [Int64(HistoryBlock.start(of: start)), Int64(end)]) { row in
            guard let bytes = sqlite3_column_blob(row, 1) else { return }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 1)))
            // One unreadable block is a five-minute gap, not a reason to hide the rest.
            guard let block = try? HistoryBlock.decode(data) else { return }
            buckets += block.buckets(from: Int(sqlite3_column_int64(row, 0)))
        }
        return buckets
    }

    /// Stored and waiting buckets between two moments, both included, oldest first.
    public func buckets(from start: Date, to end: Date) throws -> [HistoryBucket] {
        let span = Int(start.timeIntervalSince1970.rounded(.up))...max(Int(start.timeIntervalSince1970.rounded(.up)), Int(end.timeIntervalSince1970))
        let stored = connection == nil ? [] : try blocks(from: span.lowerBound, to: span.upperBound)
        let waiting = Set(pending.map(\.start))
        return (stored.filter { !waiting.contains($0.start) } + pending).filter { span.contains($0.start) }.sorted { $0.start < $1.start }
    }

    public func buckets(_ range: HistoryRange, now: Date = Date()) throws -> [HistoryBucket] { try buckets(from: now.addingTimeInterval(-range.seconds), to: now) }

    public func points(_ key: String, range: HistoryRange, now: Date = Date()) throws -> [HistoryPoint] { try buckets(range, now: now).points(key, step: range.step) }

    public func battery(_ range: BatteryRange, now: Date = Date()) throws -> BatteryHistory {
        var records: [BatteryRecord] = []
        let end = Int64(now.timeIntervalSince1970)
        try query("SELECT bucket, charge, external FROM battery WHERE bucket >= ? AND bucket <= ? ORDER BY bucket", [end - Int64(range.rawValue), end]) {
            records.append(.init(date: Date(timeIntervalSince1970: Double(sqlite3_column_int64($0, 0))), charge: sqlite3_column_double($0, 1),
                                 onPower: sqlite3_column_type($0, 2) == SQLITE_NULL ? nil : sqlite3_column_int64($0, 2) == 1))
        }
        if let latest = pending.last(where: { $0.series[HistoryMetric.batteryCharge.key] != nil }), let charge = latest.series[HistoryMetric.batteryCharge.key]?.average {
            let date = Date(timeIntervalSince1970: Double(HistoryBlock.start(of: latest.start)))
            records.removeAll { $0.date == date }
            records.append(.init(date: date, charge: charge, onPower: latest.onPower))
        }
        return BatteryHistory(range: range, records: records, now: now)
    }

    /// The highest value between two moments, both included. A chart point can cover minutes; this finds the ten seconds that mattered.
    public func peak(_ key: String, from start: Date, to end: Date) throws -> HistoryPeak? { try buckets(from: start, to: end).peak(key) }

    /// The busiest apps recorded within half a minute of a moment, or nothing.
    public func moment(at date: Date) throws -> HistoryMoment? {
        let near = try buckets(from: date.addingTimeInterval(-30), to: date.addingTimeInterval(30)).filter { !$0.processes.isEmpty || $0.thermalState != nil }
        guard let bucket = near.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else { return nil }
        return .init(date: bucket.date, thermalState: bucket.thermalState,
                     apps: bucket.processes.enumerated().map { .init(id: $0.offset, name: $0.element.name, cpuPercent: $0.element.cpuPercent) })
    }

    /// When anything was last recorded.
    func newest() throws -> Date? {
        guard let start = try scalar("SELECT max(start) FROM blocks") as? Int64 else { return nil }
        return try blocks(from: Int(start), to: Int(start)).last?.date
    }

    // MARK: SQLite

    private static let full = "no space left"

    private static func error(_ handle: OpaquePointer) -> HistoryError {
        switch sqlite3_errcode(handle) {
        case SQLITE_CORRUPT, SQLITE_NOTADB: .damaged
        case SQLITE_FULL: .unavailable(full)
        default: .unavailable(String(cString: sqlite3_errmsg(handle)))
        }
    }

    private func handle() throws -> OpaquePointer {
        guard let connection else { throw problem ?? .unavailable("History is closed") }
        return connection.handle
    }

    func execute(_ sql: String) throws {
        let handle = try handle()
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw Self.error(handle) }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try body(); try execute("COMMIT") } catch { try? execute("ROLLBACK"); throw error }
    }

    func run(_ sql: String, _ values: [Any?] = []) throws { try query(sql, values) { _ in } }

    func query(_ sql: String, _ values: [Any?] = [], row: (OpaquePointer) throws -> Void) throws {
        let handle = try handle()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw Self.error(handle) }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let column = Int32(index + 1)
            switch value {
            case let value as Int64: sqlite3_bind_int64(statement, column, value)
            case let value as Double: sqlite3_bind_double(statement, column, value)
            case let value as String: sqlite3_bind_text(statement, column, value, -1, transient)
            case let value as Data: _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, column, $0.baseAddress, Int32($0.count), transient) }
            default: sqlite3_bind_null(statement, column)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw Self.error(handle)
            }
        }
    }

    func scalar(_ sql: String, _ values: [Any?] = []) throws -> (any Sendable)? {
        var result: (any Sendable)?
        try query(sql, values) {
            guard result == nil else { return }
            switch sqlite3_column_type($0, 0) {
            case SQLITE_INTEGER: result = sqlite3_column_int64($0, 0)
            case SQLITE_FLOAT: result = sqlite3_column_double($0, 0)
            case SQLITE_TEXT: result = Self.text($0, 0)
            default: break
            }
        }
        return result
    }

    private func pages(_ pragma: String) throws -> Int { Int(try scalar("PRAGMA \(pragma)") as? Int64 ?? 0) }
    static func text(_ statement: OpaquePointer, _ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
}
