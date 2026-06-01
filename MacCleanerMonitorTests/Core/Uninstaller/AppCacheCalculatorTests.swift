import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class AppCacheCalculatorTests: XCTestCase {
    private var testHome: URL!
    private var calculator: AppCacheCalculator!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppCacheCalculatorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
        calculator = AppCacheCalculator(homeDirectory: testHome)
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        testHome = nil
        calculator = nil
    }

    // MARK: - Fixture helpers

    private func makeApp(bundleID: String?, name: String = "Example") -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "/tmp/\(name).app"),
            name: name,
            bundleIdentifier: bundleID,
            version: "1.0",
            executableName: name,
            size: 100_000,
            isSystemApp: false,
            canUninstall: true
        )
    }

    private func makeCacheFile(bundleID: String, name: String, size: Int) throws -> URL {
        let dir = testHome
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(count: size).write(to: url)
        return url
    }

    // MARK: - cacheURLs

    func test_cacheURLs_existingDir_returnsDir() throws {
        _ = try makeCacheFile(bundleID: "com.example.app", name: "junk.bin", size: 1024)
        let app = makeApp(bundleID: "com.example.app")
        let urls = calculator.cacheURLs(for: app)
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls.first?.lastPathComponent, "com.example.app")
    }

    func test_cacheURLs_noBundleID_returnsEmpty() {
        let app = makeApp(bundleID: nil)
        XCTAssertTrue(calculator.cacheURLs(for: app).isEmpty)
    }

    func test_cacheURLs_emptyBundleID_returnsEmpty() {
        let app = makeApp(bundleID: "")
        XCTAssertTrue(calculator.cacheURLs(for: app).isEmpty)
    }

    func test_cacheURLs_dirDoesNotExist_returnsEmpty() {
        let app = makeApp(bundleID: "com.nonexistent.app")
        XCTAssertTrue(calculator.cacheURLs(for: app).isEmpty)
    }

    func test_cacheURLs_doesNotMatchByAppName() throws {
        // If only ~/Library/Caches/Example exists (fuzzy app-name match),
        // calculator MUST NOT return it — that's a LeftoverScanner concern.
        // Calculator is bundle-ID-exact only.
        let dir = testHome
            .appendingPathComponent("Library/Caches/Example", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = makeApp(bundleID: "com.example.app", name: "Example")
        let urls = calculator.cacheURLs(for: app)
        XCTAssertTrue(urls.isEmpty,
                      "app-name match must NOT be returned — this is bundle-ID-exact only")
    }

    func test_cacheURLs_filePresentInsteadOfDir_returnsEmpty() throws {
        // If ~/Library/Caches/<bundleID> is a file (weird state), don't claim it.
        let path = testHome
            .appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let filePath = path.appendingPathComponent("com.example.app")
        try Data(count: 10).write(to: filePath)
        let app = makeApp(bundleID: "com.example.app")
        XCTAssertTrue(calculator.cacheURLs(for: app).isEmpty,
                      "a file (not dir) at the expected location must NOT be returned")
    }

    // MARK: - cacheSize

    func test_cacheSize_sumsFilesInCacheDir() throws {
        _ = try makeCacheFile(bundleID: "com.example.app", name: "a.bin", size: 1024)
        _ = try makeCacheFile(bundleID: "com.example.app", name: "b.bin", size: 2048)
        let app = makeApp(bundleID: "com.example.app")
        let size = calculator.cacheSize(for: app)
        // Allocation may round up; assert >= sum, < 10× sum
        XCTAssertGreaterThanOrEqual(size, 3072)
        XCTAssertLessThan(size, 30_720)
    }

    func test_cacheSize_emptyCache_isZero() throws {
        let dir = testHome.appendingPathComponent("Library/Caches/com.example.app",
                                                  isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = makeApp(bundleID: "com.example.app")
        XCTAssertEqual(calculator.cacheSize(for: app), 0)
    }

    func test_cacheSize_noBundleID_isZero() {
        XCTAssertEqual(calculator.cacheSize(for: makeApp(bundleID: nil)), 0)
    }

    // MARK: - cacheItems

    func test_cacheItems_returnsSafeCacheDefaultSelected() throws {
        _ = try makeCacheFile(bundleID: "com.example.app", name: "junk.bin", size: 4096)
        let app = makeApp(bundleID: "com.example.app")
        let items = calculator.cacheItems(for: app)
        XCTAssertEqual(items.count, 1)
        let item = items[0]
        XCTAssertEqual(item.type, .cache)
        XCTAssertEqual(item.riskLevel, .safe)
        XCTAssertTrue(item.defaultSelected)
        XCTAssertGreaterThan(item.size, 0)
        XCTAssertTrue(item.reason.contains("App cache"))
        XCTAssertTrue(item.reason.contains("com.example.app"),
                      "reason should reference the bundle ID")
    }

    func test_cacheItems_noCacheDir_returnsEmpty() {
        let app = makeApp(bundleID: "com.nothing.here")
        XCTAssertTrue(calculator.cacheItems(for: app).isEmpty)
    }

    // MARK: - Stream

    func test_cacheSizeStream_yieldsOncePerApp() async throws {
        _ = try makeCacheFile(bundleID: "com.a.app", name: "f", size: 100)
        _ = try makeCacheFile(bundleID: "com.b.app", name: "f", size: 200)
        let apps = [makeApp(bundleID: "com.a.app"), makeApp(bundleID: "com.b.app")]
        var results: [(URL, Int64)] = []
        for await result in calculator.cacheSizeStream(for: apps) {
            results.append(result)
        }
        XCTAssertEqual(results.count, 2)
        let urlsReturned = Set(results.map { $0.0 })
        XCTAssertEqual(urlsReturned, Set(apps.map(\.appURL)))
        XCTAssertTrue(results.allSatisfy { $0.1 > 0 })
    }

    func test_cacheSizeStream_appsWithoutCache_yieldZero() async throws {
        let apps = [makeApp(bundleID: "com.nothing.a"), makeApp(bundleID: "com.nothing.b")]
        var results: [(URL, Int64)] = []
        for await result in calculator.cacheSizeStream(for: apps) {
            results.append(result)
        }
        XCTAssertEqual(results.count, 2)
        XCTAssertTrue(results.allSatisfy { $0.1 == 0 })
    }

    func test_cacheSizeStream_emptyInput_completes() async {
        var count = 0
        for await _ in calculator.cacheSizeStream(for: []) {
            count += 1
        }
        XCTAssertEqual(count, 0)
    }
}
