import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class UninstallPlanBuilderTests: XCTestCase {
    private var builder: UninstallPlanBuilder!

    override func setUpWithError() throws {
        builder = UninstallPlanBuilder()
    }

    override func tearDownWithError() throws {
        builder = nil
    }

    // MARK: - Fixtures

    private func makeApp(canUninstall: Bool = true,
                         isSystem: Bool = false,
                         size: Int64 = 500_000,
                         name: String = "Example",
                         bundleID: String? = "com.example.app",
                         pathPrefix: String = "/Applications") -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "\(pathPrefix)/\(name).app"),
            name: name,
            bundleIdentifier: bundleID,
            version: "1.0",
            executableName: name,
            size: size,
            isSystemApp: isSystem,
            canUninstall: canUninstall
        )
    }

    private func leftover(size: Int64,
                          type: UninstallItemType,
                          risk: RiskLevel,
                          selected: Bool,
                          name: String = "leftover") -> UninstallItem {
        UninstallItem(
            id: UUID(),
            url: URL(fileURLWithPath: "/tmp/\(name)"),
            size: size,
            type: type,
            riskLevel: risk,
            defaultSelected: selected,
            reason: "test"
        )
    }

    // MARK: - App bundle inclusion

    func test_canUninstall_bundleIncludedAndSelected() {
        let app = makeApp(canUninstall: true, size: 500_000)
        let plan = builder.build(for: app, leftovers: [])

        XCTAssertEqual(plan.items.count, 1, "bundle is the only item")
        let bundle = plan.items[0]
        XCTAssertEqual(bundle.type, .appBundle)
        XCTAssertEqual(bundle.riskLevel, .safe)
        XCTAssertTrue(bundle.defaultSelected)
        XCTAssertEqual(bundle.size, 500_000)
        XCTAssertEqual(bundle.url, app.appURL)
        XCTAssertEqual(bundle.reason, "Application bundle")
    }

    func test_systemApp_bundleNotInItems() {
        let app = makeApp(canUninstall: false, isSystem: true, name: "Calculator")
        let plan = builder.build(for: app, leftovers: [])

        XCTAssertFalse(plan.items.contains { $0.type == .appBundle },
                       "system app must not produce an executable bundle item")
        XCTAssertTrue(plan.items.isEmpty, "no leftovers + no bundle → empty plan")
    }

    func test_systemApp_withLeftovers_planHasOnlyLeftovers() {
        let app = makeApp(canUninstall: false, isSystem: true, name: "Calculator")
        let leftovers = [
            leftover(size: 1024, type: .cache, risk: .safe, selected: true, name: "cache"),
            leftover(size: 2048, type: .preference, risk: .medium, selected: false, name: "prefs"),
        ]
        let plan = builder.build(for: app, leftovers: leftovers)

        XCTAssertEqual(plan.items.count, 2)
        XCTAssertFalse(plan.items.contains { $0.type == .appBundle })
        XCTAssertEqual(plan.totalSize, 3072)
    }

    // MARK: - Leftover pass-through (risk + selection preserved)

    func test_safeLeftover_remainsSelected() {
        let app = makeApp(canUninstall: true)
        let safeItem = leftover(size: 1024, type: .cache, risk: .safe, selected: true)
        let plan = builder.build(for: app, leftovers: [safeItem])

        let found = plan.items.first { $0.type == .cache }
        XCTAssertEqual(found?.riskLevel, .safe)
        XCTAssertTrue(found?.defaultSelected ?? false)
    }

    func test_mediumLeftover_remainsNotSelected() {
        let app = makeApp(canUninstall: true)
        let medium = leftover(size: 2048, type: .preference, risk: .medium, selected: false)
        let plan = builder.build(for: app, leftovers: [medium])

        let found = plan.items.first { $0.type == .preference }
        XCTAssertEqual(found?.riskLevel, .medium)
        XCTAssertFalse(found?.defaultSelected ?? true)
    }

    func test_highLeftover_remainsNotSelected() {
        let app = makeApp(canUninstall: true)
        let high = leftover(size: 4096, type: .container, risk: .high, selected: false)
        let plan = builder.build(for: app, leftovers: [high])

        let found = plan.items.first { $0.type == .container }
        XCTAssertEqual(found?.riskLevel, .high)
        XCTAssertFalse(found?.defaultSelected ?? true,
                       "high-risk leftover must not be default-selected")
    }

    func test_protectedLeftover_remainsNotSelected() {
        let app = makeApp(canUninstall: true)
        let prot = leftover(size: 8192, type: .applicationSupport, risk: .protected, selected: false,
                            name: "Adobe")
        let plan = builder.build(for: app, leftovers: [prot])

        let found = plan.items.first { $0.type == .applicationSupport }
        XCTAssertEqual(found?.riskLevel, .protected)
        XCTAssertFalse(found?.defaultSelected ?? true,
                       "protected (shared vendor) must not be default-selected")
    }

    // MARK: - Totals

    func test_totalSize_includesBundleAndLeftovers() {
        let app = makeApp(canUninstall: true, size: 1_000_000)
        let leftovers = [
            leftover(size: 1024, type: .cache, risk: .safe, selected: true),
            leftover(size: 2048, type: .preference, risk: .medium, selected: false),
            leftover(size: 4096, type: .container, risk: .high, selected: false),
        ]
        let plan = builder.build(for: app, leftovers: leftovers)

        XCTAssertEqual(plan.totalSize, 1_000_000 + 1024 + 2048 + 4096)
    }

    func test_totalSize_systemApp_excludesBundle() {
        let app = makeApp(canUninstall: false, size: 999_999_999)
        let leftovers = [
            leftover(size: 1024, type: .cache, risk: .safe, selected: true),
        ]
        let plan = builder.build(for: app, leftovers: leftovers)
        XCTAssertEqual(plan.totalSize, 1024,
                       "system app bundle's 1GB must NOT pollute totalSize")
    }

    // MARK: - HighestRiskLevel

    func test_highestRiskLevel_bundleOnly_isSafe() {
        let plan = builder.build(for: makeApp(canUninstall: true), leftovers: [])
        XCTAssertEqual(plan.highestRiskLevel, .safe)
    }

    func test_highestRiskLevel_safePlusMedium_isMedium() {
        let plan = builder.build(for: makeApp(canUninstall: true), leftovers: [
            leftover(size: 1024, type: .cache, risk: .safe, selected: true),
            leftover(size: 2048, type: .preference, risk: .medium, selected: false),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .medium)
    }

    func test_highestRiskLevel_includesHigh() {
        let plan = builder.build(for: makeApp(canUninstall: true), leftovers: [
            leftover(size: 1024, type: .cache, risk: .safe, selected: true),
            leftover(size: 2048, type: .container, risk: .high, selected: false),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .high)
    }

    func test_highestRiskLevel_includesProtected() {
        let plan = builder.build(for: makeApp(canUninstall: true), leftovers: [
            leftover(size: 1024, type: .applicationSupport, risk: .protected, selected: false),
        ])
        XCTAssertEqual(plan.highestRiskLevel, .protected)
    }

    func test_highestRiskLevel_emptyPlan_isSafe() {
        let plan = builder.build(for: makeApp(canUninstall: false), leftovers: [])
        XCTAssertEqual(plan.highestRiskLevel, .safe,
                       "empty plan defaults to .safe (nothing risky)")
    }

    // MARK: - Plan metadata

    func test_planLinksToAppByValue() {
        let app = makeApp(canUninstall: true, name: "MyApp", bundleID: "com.test.myapp")
        let plan = builder.build(for: app, leftovers: [])
        XCTAssertEqual(plan.app.bundleIdentifier, "com.test.myapp")
        XCTAssertEqual(plan.app.appURL, app.appURL)
    }

    func test_planIDIsUnique() {
        let app = makeApp(canUninstall: true)
        let p1 = builder.build(for: app, leftovers: [])
        let p2 = builder.build(for: app, leftovers: [])
        XCTAssertNotEqual(p1.id, p2.id)
    }

    func test_createdAtRecent() {
        let before = Date()
        let plan = builder.build(for: makeApp(canUninstall: true), leftovers: [])
        let after = Date()
        XCTAssertGreaterThanOrEqual(plan.createdAt.timeIntervalSince1970, before.timeIntervalSince1970)
        XCTAssertLessThanOrEqual(plan.createdAt.timeIntervalSince1970, after.timeIntervalSince1970)
    }

    // MARK: - Compound scenarios

    func test_realisticPlan_bundlePlusSafePlusProtected() {
        // Realistic uninstall: Chrome → bundle + Chrome cache (safe) + Google shared dir (protected)
        let chrome = makeApp(canUninstall: true, size: 350_000_000,
                             name: "Google Chrome", bundleID: "com.google.Chrome")
        let leftovers = [
            leftover(size: 50_000_000, type: .cache, risk: .safe, selected: true, name: "com.google.Chrome"),
            leftover(size: 20_000_000, type: .applicationSupport, risk: .protected,
                     selected: false, name: "Google"),
            leftover(size: 4096, type: .preference, risk: .medium, selected: false,
                     name: "com.google.Chrome.plist"),
        ]
        let plan = builder.build(for: chrome, leftovers: leftovers)

        XCTAssertEqual(plan.items.count, 4, "bundle + 3 leftovers")
        XCTAssertEqual(plan.totalSize, 350_000_000 + 50_000_000 + 20_000_000 + 4096)
        XCTAssertEqual(plan.highestRiskLevel, .protected,
                       "Google shared dir bumps highest to protected")

        let bundle = plan.items.first { $0.type == .appBundle }
        XCTAssertNotNil(bundle)
        XCTAssertTrue(bundle?.defaultSelected ?? false)

        let cache = plan.items.first { $0.type == .cache }
        XCTAssertTrue(cache?.defaultSelected ?? false, "safe cache stays selected")

        let vendor = plan.items.first { $0.type == .applicationSupport }
        XCTAssertEqual(vendor?.riskLevel, .protected)
        XCTAssertFalse(vendor?.defaultSelected ?? true, "shared vendor not selected")

        // Auto-selected items (the ones that would actually be trashed if user
        // confirms the plan as-is)
        let autoSelected = plan.items.filter(\.defaultSelected)
        XCTAssertEqual(autoSelected.count, 2, "bundle + safe cache (2 items)")
    }
}
