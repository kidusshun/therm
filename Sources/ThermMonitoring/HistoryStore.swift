import Foundation
import SQLite3

/// Ten seconds of one series.
public struct HistoryAggregate: Equatable, Sendable {
    public private(set) var minimum: Double, maximum: Double
    private var total: Double, count: Int
    public var average: Double { total / Double(count) }
    public init(_ value: Double) { minimum = value; maximum = value; total = value; count = 1 }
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
    static let schemaVersion = 2

    private final class Connection {
        let handle: OpaquePointer
        init(_ handle: OpaquePointer) { self.handle = handle }
        deinit { sqlite3_close_v2(handle) }
    }

    private let url: URL
    private let pageLimit: Int
    private var connection: Connection?
    private var seriesIDs: [String: Int64] = [:]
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
        if version < 1 {
            try transaction {
                try execute("""
                CREATE TABLE series (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE);
                CREATE TABLE samples (series INTEGER NOT NULL, bucket INTEGER NOT NULL, low REAL NOT NULL, mean REAL NOT NULL, high REAL NOT NULL,
                                      PRIMARY KEY (series, bucket)) WITHOUT ROWID;
                CREATE TABLE states (bucket INTEGER PRIMARY KEY, thermal TEXT NOT NULL);
                CREATE TABLE apps (bucket INTEGER NOT NULL, rank INTEGER NOT NULL, name TEXT NOT NULL, cpu REAL NOT NULL,
                                   PRIMARY KEY (bucket, rank)) WITHOUT ROWID;
                CREATE TABLE incidents (id TEXT PRIMARY KEY, rule TEXT NOT NULL, started REAL NOT NULL, recovered REAL, peak REAL, apps TEXT NOT NULL);
                PRAGMA user_version=1;
                """)
            }
        }
        if version < 2 { try transaction { try addBatteryTable() } }
        seriesIDs = [:]
        try query("SELECT key, id FROM series") { seriesIDs[Self.text($0, 0)] = sqlite3_column_int64($0, 1) }
    }

    /// Starts from the day of charge readings that version 1 already kept.
    private func addBatteryTable() throws {
        try execute("CREATE TABLE battery (bucket INTEGER PRIMARY KEY, charge REAL NOT NULL, external INTEGER)")
        let length = Int64(BatteryRecord.length)
        var charges: [(bucket: Int64, charge: Double)] = []
        try query("""
        SELECT bucket / ? * ?, avg(mean) FROM samples JOIN series ON series.id = samples.series WHERE key = ? GROUP BY 1 ORDER BY 1
        """, [length, length, HistoryMetric.batteryCharge.key]) { charges.append((sqlite3_column_int64($0, 0), sqlite3_column_double($0, 1))) }
        for (item, onPower) in zip(charges, BatteryHistory.inferPower(charges)) { try insertBattery(item.bucket, item.charge, onPower) }
        try execute("PRAGMA user_version=2")
    }

    private func insertBattery(_ bucket: Int64, _ charge: Double, _ onPower: Bool?) throws {
        try run("INSERT OR REPLACE INTO battery VALUES (?, ?, ?)", [bucket, charge, onPower.map { Int64($0 ? 1 : 0) }])
    }

    /// Replaces a damaged or unreadable file. Called only when the user asks for it.
    public func rebuild() throws {
        connection = nil
        seriesIDs = [:]
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let path = url.path + suffix
            if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
        }
        try open()
    }

    public func close() { connection = nil }

    /// Removes every measurement and incident. Preferences live elsewhere and are untouched.
    public func clear() throws {
        guard connection != nil else { return try rebuild() }
        try transaction { for table in ["samples", "series", "states", "apps", "incidents", "battery"] { try execute("DELETE FROM \(table)") } }
        seriesIDs = [:]
        try execute("PRAGMA incremental_vacuum")
    }

    public var fileSize: Int {
        ["", "-journal"].reduce(0) { total, suffix in
            total + ((try? FileManager.default.attributesOfItem(atPath: url.path + suffix)[.size] as? Int) ?? 0)
        }
    }

    // MARK: Writing

    /// One transaction for the whole batch, followed by the retention and size limits.
    public func write(_ buckets: [HistoryBucket], now: Date = Date()) throws {
        guard connection != nil else { throw problem ?? .unavailable("History is closed") }
        do {
            try insert(buckets)
        } catch HistoryError.unavailable(let reason) where reason == Self.full {
            try trimOldestQuarter()
            try insert(buckets)
        }
        try purge(now: now)
    }

    private func insert(_ buckets: [HistoryBucket]) throws {
        do {
            try transaction {
                for bucket in buckets {
                    for (key, value) in bucket.series {
                        // A relaunch or clock change can revisit a bucket. Keep the true extremes.
                        try run("""
                        INSERT INTO samples VALUES (?, ?, ?, ?, ?) ON CONFLICT (series, bucket) DO UPDATE SET
                        low = min(low, excluded.low), mean = (mean + excluded.mean) / 2, high = max(high, excluded.high)
                        """, [try seriesID(key), Int64(bucket.start), value.minimum, value.average, value.maximum])
                    }
                    if let state = bucket.thermalState { try run("INSERT OR REPLACE INTO states VALUES (?, ?)", [Int64(bucket.start), state.rawValue]) }
                    if let charge = bucket.series[HistoryMetric.batteryCharge.key]?.average {
                        // The newest ten seconds stand for the whole five minutes.
                        try insertBattery(Int64(bucket.start / BatteryRecord.length * BatteryRecord.length), charge, bucket.onPower)
                    }
                    for (rank, app) in bucket.processes.prefix(5).enumerated() {
                        try run("INSERT OR REPLACE INTO apps VALUES (?, ?, ?, ?)", [Int64(bucket.start), Int64(rank), app.name, app.cpuPercent])
                    }
                }
            }
        } catch {
            // Series created inside a rolled-back transaction no longer exist.
            seriesIDs = [:]
            try? query("SELECT key, id FROM series") { seriesIDs[Self.text($0, 0)] = sqlite3_column_int64($0, 1) }
            throw error
        }
    }

    private func purge(now: Date) throws {
        let cutoff = Int64(now.timeIntervalSince1970 - Self.retention)
        try transaction {
            for table in ["samples", "states", "apps"] { try run("DELETE FROM \(table) WHERE bucket < ?", [cutoff]) }
            try run("DELETE FROM battery WHERE bucket < ?", [Int64(now.timeIntervalSince1970 - Self.batteryRetention)])
            try run("DELETE FROM incidents WHERE coalesce(recovered, started) < ?", [Double(cutoff)])
        }
        let used = try pages("page_count") - pages("freelist_count")
        if used > pageLimit * 9 / 10 { try trimOldestQuarter() }
        try execute("PRAGMA incremental_vacuum")
    }

    private func trimOldestQuarter() throws {
        guard let oldest = try scalar("SELECT min(bucket) FROM samples") as? Int64, let newest = try scalar("SELECT max(bucket) FROM samples") as? Int64 else { return }
        let cutoff = oldest + max(Int64(HistoryBucket.length), (newest - oldest) / 4)
        try transaction { for table in ["samples", "states", "apps"] { try run("DELETE FROM \(table) WHERE bucket < ?", [cutoff]) } }
    }

    private func seriesID(_ key: String) throws -> Int64 {
        if let id = seriesIDs[key] { return id }
        try run("INSERT OR IGNORE INTO series (key) VALUES (?)", [key])
        guard let id = try scalar("SELECT id FROM series WHERE key = ?", [key]) as? Int64 else { throw HistoryError.unavailable("series") }
        seriesIDs[key] = id
        return id
    }

    // MARK: Reading

    public func points(_ key: String, range: HistoryRange, now: Date = Date()) throws -> [HistoryPoint] {
        guard let id = seriesIDs[key] else { return [] }
        let end = Int64(now.timeIntervalSince1970), step = Int64(range.step)
        var points: [HistoryPoint] = []
        try query("""
        SELECT bucket / ? * ?, min(low), avg(mean), max(high) FROM samples
        WHERE series = ? AND bucket >= ? AND bucket <= ? GROUP BY bucket / ? ORDER BY 1
        """, [step, step, id, end - Int64(range.rawValue), end, step]) {
            points.append(.init(date: Date(timeIntervalSince1970: Double(sqlite3_column_int64($0, 0))),
                                minimum: sqlite3_column_double($0, 1), average: sqlite3_column_double($0, 2), maximum: sqlite3_column_double($0, 3)))
        }
        return points
    }

    public func battery(_ range: BatteryRange, now: Date = Date()) throws -> BatteryHistory {
        var records: [BatteryRecord] = []
        let end = Int64(now.timeIntervalSince1970)
        try query("SELECT bucket, charge, external FROM battery WHERE bucket >= ? AND bucket <= ? ORDER BY bucket", [end - Int64(range.rawValue), end]) {
            records.append(.init(date: Date(timeIntervalSince1970: Double(sqlite3_column_int64($0, 0))), charge: sqlite3_column_double($0, 1),
                                 onPower: sqlite3_column_type($0, 2) == SQLITE_NULL ? nil : sqlite3_column_int64($0, 2) == 1))
        }
        return BatteryHistory(range: range, records: records, now: now)
    }

    public func peak(_ key: String, range: HistoryRange, now: Date = Date()) throws -> HistoryPeak? {
        try peak(key, from: now.addingTimeInterval(-range.seconds), to: now)
    }

    /// The highest value between two moments, both included. A chart point can cover minutes; this finds the ten seconds that mattered.
    public func peak(_ key: String, from start: Date, to end: Date) throws -> HistoryPeak? {
        guard let id = seriesIDs[key] else { return nil }
        var peak: HistoryPeak?
        try query("SELECT bucket, high FROM samples WHERE series = ? AND bucket >= ? AND bucket <= ? ORDER BY high DESC, bucket DESC LIMIT 1",
                  [id, Int64(start.timeIntervalSince1970), Int64(end.timeIntervalSince1970)]) {
            peak = .init(date: Date(timeIntervalSince1970: Double(sqlite3_column_int64($0, 0))), value: sqlite3_column_double($0, 1))
        }
        return peak
    }

    /// The busiest apps recorded within half a minute of a moment, or nothing.
    public func moment(at date: Date) throws -> HistoryMoment? {
        let target = Int64(date.timeIntervalSince1970)
        guard let bucket = try scalar("""
        SELECT bucket FROM (SELECT bucket FROM apps UNION SELECT bucket FROM states) WHERE bucket BETWEEN ? AND ? ORDER BY abs(bucket - ?) LIMIT 1
        """, [target - 30, target + 30, target]) as? Int64 else { return nil }
        let state = (try scalar("SELECT thermal FROM states WHERE bucket = ?", [bucket]) as? String).flatMap(ThermalState.init)
        var apps: [HistoryMoment.App] = []
        try query("SELECT rank, name, cpu FROM apps WHERE bucket = ? ORDER BY rank", [bucket]) {
            apps.append(.init(id: Int(sqlite3_column_int64($0, 0)), name: Self.text($0, 1), cpuPercent: sqlite3_column_double($0, 2)))
        }
        return .init(date: Date(timeIntervalSince1970: Double(bucket)), thermalState: state, apps: apps)
    }

    // MARK: SQLite

    private static let full = "full"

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
