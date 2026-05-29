import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

// Mock used for hermetic tests — never touches the file system or real Trash.
final class MockTrashService: TrashService, @unchecked Sendable {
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

final class CleanExecutorTests: XCTestCase {
    private var mock: MockTrashService!
    private var executor: CleanExecutor!
    private var testHome: URL!
    private var pathGuard: PathGuard!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanExecutorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
        pathGuard = PathGuard(homeDirectory: testHome)
        mock = MockTrashService()
        executor = CleanExecutor(trashService: mock, pathGuard: pathGuard)
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        mock = nil
        executor = nil
        pathGuard = nil
        testHome = nil
    }

    private func item(at relativePath: String,
                      size: Int64 = 1024,
                      category: FileCategory = .cache,
                      risk: RiskLevel = .safe) -> CleanItem {
        CleanItem(
            id: UUID(),
            url: testHome.appendingPathComponent(relativePath),
            size: size,
            category: category,
            riskLevel: risk,
            action: .moveToTrash,
            reason: "test"
        )
    }

    private func plan(items: [CleanItem]) -> CleanPlan {
        let total = items.reduce(0) { $0 + $1.size }
        return CleanPlan(
            id: UUID(),
            items: items,
            totalSize: total,
            totalCount: items.count,
            highestRiskLevel: items.map(\.riskLevel).first ?? .safe,
            createdAt: Date()
        )
    }

    // MARK: - Empty / trivial

    func test_emptyPlan_emptyResult() async {
        let result = await executor.execute(plan(items: []))
        XCTAssertEqual(result.items.count, 0)
        XCTAssertEqual(result.reclaimedBytes, 0)
        XCTAssertEqual(mock.calls.count, 0)
    }

    // MARK: - Happy path

    func test_singleSafeItem_routedToTrashService() async {
        let item = item(at: "Library/Caches/a.bin", size: 100)
        let result = await executor.execute(plan(items: [item]))

        XCTAssertEqual(result.items.count, 1)
        XCTAssertTrue(result.items[0].outcome.isSuccess)
        XCTAssertEqual(result.reclaimedBytes, 100)
        XCTAssertEqual(mock.calls.count, 1)
        XCTAssertEqual(mock.calls[0].urls, [item.url])
        XCTAssertEqual(mock.calls[0].source, .cleaner)
    }

    func test_allActions_routedAsCleanerSource() async {
        let items = [
            item(at: "Library/Caches/a"),
            item(at: "Library/Caches/b"),
            item(at: "Library/Caches/c"),
        ]
        _ = await executor.execute(plan(items: items))
        XCTAssertEqual(mock.calls.count, 3)
        for call in mock.calls {
            XCTAssertEqual(call.source, .cleaner)
        }
    }

    // MARK: - Protected rejection

    func test_protectedItem_rejectedWithoutCallingTrash() async {
        let it = item(at: "Library/Caches/risky", risk: .protected)
        let result = await executor.execute(plan(items: [it]))

        XCTAssertEqual(result.items.count, 1)
        guard case .rejected(let reason) = result.items[0].outcome else {
            return XCTFail("expected rejected, got \(result.items[0].outcome)")
        }
        XCTAssertTrue(reason.contains("Protected"))
        XCTAssertEqual(mock.calls.count, 0, "TrashService must not be called for protected items")
        XCTAssertEqual(result.reclaimedBytes, 0)
    }

    func test_pathGuardProtectedPath_rejected() async {
        // Pass the test-home root itself — PathGuard exact-protects $HOME.
        let it = CleanItem(
            id: UUID(),
            url: testHome,
            size: 100,
            category: .cache,
            riskLevel: .safe,
            action: .moveToTrash,
            reason: "test"
        )
        let result = await executor.execute(plan(items: [it]))

        XCTAssertEqual(result.items.count, 1)
        guard case .rejected(let reason) = result.items[0].outcome else {
            return XCTFail("expected PathGuard rejection")
        }
        XCTAssertTrue(reason.contains("PathGuard"))
        XCTAssertEqual(mock.calls.count, 0)
    }

    // MARK: - Per-item failure isolation

    func test_oneFailure_doesNotAbortBatch() async {
        mock.stubResults = { url in
            url.lastPathComponent == "b"
                ? .failed(error: "disk full")
                : .trashed(resultingURL: url)
        }
        let items = [
            item(at: "Library/Caches/a", size: 100),
            item(at: "Library/Caches/b", size: 200),
            item(at: "Library/Caches/c", size: 300),
        ]
        let result = await executor.execute(plan(items: items))

        XCTAssertEqual(result.items.count, 3, "all items processed despite one failure")
        XCTAssertEqual(result.successCount, 2)
        XCTAssertEqual(result.failureCount, 1)
        XCTAssertEqual(result.reclaimedBytes, 400, "only successful items contribute (100 + 300)")

        // Verify the failed item carries the reason
        guard case .failed(let reason) = result.items[1].outcome else {
            return XCTFail("middle item should be failed")
        }
        XCTAssertEqual(reason, "disk full")
    }

    // MARK: - Mixed outcomes

    func test_mixedOutcomes_accountedCorrectly() async {
        mock.stubResults = { url in
            switch url.lastPathComponent {
            case "trash-me":    return .trashed(resultingURL: url)
            case "missing":     return .noOp
            case "failing":     return .failed(error: "perm denied")
            default:            return .trashed(resultingURL: url)
            }
        }
        let items = [
            item(at: "Library/Caches/trash-me", size: 100),
            item(at: "Library/Caches/missing", size: 200),
            item(at: "Library/Caches/failing", size: 300),
        ]
        let result = await executor.execute(plan(items: items))

        XCTAssertEqual(result.successCount, 2, "trashed + noOp count as success")
        XCTAssertEqual(result.failureCount, 1, "only failed is failure")
        XCTAssertEqual(result.reclaimedBytes, 100,
                       "only .trashed contributes to reclaimedBytes (noOp = 0, failed = 0)")
    }

    // MARK: - Plan metadata

    func test_resultLinksToPlanID() async {
        let p = plan(items: [item(at: "Library/Caches/a")])
        let result = await executor.execute(p)
        XCTAssertEqual(result.planId, p.id)
    }

    func test_resultHasTimestamps() async {
        let before = Date()
        let result = await executor.execute(plan(items: [item(at: "Library/Caches/a")]))
        let after = Date()
        XCTAssertGreaterThanOrEqual(result.startedAt.timeIntervalSince1970, before.timeIntervalSince1970)
        XCTAssertLessThanOrEqual(result.finishedAt.timeIntervalSince1970, after.timeIntervalSince1970)
        XCTAssertGreaterThanOrEqual(result.finishedAt, result.startedAt)
    }
}
