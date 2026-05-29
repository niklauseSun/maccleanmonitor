import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

// Hermetic mock — never touches the real Trash or file system.
final class UninstallExecutorMockTrashService: TrashService, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(urls: [URL], source: TrashSource)] = []
    var stubResults: ((URL) -> TrashResult.Outcome)?

    var calls: [(urls: [URL], source: TrashSource)] {
        lock.lock(); defer { lock.unlock() }
        return _calls
    }

    func trash(_ urls: [URL], source: TrashSource) async -> [TrashResult] {
        lock.lock()
        _calls.append((urls: urls, source: source))
        lock.unlock()
        return urls.map { url in
            let outcome = stubResults?(url) ?? .trashed(resultingURL: url)
            return TrashResult(url: url, outcome: outcome)
        }
    }
}

final class UninstallExecutorTests: XCTestCase {
    private var mock: UninstallExecutorMockTrashService!
    private var executor: UninstallExecutor!
    private var testHome: URL!
    private var pathGuard: PathGuard!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("UninstallExecutorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
        pathGuard = PathGuard(homeDirectory: testHome)
        mock = UninstallExecutorMockTrashService()
        executor = UninstallExecutor(trashService: mock, pathGuard: pathGuard)
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        mock = nil
        executor = nil
        pathGuard = nil
        testHome = nil
    }

    // MARK: - Fixtures

