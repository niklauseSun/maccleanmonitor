import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class HistoryStoreTests: XCTestCase {
    private var testRoot: URL!
    private var historyDir: URL!
    private var sanitizer: HistoryPathSanitizer!
    private var store: HistoryStore!

    override func setUpWithError() throws {
        testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("HistoryStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
        historyDir = testRoot.appendingPathComponent("History", isDirectory: true)
        sanitizer = HistoryPathSanitizer(homeDirectory: testRoot)
        store = HistoryStore(directory: historyDir, sanitizer: sanitizer)
    }

    override func tearDownWithError() throws {
        if let testRoot { try? FileManager.default.removeItem(at: testRoot) }
        testRoot = nil
        historyDir = nil
        sanitizer = nil
        store = nil
    }

    // MARK: - Fixtures

    private func cleanResult(planId: UUID = UUID(),
                             succeeded: [URL] = [],
                             failed: [(URL, String)] = [],
                             reclaimed: Int64 = 0) -> CleanResult {
        var items: [CleanResultItem] = []
        for url in succeeded {
            items.append(CleanResultItem(
                url: url, originalSize: 1024, outcome: .trashed(resultingURL: url)
            ))
        }
        for (url, reason) in failed {
            items.append(CleanResultItem(
                url: url, originalSize: 2048, outcome: .failed(reason: reason)
            ))
        }
        return CleanResult(
            planId: planId,
            startedAt: Date().addingTimeInterval(-1),
            finishedAt: Date(),
            items: items,
            reclaimedBytes: reclaimed
        )
    }

    private func uninstallResult(appName: String = "TestApp",
                                  bundleID: String? = "com.test.app",
                                  bundleSuccess: Bool = true,
                                  leftoverFailures: [(URL, UninstallItemType, String)] = []) -> UninstallResult {
        var items: [UninstallResultItem] = []
        if bundleSuccess {
            let url = URL(fileURLWithPath: "/Applications/TestApp.app")
            items.append(UninstallResultItem(
                url: url, originalSize: 100_000, type: .appBundle,
                outcome: .trashed(resultingURL: url)
            ))
        }
        for (url, type, reason) in leftoverFailures {
            items.append(UninstallResultItem(
                url: url, originalSize: 1024, type: type,
                outcome: .failed(reason: reason)
            ))
        }
        return UninstallResult(
            planId: UUID(),
            appName: appName,
            appBundleIdentifier: bundleID,
            startedAt: Date().addingTimeInterval(-1),
            finishedAt: Date(),
            items: items,
            reclaimedBytes: bundleSuccess ? 100_000 : 0
        )
    }

    // MARK: - Path sanitization

    func test_sanitize_homeDirectoryItself() {
        XCTAssertEqual(sanitizer.sanitize(testRoot), "~")
    }

    func test_sanitize_underHome_replacedWithTilde() {
        let url = testRoot.appendingPathComponent("Library/Caches/com.example/file.bin")
        XCTAssertEqual(sanitizer.sanitize(url), "~/Library/Caches/com.example/file.bin")
    }

    func test_sanitize_outsideHome_kept() {
        let url = URL(fileURLWithPath: "/Applications/TestApp.app")
        XCTAssertEqual(sanitizer.sanitize(url), "/Applications/TestApp.app")
    }

    // MARK: - Recording clean

    func test_recordCleanResult_persistsToDisk() async throws {
        let result = cleanResult(succeeded: [testRoot.appendingPathComponent("a.bin")],
                                  reclaimed: 1024)
        try await store.record(result)

        let records = try await store.cleanRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].successCount, 1)
        XCTAssertEqual(records[0].failureCount, 0)
        XCTAssertEqual(records[0].reclaimedBytes, 1024)
    }

    func test_recordCleanResult_failuresPreserveReason() async throws {
        let failedURL = testRoot.appendingPathComponent("Library/Caches/foo")
        let result = cleanResult(failed: [(failedURL, "disk full")])
        try await store.record(result)

        let records = try await store.cleanRecords()
        XCTAssertEqual(records[0].failures.count, 1)
        let f = records[0].failures[0]
        XCTAssertEqual(f.path, "~/Library/Caches/foo", "path is sanitized to ~/")
        XCTAssertTrue(f.reason.contains("disk full"), "reason preserved: \(f.reason)")
    }

    func test_recordCleanResult_accumulates() async throws {
        try await store.record(cleanResult(succeeded: [testRoot.appendingPathComponent("a")]))
        try await store.record(cleanResult(succeeded: [testRoot.appendingPathComponent("b")]))
        try await store.record(cleanResult(succeeded: [testRoot.appendingPathComponent("c")]))

        let records = try await store.cleanRecords()
        XCTAssertEqual(records.count, 3, "records accumulate (not overwritten)")
    }

    // MARK: - Recording uninstall

    func test_recordUninstallResult_bundleRemoved() async throws {
        try await store.record(uninstallResult(appName: "TestApp", bundleSuccess: true))

        let records = try await store.uninstallRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].appName, "TestApp")
        XCTAssertEqual(records[0].appBundleIdentifier, "com.test.app")
        XCTAssertTrue(records[0].bundleRemoved)
        XCTAssertEqual(records[0].reclaimedBytes, 100_000)
    }

    func test_recordUninstallResult_failureTypePreserved() async throws {
        let prefURL = testRoot.appendingPathComponent("Library/Preferences/com.test.app.plist")
        let result = uninstallResult(
            bundleSuccess: false,
            leftoverFailures: [(prefURL, .preference, "permission denied")]
        )
        try await store.record(result)

        let records = try await store.uninstallRecords()
        XCTAssertEqual(records[0].failures.count, 1)
        let f = records[0].failures[0]
        XCTAssertEqual(f.type, .preference, "failure type preserved")
        XCTAssertTrue(f.reason.contains("permission denied"))
        XCTAssertEqual(f.path, "~/Library/Preferences/com.test.app.plist", "path sanitized")
    }

    // MARK: - Privacy / sensitivity

    func test_failureRecord_doesNotContainFileContents() async throws {
        // The failed URL points to a fixture file with secret content; verify
        // the persisted JSON file does not contain the secret string.
        let secretURL = testRoot.appendingPathComponent("secret.txt")
        try "SECRET_PASSWORD_12345".write(to: secretURL, atomically: true, encoding: .utf8)
        try await store.record(cleanResult(failed: [(secretURL, "permission denied")]))

        // Inspect raw JSON file
        let jsonURL = historyDir.appendingPathComponent("clean.json")
        let jsonString = try String(contentsOf: jsonURL, encoding: .utf8)
        XCTAssertFalse(jsonString.contains("SECRET_PASSWORD"),
                       "file contents must NEVER appear in history JSON")
        XCTAssertTrue(jsonString.contains("~/secret.txt"),
                      "path is recorded but as ~/-relative")
    }

    func test_successfulItems_pathsNotStored() async throws {
        // Successful items contribute to counts but NOT to the stored failure list.
        // (We don't store every successful path — only failure paths + summary counts.)
        let sensitiveURL = testRoot.appendingPathComponent("Library/Containers/com.test.app/Data")
        let result = cleanResult(succeeded: [sensitiveURL], reclaimed: 1024)
        try await store.record(result)

        let jsonURL = historyDir.appendingPathComponent("clean.json")
        let jsonString = try String(contentsOf: jsonURL, encoding: .utf8)
        XCTAssertFalse(jsonString.contains("com.test.app/Data"),
                       "successful paths must NOT be stored individually")
        let reloadedRecords = try await store.cleanRecords()
        XCTAssertEqual(reloadedRecords[0].successCount, 1,
                       "but the success is counted in the aggregate")
    }

    // MARK: - Reading empty store

    func test_emptyStore_returnsEmptyLists() async throws {
        let clean = try await store.cleanRecords()
        let uninstall = try await store.uninstallRecords()
        XCTAssertTrue(clean.isEmpty)
        XCTAssertTrue(uninstall.isEmpty)
    }

    // MARK: - clearAll

    func test_clearAll_removesAllRecords() async throws {
        try await store.record(cleanResult(succeeded: [testRoot.appendingPathComponent("a")]))
        try await store.record(uninstallResult())

        try await store.clearAll()

        let cleanAfterClear = try await store.cleanRecords()
        let uninstallAfterClear = try await store.uninstallRecords()
        XCTAssertTrue(cleanAfterClear.isEmpty)
        XCTAssertTrue(uninstallAfterClear.isEmpty)
    }

    // MARK: - JSON roundtrip

    func test_recordSurvivesStoreReinit() async throws {
        try await store.record(cleanResult(succeeded: [testRoot.appendingPathComponent("a")],
                                            reclaimed: 4096))

        // Drop the store, create a new one pointing at the same directory
        store = HistoryStore(directory: historyDir, sanitizer: sanitizer)

        let records = try await store.cleanRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].reclaimedBytes, 4096)
    }
}
