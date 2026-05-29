import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class RuleEngineTests: XCTestCase {
    private var testHome: URL!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuleEngineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        if let testHome { try? FileManager.default.removeItem(at: testHome) }
        testHome = nil
    }

    // MARK: - Built-in rules

    func test_libraryLogs_classifiedAsLog() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Library/Logs/foo.log")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .log)
        XCTAssertEqual(result.riskLevel, .safe)
        XCTAssertTrue(result.defaultSelected)
    }

    func test_libraryCaches_classifiedAsCache() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Library/Caches/com.example/cache.bin")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .cache)
        XCTAssertEqual(result.riskLevel, .safe)
        XCTAssertTrue(result.defaultSelected)
    }

    func test_downloads_classifiedAsDownload_mediumRisk_notDefaultSelected() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Downloads/installer.dmg")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .download)
        XCTAssertEqual(result.riskLevel, .medium)
        XCTAssertFalse(result.defaultSelected)
    }

    func test_nodeModules_classifiedAsDeveloperCache() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("projects/myapp/node_modules/lodash/index.js")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .developerCache)
        XCTAssertEqual(result.riskLevel, .medium)
        XCTAssertFalse(result.defaultSelected)
    }

    func test_xcodeDerivedData_classifiedAsDeveloperCache() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Library/Developer/Xcode/DerivedData/MyApp-abc/Build/foo.o")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .developerCache)
        XCTAssertEqual(result.riskLevel, .medium)
    }

    func test_protectedDocuments_classifiedAsProtected() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Documents/résumé.pdf")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.riskLevel, .protected)
        XCTAssertFalse(result.defaultSelected)
    }

    func test_unknownPath_fallsThroughToUnknownHigh() {
        let engine = RuleEngine(homeDirectory: testHome)
        let url = URL(fileURLWithPath: "/opt/some-random-tool/data.bin")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .unknown)
        XCTAssertEqual(result.riskLevel, .high)
        XCTAssertFalse(result.defaultSelected)
    }

    func test_ruleOrder_specificOverridesGeneric() {
        // CocoaPods cache lives under Library/Caches but should be developerCache,
        // not generic cache.
        let engine = RuleEngine(homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Library/Caches/CocoaPods/Pods/Sources/foo.h")
        let result = engine.classify(url: url)
        XCTAssertEqual(result.category, .developerCache)
        XCTAssertFalse(result.defaultSelected)
    }

    // MARK: - Custom rules

    func test_customRule_pathPrefixMatch() {
        let custom = Rule(id: "test.scratch",
                          pathPrefix: "~/Scratch/",
                          category: .cache,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)
        let url = testHome.appendingPathComponent("Scratch/anything.tmp")
        XCTAssertEqual(engine.classify(url: url).category, .cache)
    }

    func test_customRule_fileExtension_caseInsensitive() {
        let custom = Rule(id: "test.dmg",
                          fileExtension: "DMG",
                          category: .download,
                          riskLevel: .medium,
                          defaultSelected: false)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)
        XCTAssertEqual(engine.classify(url: URL(fileURLWithPath: "/tmp/foo.dmg")).category, .download)
        XCTAssertEqual(engine.classify(url: URL(fileURLWithPath: "/tmp/foo.DMG")).category, .download)
        XCTAssertEqual(engine.classify(url: URL(fileURLWithPath: "/tmp/foo.txt")).category, .unknown)
    }

    func test_customRule_directoryName() {
        let custom = Rule(id: "test.cache-dir",
                          directoryName: "MyCache",
                          category: .cache,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)
        let url = URL(fileURLWithPath: "/tmp/something/MyCache/data.bin")
        XCTAssertEqual(engine.classify(url: url).category, .cache)
    }

    func test_customRule_includeRequiresAllPredicates() {
        let custom = Rule(id: "test.include",
                          pathPrefix: "~/work/",
                          include: [.fileExtension("log"), .directoryName("debug")],
                          category: .log,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)

        // All conditions satisfied → match
        let good = testHome.appendingPathComponent("work/proj/debug/run.log")
        XCTAssertEqual(engine.classify(url: good).category, .log)

        // Missing one of the includes → no match
        let missingDir = testHome.appendingPathComponent("work/proj/run.log")
        XCTAssertEqual(engine.classify(url: missingDir).category, .unknown)

        let missingExt = testHome.appendingPathComponent("work/proj/debug/run.txt")
        XCTAssertEqual(engine.classify(url: missingExt).category, .unknown)
    }

    func test_customRule_excludeBlocksMatch() {
        let custom = Rule(id: "test.exclude",
                          pathPrefix: "~/work/",
                          exclude: [.fileExtension("important")],
                          category: .cache,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)

        let blocked = testHome.appendingPathComponent("work/data.important")
        XCTAssertEqual(engine.classify(url: blocked).category, .unknown,
                       "exclude.fileExtension should block the rule")

        let allowed = testHome.appendingPathComponent("work/data.bin")
        XCTAssertEqual(engine.classify(url: allowed).category, .cache)
    }

    func test_customRule_excludeBeatsPathPrefix() {
        // The rule says "anything under ~/work/, but not under ~/work/keep/"
        let custom = Rule(id: "test.exclude2",
                          pathPrefix: "~/work/",
                          exclude: [.pathPrefix("~/work/keep/")],
                          category: .cache,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)

        XCTAssertEqual(engine.classify(url: testHome.appendingPathComponent("work/temp/data")).category, .cache)
        XCTAssertEqual(engine.classify(url: testHome.appendingPathComponent("work/keep/data")).category, .unknown)
    }

    func test_homeExpansion_resolvesTilde() {
        let custom = Rule(id: "test.tilde",
                          pathPrefix: "~",
                          category: .cache,
                          riskLevel: .safe,
                          defaultSelected: true)
        let engine = RuleEngine(rules: [custom], homeDirectory: testHome)
        XCTAssertEqual(engine.classify(url: testHome.appendingPathComponent("anything")).category, .cache)
        XCTAssertEqual(engine.classify(url: URL(fileURLWithPath: "/elsewhere/anything")).category, .unknown)
    }
}
