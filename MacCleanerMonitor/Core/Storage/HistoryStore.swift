import Foundation
import OSLog

actor HistoryStore {
    enum Failure: LocalizedError, Sendable, Equatable {
        case ioError(reason: String)
        case decodingError(reason: String)

        var errorDescription: String? {
            switch self {
            case .ioError(let r):       return "History I/O error: \(r)"
            case .decodingError(let r): return "History decoding error: \(r)"
            }
        }
    }

    /// Cap on retained records per category. Keeps total disk usage bounded
    /// (~500 records × few KB each = a few MB) and bounds per-record write
    /// work — without a cap, the load→append→encode→write pattern was O(N²)
    /// over the app's lifetime.
    static let maxRecordsPerCategory = 500

    let directory: URL
    let sanitizer: HistoryPathSanitizer

    // Lazy in-memory cache. Hydrated from disk on first read, then mutated in
    // place; disk is rewritten on every change. Subsequent reads are O(1)
    // instead of "open file, decode entire JSON array."
    private var cleanCache: [CleanHistoryRecord]?
    private var uninstallCache: [UninstallHistoryRecord]?

    init(directory: URL? = nil, sanitizer: HistoryPathSanitizer = HistoryPathSanitizer()) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default
                .homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/MacCleanerMonitor/History")
            self.directory = support
        }
        self.sanitizer = sanitizer
    }

    // MARK: - Recording

    func record(_ result: CleanResult) throws {
        let record = CleanHistoryRecord(from: result, sanitizer: sanitizer)
        var records = try hydratedCleanCache()
        records.append(record)
        records = Self.trim(records)
        try saveCleanRecords(records)
        cleanCache = records
        Self.log.notice("Recorded clean: plan=\(result.planId, privacy: .public) succeeded=\(result.successCount) failed=\(result.failureCount) reclaimed=\(result.reclaimedBytes) total=\(records.count)")
    }

    func record(_ result: UninstallResult) throws {
        let record = UninstallHistoryRecord(from: result, sanitizer: sanitizer)
        var records = try hydratedUninstallCache()
        records.append(record)
        records = Self.trim(records)
        try saveUninstallRecords(records)
        uninstallCache = records
        Self.log.notice("Recorded uninstall: plan=\(result.planId, privacy: .public) app=\(result.appName, privacy: .public) succeeded=\(result.successCount) failed=\(result.failureCount) reclaimed=\(result.reclaimedBytes) bundleRemoved=\(result.bundleRemoved) total=\(records.count)")
    }

    // MARK: - Reading

    func cleanRecords() throws -> [CleanHistoryRecord] {
        try hydratedCleanCache()
    }

    func uninstallRecords() throws -> [UninstallHistoryRecord] {
        try hydratedUninstallCache()
    }

    // MARK: - Clearing

    func clearAll() throws {
        // Don't `FileManager.removeItem` — Docs/safety.md → TrashService
        // Contract: only TrashService removes files, and that contract is
        // enforced by `grep removeItem` on the codebase. Overwriting with
        // an empty array achieves the same observable result.
        try saveCleanRecords([])
        try saveUninstallRecords([])
        cleanCache = []
        uninstallCache = []
    }

    // MARK: - Cache hydration

    private func hydratedCleanCache() throws -> [CleanHistoryRecord] {
        if let cached = cleanCache { return cached }
        let loaded = try loadCleanRecordsFromDisk()
        cleanCache = loaded
        return loaded
    }

    private func hydratedUninstallCache() throws -> [UninstallHistoryRecord] {
        if let cached = uninstallCache { return cached }
        let loaded = try loadUninstallRecordsFromDisk()
        uninstallCache = loaded
        return loaded
    }

    /// FIFO eviction: keep the newest `maxRecordsPerCategory` entries.
    /// Callers always append the new record before passing through here.
    private static func trim<R>(_ records: [R]) -> [R] {
        guard records.count > maxRecordsPerCategory else { return records }
        return Array(records.suffix(maxRecordsPerCategory))
    }

    // MARK: - Disk

    private var cleanRecordsFileURL: URL {
        directory.appendingPathComponent("clean.json")
    }

    private var uninstallRecordsFileURL: URL {
        directory.appendingPathComponent("uninstall.json")
    }

    private func ensureDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw Failure.ioError(reason: "Cannot create \(directory.path): \(error.localizedDescription)")
        }
    }

    private func loadCleanRecordsFromDisk() throws -> [CleanHistoryRecord] {
        let url = cleanRecordsFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Failure.ioError(reason: "Cannot read \(url.path): \(error.localizedDescription)")
        }
        if data.isEmpty { return [] }
        do {
            return try Self.decoder.decode([CleanHistoryRecord].self, from: data)
        } catch {
            throw Failure.decodingError(reason: error.localizedDescription)
        }
    }

    private func loadUninstallRecordsFromDisk() throws -> [UninstallHistoryRecord] {
        let url = uninstallRecordsFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Failure.ioError(reason: "Cannot read \(url.path): \(error.localizedDescription)")
        }
        if data.isEmpty { return [] }
        do {
            return try Self.decoder.decode([UninstallHistoryRecord].self, from: data)
        } catch {
            throw Failure.decodingError(reason: error.localizedDescription)
        }
    }

    private func saveCleanRecords(_ records: [CleanHistoryRecord]) throws {
        try ensureDirectory()
        let data: Data
        do {
            data = try Self.encoder.encode(records)
        } catch {
            throw Failure.decodingError(reason: error.localizedDescription)
        }
        do {
            try data.write(to: cleanRecordsFileURL, options: [.atomic])
        } catch {
            throw Failure.ioError(reason: "Cannot write clean records: \(error.localizedDescription)")
        }
    }

    private func saveUninstallRecords(_ records: [UninstallHistoryRecord]) throws {
        try ensureDirectory()
        let data: Data
        do {
            data = try Self.encoder.encode(records)
        } catch {
            throw Failure.decodingError(reason: error.localizedDescription)
        }
        do {
            try data.write(to: uninstallRecordsFileURL, options: [.atomic])
        } catch {
            throw Failure.ioError(reason: "Cannot write uninstall records: \(error.localizedDescription)")
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "storage.history")
}
