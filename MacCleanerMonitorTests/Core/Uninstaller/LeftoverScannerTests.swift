import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class LeftoverScannerTests: XCTestCase {
    private var testHome: URL!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("LeftoverScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        testHome = nil
    }

    private func makeDir(_ subPath: String) throws -> URL {
        let url = testHome.appendingPathComponent(subPath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeFile(_ subPath: String, size: Int = 1024) throws -> URL {
        let url = testHome.appendingPathComponent(subPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: size).write(to: url)
        return url
    }

    private func fakeApp(bundleID: String?,
                         name: String,
                         executableName: String? = nil) -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "/tmp/\(name).app"),
            name: name,
            bundleIdentifier: bundleID,
            version: "1.0",
            executableName: executableName,
            size: 100_000,
            isSystemApp: false,
            canUninstall: true
        )
    }

    // MARK: - Exact bundle ID matches

    func test_exactBundleID_inCaches_isSafeAndSelected() async throws {
        _ = try makeDir("Library/Caches/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let app = fakeApp(bundleID: "com.example.app", name: "Example")
        let items = try await scanner.scan(for: app)
        XCTAssertEqual(items.count, 1)
        let item = items[0]
        XCTAssertEqual(item.type, .cache)
        XCTAssertEqual(item.riskLevel, .safe)
        XCTAssertTrue(item.defaultSelected)
        XCTAssertTrue(item.reason.localizedCaseInsensitiveContains("bundle id"))
    }

    func test_exactBundleID_inLogs_isSafeAndSelected() async throws {
        _ = try makeDir("Library/Logs/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .log)
        XCTAssertEqual(items.first?.riskLevel, .safe)
        XCTAssertTrue(items.first?.defaultSelected ?? false)
    }

    func test_exactBundleID_inSavedState_isSafeAndSelected() async throws {
        _ = try makeDir("Library/Saved Application State/com.example.app.savedState")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .savedState)
        XCTAssertEqual(items.first?.riskLevel, .safe)
        XCTAssertTrue(items.first?.defaultSelected ?? false)
    }

    func test_bundleIDPrefix_inPreferences_isMediumNotSelected() async throws {
        _ = try makeFile("Library/Preferences/com.example.app.plist")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .preference)
        XCTAssertEqual(items.first?.riskLevel, .medium)
        XCTAssertFalse(items.first?.defaultSelected ?? true)
    }

    func test_exactBundleID_inApplicationSupport_isMediumNotSelected() async throws {
        _ = try makeDir("Library/Application Support/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .applicationSupport)
        XCTAssertEqual(items.first?.riskLevel, .medium)
        XCTAssertFalse(items.first?.defaultSelected ?? true)
    }

    // MARK: - High-risk locations

    func test_container_isHighAndNotSelected() async throws {
        _ = try makeDir("Library/Containers/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .container)
        XCTAssertEqual(items.first?.riskLevel, .high)
        XCTAssertFalse(items.first?.defaultSelected ?? true)
    }

    func test_groupContainer_groupPrefix_matched_highNotSelected() async throws {
        _ = try makeDir("Library/Group Containers/group.com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .groupContainer)
        XCTAssertEqual(items.first?.riskLevel, .high)
        XCTAssertFalse(items.first?.defaultSelected ?? true,
                       "Group Containers must never be default-selected")
    }

    func test_groupContainer_teamIDPrefix_matched() async throws {
        _ = try makeDir("Library/Group Containers/ABC1234567.com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.type, .groupContainer)
    }

    func test_groupContainer_unrelatedNotMatched() async throws {
        _ = try makeDir("Library/Group Containers/group.com.other.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertTrue(items.isEmpty, "different group container must not match")
    }

    func test_httpStorages_isHigh() async throws {
        _ = try makeDir("Library/HTTPStorages/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .httpStorage)
        XCTAssertEqual(items.first?.riskLevel, .high)
        XCTAssertFalse(items.first?.defaultSelected ?? true)
    }

    func test_webKit_isHigh() async throws {
        _ = try makeDir("Library/WebKit/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.type, .webKit)
        XCTAssertEqual(items.first?.riskLevel, .high)
    }

    // MARK: - Fuzzy matches (app name)

    func test_appNameMatch_inCaches_isHighNotSelected() async throws {
        _ = try makeDir("Library/Caches/Example")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.riskLevel, .high,
                       "app-name match in Caches must be high (fuzzy)")
        XCTAssertFalse(items.first?.defaultSelected ?? true)
        XCTAssertTrue(items.first?.reason.contains("fuzzy") ?? false)
    }

    func test_appNamePrefix_inApplicationSupport_isHigh() async throws {
        _ = try makeDir("Library/Application Support/Example Helper")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.first?.riskLevel, .high)
        XCTAssertFalse(items.first?.defaultSelected ?? true)
    }

    // MARK: - Shared vendor directories

    func test_sharedVendor_Adobe_isProtected() async throws {
        _ = try makeDir("Library/Application Support/Adobe")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        // Even if the app's name doesn't match "Adobe", the dir is protected.
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.adobe.photoshop", name: "Adobe Photoshop"))
        XCTAssertEqual(items.first?.riskLevel, .protected)
        XCTAssertFalse(items.first?.defaultSelected ?? true,
                       "Shared vendor directory cannot be default-selected")
        XCTAssertTrue(items.first?.reason.contains("Shared vendor") ?? false)
    }

    func test_sharedVendor_Microsoft_isProtected() async throws {
        _ = try makeDir("Library/Application Support/Microsoft")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.microsoft.word", name: "Microsoft Word"))
        XCTAssertEqual(items.first?.riskLevel, .protected)
    }

    func test_sharedVendor_onlyInApplicationSupport_notInCaches() async throws {
        // ~/Library/Caches/Adobe shouldn't be auto-protected (cache dirs are app-specific anyway)
        _ = try makeDir("Library/Caches/Adobe")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.adobe.test", name: "Adobe"))
        // It's "Adobe" matching the app's name "Adobe" → app-name match in Caches → high
        XCTAssertEqual(items.first?.riskLevel, .high,
                       "Caches/Adobe matches via app name, not shared-vendor protection")
    }

    // MARK: - Non-matches

    func test_unrelatedDir_notReturned() async throws {
        _ = try makeDir("Library/Caches/com.totally.unrelated")
        _ = try makeDir("Library/Containers/com.different.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertTrue(items.isEmpty)
    }

    func test_symlink_skipped() async throws {
        _ = try makeDir("Library/Caches/com.example.app")
        try FileManager.default.createSymbolicLink(
            at: testHome.appendingPathComponent("Library/Caches/com.example.symlink"),
            withDestinationURL: testHome.appendingPathComponent("Library/Caches/com.example.app")
        )
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.symlink", name: "ExampleSymlink"))
        XCTAssertTrue(items.isEmpty, "symlinked match must not be returned")
    }

    // MARK: - Cancellation

    func test_cancellation_throwsCancellationError() async throws {
        _ = try makeDir("Library/Caches/com.example.app")
        let scanner = LeftoverScanner(homeDirectory: testHome)
        let task = Task<String, Never> {
            do {
                _ = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
                return "completed"
            } catch is CancellationError {
                return "cancelled"
            } catch {
                return "other"
            }
        }
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, "cancelled")
    }

    // MARK: - Multi-location compound

    func test_multipleLocations_returnedTogether() async throws {
        _ = try makeDir("Library/Caches/com.example.app")
        _ = try makeFile("Library/Preferences/com.example.app.plist")
        _ = try makeDir("Library/Application Support/com.example.app")
        _ = try makeDir("Library/Containers/com.example.app")
        _ = try makeDir("Library/Group Containers/group.com.example.app")

        let scanner = LeftoverScanner(homeDirectory: testHome)
        let items = try await scanner.scan(for: fakeApp(bundleID: "com.example.app", name: "Example"))
        XCTAssertEqual(items.count, 5)

        let types = Set(items.map(\.type))
        XCTAssertEqual(types, [.cache, .preference, .applicationSupport, .container, .groupContainer])

        // Verify acceptance criteria
        let selectedCount = items.filter(\.defaultSelected).count
        XCTAssertEqual(selectedCount, 1, "only .cache is safe + selected; others medium/high")
    }
}
