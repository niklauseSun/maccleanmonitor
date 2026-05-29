import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class RiskClassifierTests: XCTestCase {
    private var testHome: URL!
    private var classifier: RiskClassifier!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("RiskClassifierTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
        let engine = RuleEngine(homeDirectory: testHome)
        let pg = PathGuard(homeDirectory: testHome)
        classifier = RiskClassifier(ruleEngine: engine, pathGuard: pg)
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        testHome = nil
        classifier = nil
    }

    // MARK: - Built-in safe categories — selectable

    func test_cacheFile_selectable() {
        let url = testHome.appendingPathComponent("Library/Caches/com.example/file.bin")
        let r = classifier.classify(url: url)
        XCTAssertEqual(r.category, .cache)
        XCTAssertEqual(r.riskLevel, .safe)
        XCTAssertTrue(r.defaultSelected)
    }

    func test_logFile_selectable() {
        let url = testHome.appendingPathComponent("Library/Logs/foo.log")
        XCTAssertTrue(classifier.classify(url: url).defaultSelected)
    }

    // MARK: - Policy overrides

    func test_unknownFile_notDefaultSelected() {
        let url = URL(fileURLWithPath: "/opt/random/file.bin")
        let r = classifier.classify(url: url)
        XCTAssertEqual(r.category, .unknown)
        XCTAssertFalse(r.defaultSelected, "unknown must never be default-selected")
    }

    func test_highRisk_notDefaultSelected_evenWhenRuleSaysTrue() {
        // Custom rule that tries to default-select a high-risk file
        let aggressive = Rule(id: "aggressive",
                              pathPrefix: "~/risky/",
                              category: .cache,
                              riskLevel: .high,
                              defaultSelected: true)
        let engine = RuleEngine(rules: [aggressive], homeDirectory: testHome)
        let pg = PathGuard(homeDirectory: testHome)
        let cls = RiskClassifier(ruleEngine: engine, pathGuard: pg)

        let url = testHome.appendingPathComponent("risky/data.bin")
        let r = cls.classify(url: url)
        XCTAssertEqual(r.riskLevel, .high)
        XCTAssertFalse(r.defaultSelected, "high risk must never be default-selected")
    }

    func test_protectedRisk_notDefaultSelected_evenWhenRuleSaysTrue() {
        let aggressive = Rule(id: "aggressive.protected",
                              pathPrefix: "~/sacred/",
                              category: .cache,
                              riskLevel: .protected,
                              defaultSelected: true)
        let engine = RuleEngine(rules: [aggressive], homeDirectory: testHome)
        let pg = PathGuard(homeDirectory: testHome)
        let cls = RiskClassifier(ruleEngine: engine, pathGuard: pg)

        let url = testHome.appendingPathComponent("sacred/anything")
        let r = cls.classify(url: url)
        XCTAssertEqual(r.riskLevel, .protected)
        XCTAssertFalse(r.defaultSelected)
    }

    func test_unknownCategory_notDefaultSelected_evenWhenRuleSaysTrue() {
        let aggressive = Rule(id: "aggressive.unknown",
                              pathPrefix: "~/mystery/",
                              category: .unknown,
                              riskLevel: .safe,
                              defaultSelected: true)
        let engine = RuleEngine(rules: [aggressive], homeDirectory: testHome)
        let pg = PathGuard(homeDirectory: testHome)
        let cls = RiskClassifier(ruleEngine: engine, pathGuard: pg)

        let url = testHome.appendingPathComponent("mystery/data")
        XCTAssertFalse(cls.classify(url: url).defaultSelected,
                       "unknown category must never be default-selected")
    }

    // MARK: - PathGuard interaction

    func test_pathGuardProtected_overridesToProtected() {
        // testHome itself is the home root — PathGuard exact-protects it.
        let r = classifier.classify(url: testHome)
        XCTAssertEqual(r.riskLevel, .protected)
        XCTAssertFalse(r.defaultSelected)
    }

    func test_pathGuardProtected_userLibrary_overrides() {
        let url = testHome.appendingPathComponent("Library")
        let r = classifier.classify(url: url)
        XCTAssertEqual(r.riskLevel, .protected)
        XCTAssertFalse(r.defaultSelected)
    }

    func test_pathGuardProtected_documentsRoot_isProtected() {
        let url = testHome.appendingPathComponent("Documents")
        let r = classifier.classify(url: url)
        XCTAssertEqual(r.riskLevel, .protected)
        XCTAssertFalse(r.defaultSelected)
    }

    func test_mediumRisk_canStillBeDefaultSelected() {
        // Verify medium risk does NOT trigger the override (only unknown/high/protected do)
        let custom = Rule(id: "test.medium",
                          pathPrefix: "~/medium-test/",
                          category: .cache,
                          riskLevel: .medium,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)
        let pg = PathGuard(homeDirectory: testHome)
        let cls = RiskClassifier(ruleEngine: engine, pathGuard: pg)

        let url = testHome.appendingPathComponent("medium-test/file")
        let r = cls.classify(url: url)
        XCTAssertEqual(r.riskLevel, .medium)
        XCTAssertTrue(r.defaultSelected,
                      "medium risk honors rule's defaultSelected (only unknown/high/protected override)")
    }
}
