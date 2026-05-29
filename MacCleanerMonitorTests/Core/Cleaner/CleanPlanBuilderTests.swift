import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class CleanPlanBuilderTests: XCTestCase {
    private var builder: CleanPlanBuilder!

    override func setUpWithError() throws {
        builder = CleanPlanBuilder()
    }

    override func tearDownWithError() throws {
        builder = nil
    }

    private func fixture(
        name: String,
        size: Int64 = 1024,
        category: FileCategory = .cache,
        risk: RiskLevel = .safe,
        canClean: Bool = true,
        defaultSelected: Bool = true
    ) -> ScannedFile {
        ScannedFile(
            id: UUID(),
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            name: name,
            size: size,
            category: category,
            riskLevel: risk,
            modifiedAt: nil,
            canClean: canClean,
            defaultSelected: defaultSelected
        )
    }

    // MARK: - Empty / trivial

    func test_emptyInput_emptyPlan() {
        let plan = builder.build(from: [])
        XCTAssertEqual(plan.items.count, 0)
        XCTAssertEqual(plan.totalCount, 0)
        XCTAssertEqual(plan.totalSize, 0)
        XCTAssertEqual(plan.highestRiskLevel, .safe,
                       "empty plan defaults to safe (nothing risky)")
    }

    func test_singleSafeFile_includedInPlan() {
        let plan = builder.build(from: [fixture(name: "a.bin", size: 1024)])
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertEqual(plan.totalSize, 1024)
        XCTAssertEqual(plan.totalCount, 1)
        XCTAssertEqual(plan.highestRiskLevel, .safe)
    }

    // MARK: - Filtering

    func test_protectedFile_rejected() {
        let plan = builder.build(from: [
            fixture(name: "doc.pdf", risk: .protected),
        ])
        XCTAssertTrue(plan.items.isEmpty, "protected file must not enter plan")
        XCTAssertEqual(plan.totalSize, 0)
        XCTAssertEqual(plan.totalCount, 0)
    }

    func test_protectedAmongOthers_onlyOthersIncluded() {
        let plan = builder.build(from: [
            fixture(name: "a.cache", size: 100, risk: .safe),
            fixture(name: "doc.pdf", size: 5_000_000, risk: .protected),
            fixture(name: "b.cache", size: 200, risk: .safe),
        ])
        XCTAssertEqual(plan.items.count, 2)
        let names = plan.items.map { $0.url.lastPathComponent }.sorted()
        XCTAssertEqual(names, ["a.cache", "b.cache"])
        XCTAssertEqual(plan.totalSize, 300,
                       "protected file's 5MB must not pollute totalSize")
    }

    func test_canCleanFalse_rejected() {
        let plan = builder.build(from: [
            fixture(name: "blocked.bin", canClean: false),
        ])
        XCTAssertTrue(plan.items.isEmpty, "PathGuard verdict must be honored")
    }

    // MARK: - High risk retained

    func test_highRiskFile_keptInPlan() {
        let plan = builder.build(from: [
            fixture(name: "risky.bin", risk: .high),
        ])
        XCTAssertEqual(plan.items.count, 1,
                       "high risk should remain in plan for UI confirmation")
        XCTAssertEqual(plan.items.first?.riskLevel, .high)
        XCTAssertEqual(plan.highestRiskLevel, .high)
    }

    // MARK: - Actions

    func test_allActions_areMoveToTrash() {
        let plan = builder.build(from: [
            fixture(name: "a", risk: .safe),
            fixture(name: "b", risk: .medium),
            fixture(name: "c", risk: .high),
        ])
        XCTAssertTrue(plan.items.allSatisfy { $0.action == .moveToTrash })
    }

    // MARK: - Totals

    func test_totalSize_sumsItemSizes() {
        let plan = builder.build(from: [
            fixture(name: "a", size: 100),
            fixture(name: "b", size: 200),
            fixture(name: "c", size: 300),
        ])
        XCTAssertEqual(plan.totalSize, 600)
    }

    func test_totalCount_matchesItemCount() {
        let plan = builder.build(from: [
            fixture(name: "a"), fixture(name: "b"), fixture(name: "c"),
        ])
        XCTAssertEqual(plan.totalCount, plan.items.count)
        XCTAssertEqual(plan.totalCount, 3)
    }

    // MARK: - HighestRiskLevel

    func test_highestRisk_safeOnly() {
        let plan = builder.build(from: [
            fixture(name: "a", risk: .safe), fixture(name: "b", risk: .safe),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .safe)
    }

    func test_highestRisk_mediumWinsOverSafe() {
        let plan = builder.build(from: [
            fixture(name: "a", risk: .safe), fixture(name: "b", risk: .medium),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .medium)
    }

    func test_highestRisk_highWinsOverMedium() {
        let plan = builder.build(from: [
            fixture(name: "a", risk: .medium),
            fixture(name: "b", risk: .high),
            fixture(name: "c", risk: .safe),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .high)
    }

    func test_highestRisk_excludedProtectedDoesNotPollute() {
        let plan = builder.build(from: [
            fixture(name: "a", risk: .safe),
            fixture(name: "doc.pdf", risk: .protected),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .safe,
                       "protected items don't enter plan, so don't affect highestRisk")
    }

    // MARK: - Metadata

    func test_planID_unique() {
        let plan1 = builder.build(from: [fixture(name: "a")])
        let plan2 = builder.build(from: [fixture(name: "a")])
        XCTAssertNotEqual(plan1.id, plan2.id)
    }

    func test_itemIDs_unique() {
        let plan = builder.build(from: [
            fixture(name: "a"), fixture(name: "b"), fixture(name: "c"),
        ])
        let ids = Set(plan.items.map(\.id))
        XCTAssertEqual(ids.count, plan.items.count)
    }

    func test_createdAt_recent() {
        let before = Date()
        let plan = builder.build(from: [fixture(name: "a")])
        let after = Date()
        XCTAssertGreaterThanOrEqual(plan.createdAt.timeIntervalSince1970,
                                    before.timeIntervalSince1970)
        XCTAssertLessThanOrEqual(plan.createdAt.timeIntervalSince1970,
                                 after.timeIntervalSince1970)
    }

    // MARK: - Reason field

    func test_reason_populated() {
        let plan = builder.build(from: [
            fixture(name: "a", category: .cache, risk: .safe),
        ])
        let reason = plan.items.first?.reason ?? ""
        XCTAssertTrue(reason.contains("cache"), "reason should mention category")
        XCTAssertTrue(reason.contains("safe"), "reason should mention risk")
    }
}