    private func app(canUninstall: Bool = true,
                     name: String = "MyApp",
                     bundleID: String? = "com.test.myapp",
                     bundleURL: URL? = nil,
                     size: Int64 = 100_000) -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appURL: bundleURL ?? testHome.appendingPathComponent("Library/Caches/test/\(name).app"),
            name: name,
            bundleIdentifier: bundleID,
            version: "1.0",
            executableName: name,
            size: size,
            isSystemApp: !canUninstall,
            canUninstall: canUninstall
        )
    }

    private func bundleItem(_ app: InstalledApp) -> UninstallItem {
        UninstallItem(
            id: UUID(),
            url: app.appURL,
            size: app.size,
            type: .appBundle,
            riskLevel: .safe,
            defaultSelected: true,
            reason: "Application bundle"
        )
    }

    private func leftover(_ name: String,
                          size: Int64 = 1024,
                          type: UninstallItemType = .cache,
                          risk: RiskLevel = .safe) -> UninstallItem {
        UninstallItem(
            id: UUID(),
            url: testHome.appendingPathComponent("Library/Caches/\(name)"),
            size: size,
            type: type,
            riskLevel: risk,
            defaultSelected: true,
            reason: "test"
        )
    }

    private func plan(app: InstalledApp, items: [UninstallItem]) -> UninstallPlan {
        UninstallPlan(
            id: UUID(),
            app: app,
            items: items,
            totalSize: items.reduce(0) { $0 + $1.size },
            highestRiskLevel: items.first?.riskLevel ?? .safe,
            createdAt: Date()
        )
    }

    // MARK: - Happy path

    func test_canUninstallTrue_bundleAndLeftoversTrashed() async {
        let a = app(canUninstall: true)
        let p = plan(app: a, items: [
            bundleItem(a),
            leftover("cache1", size: 1024),
            leftover("cache2", size: 2048),
        ])

        let result = await executor.execute(p)

        XCTAssertEqual(result.items.count, 3)
        XCTAssertTrue(result.items.allSatisfy(\.outcome.isSuccess))
        XCTAssertEqual(result.reclaimedBytes, 100_000 + 1024 + 2048)
        XCTAssertTrue(result.bundleRemoved)
        XCTAssertEqual(mock.calls.count, 3)
        for call in mock.calls {
            XCTAssertEqual(call.source, .uninstaller,
                           "all calls must use .uninstaller TrashSource")
        }
    }

    // MARK: - System app rejection

    func test_systemApp_bundleRejected() async {
        let a = app(canUninstall: false, name: "Calculator", bundleID: "com.apple.calculator")
        let p = plan(app: a, items: [bundleItem(a)])

        let result = await executor.execute(p)

        XCTAssertEqual(result.items.count, 1)
        guard case .rejected(let reason) = result.items[0].outcome else {
            return XCTFail("expected rejected, got \(result.items[0].outcome)")
        }
        XCTAssertTrue(reason.contains("non-uninstallable") || reason.contains("system"),
                      "rejection reason should mention non-uninstallable / system")
        XCTAssertEqual(mock.calls.count, 0,
                       "TrashService must not be called for non-uninstallable bundle")
    }

    func test_systemApp_leftoversStillProcessed() async {
        // System app can have leftovers cleaned even though the bundle is protected.
        let a = app(canUninstall: false, name: "Mail", bundleID: "com.apple.mail")
        let p = plan(app: a, items: [
            bundleItem(a),  // will be rejected
            leftover("mail-cache", size: 1024),  // can still trash
        ])

        let result = await executor.execute(p)

        XCTAssertEqual(result.items.count, 2)
        XCTAssertFalse(result.items[0].outcome.isSuccess, "bundle rejected")
        XCTAssertTrue(result.items[1].outcome.isSuccess, "leftover trashed")
        XCTAssertEqual(result.reclaimedBytes, 1024, "only leftover counted")
    }

    func test_systemApplicationsPath_pathGuardRejects() async {
        // Even if canUninstall flag is wrong, PathGuard's canUninstallApp
        // catches /System/Applications paths.
        let a = app(canUninstall: true,
                    bundleURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        let p = plan(app: a, items: [bundleItem(a)])

        let result = await executor.execute(p)

        XCTAssertEqual(result.items.count, 1)
        guard case .rejected(let reason) = result.items[0].outcome else {
            return XCTFail("expected PathGuard rejection")
        }
        XCTAssertTrue(reason.contains("PathGuard") || reason.contains("system"),
                      "rejection reason should mention PathGuard / system path")
    }

    // MARK: - Protected rejection

    func test_protectedLeftover_rejected() async {
        let a = app(canUninstall: true)
        let p = plan(app: a, items: [
            leftover("vendor-shared", type: .applicationSupport, risk: .protected),
        ])

        let result = await executor.execute(p)
        XCTAssertEqual(result.items.count, 1)
        guard case .rejected(let reason) = result.items[0].outcome else {
            return XCTFail("expected rejected")
        }
        XCTAssertTrue(reason.contains("Protected"))
        XCTAssertEqual(mock.calls.count, 0, "TrashService not called for protected")
    }

    // MARK: - Failure isolation

    func test_singleFailure_doesNotAbortBatch() async {
        mock.stubResults = { url in
            url.lastPathComponent == "cache2"
                ? .failed(error: "disk full")
                : .trashed(resultingURL: url)
        }
        let a = app(canUninstall: true)
        let p = plan(app: a, items: [
            bundleItem(a),
            leftover("cache1", size: 1024),
            leftover("cache2", size: 2048),  // this one fails
            leftover("cache3", size: 4096),
        ])

        let result = await executor.execute(p)
        XCTAssertEqual(result.items.count, 4, "all items processed")
        XCTAssertEqual(result.successCount, 3)
        XCTAssertEqual(result.failureCount, 1)
        XCTAssertEqual(result.reclaimedBytes, 100_000 + 1024 + 4096,
                       "only successful items count (failed cache2 doesn't)")

        let failed = result.items.first { !$0.outcome.isSuccess }
        guard case .failed(let reason) = failed?.outcome else {
            return XCTFail("expected failed outcome")
        }
        XCTAssertEqual(reason, "disk full")
    }

    // MARK: - Mixed outcomes

    func test_mixedOutcomes_countedCorrectly() async {
        mock.stubResults = { url in
            switch url.lastPathComponent {
            case "missing":     return .noOp
            case "failing":     return .failed(error: "perm denied")
            default:            return .trashed(resultingURL: url)
            }
        }
        let a = app(canUninstall: true)
        let p = plan(app: a, items: [
            leftover("ok", size: 100),
            leftover("missing", size: 200),
            leftover("failing", size: 300),
        ])
        let result = await executor.execute(p)

        XCTAssertEqual(result.successCount, 2, "trashed + noOp = success")
        XCTAssertEqual(result.failureCount, 1)
        XCTAssertEqual(result.reclaimedBytes, 100, "only .trashed contributes")
    }

    // MARK: - Plan metadata

    func test_resultLinksToPlanAndApp() async {
        let a = app(canUninstall: true, name: "AppX", bundleID: "com.test.x")
        let p = plan(app: a, items: [bundleItem(a)])
        let result = await executor.execute(p)
        XCTAssertEqual(result.planId, p.id)
        XCTAssertEqual(result.appName, "AppX")
        XCTAssertEqual(result.appBundleIdentifier, "com.test.x")
    }

    func test_bundleRemoved_trueAfterTrashedBundle() async {
        let a = app(canUninstall: true)
        let p = plan(app: a, items: [bundleItem(a)])
        let result = await executor.execute(p)
        XCTAssertTrue(result.bundleRemoved)
    }

    func test_bundleRemoved_falseWhenBundleRejected() async {
        let a = app(canUninstall: false)
        let p = plan(app: a, items: [bundleItem(a)])
        let result = await executor.execute(p)
        XCTAssertFalse(result.bundleRemoved)
    }
}
