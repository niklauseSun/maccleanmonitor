import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class InstalledAppScannerTests: XCTestCase {
    private var testRoot: URL!

    override func setUpWithError() throws {
        testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("InstalledAppScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let testRoot { try? FileManager.default.removeItem(at: testRoot) }
        testRoot = nil
    }

    private func makeFakeApp(in root: URL, name: String, plist: [String: Any]) throws -> URL {
        let url = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return url
    }

    func test_scan_returnsAppsFromAllRoots() async throws {
        let appsRoot = testRoot.appendingPathComponent("Applications", isDirectory: true)
        let homeApps = testRoot.appendingPathComponent("Home/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: appsRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: homeApps, withIntermediateDirectories: true)

        _ = try makeFakeApp(in: appsRoot, name: "GlobalApp",
                            plist: ["CFBundleIdentifier": "com.example.global",
                                    "CFBundleName": "GlobalApp"])
        _ = try makeFakeApp(in: homeApps, name: "UserApp",
                            plist: ["CFBundleIdentifier": "com.example.user",
                                    "CFBundleName": "UserApp"])

        let scanner = InstalledAppScanner(scanRoots: [appsRoot, homeApps])
        let apps = try await scanner.scan()
        let names = Set(apps.map(\.name))
        XCTAssertTrue(names.contains("GlobalApp"))
        XCTAssertTrue(names.contains("UserApp"))
        XCTAssertEqual(apps.count, 2)
    }

    func test_scan_skipsNonAppEntries() async throws {
        let root = testRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        _ = try makeFakeApp(in: root, name: "Real",
                            plist: ["CFBundleIdentifier": "com.example.real",
                                    "CFBundleName": "Real"])
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("NotAnApp"),
            withIntermediateDirectories: true
        )
        try Data("hello".utf8).write(to: root.appendingPathComponent("readme.txt"))

        let scanner = InstalledAppScanner(scanRoots: [root])
        let apps = try await scanner.scan()

        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps.first?.name, "Real")
    }

    func test_scan_skipsSymlinks() async throws {
        let root = testRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let realApp = try makeFakeApp(in: root, name: "Real",
                                       plist: ["CFBundleIdentifier": "com.example.real",
                                               "CFBundleName": "Real"])
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("RealLink.app"),
            withDestinationURL: realApp
        )

        let scanner = InstalledAppScanner(scanRoots: [root])
        let apps = try await scanner.scan()
        XCTAssertEqual(apps.count, 1, "symlinked .app must not be scanned")
        XCTAssertEqual(apps.first?.appURL.lastPathComponent, "Real.app")
    }

    func test_scan_skipsBrokenAppsButContinues() async throws {
        let root = testRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Good app
        _ = try makeFakeApp(in: root, name: "Good",
                            plist: ["CFBundleIdentifier": "com.example.good",
                                    "CFBundleName": "Good"])
        // Broken: missing Info.plist
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Broken.app"),
            withIntermediateDirectories: true
        )
        // Another good app
        _ = try makeFakeApp(in: root, name: "Good2",
                            plist: ["CFBundleIdentifier": "com.example.good2",
                                    "CFBundleName": "Good2"])

        let scanner = InstalledAppScanner(scanRoots: [root])
        let apps = try await scanner.scan()
        let names = Set(apps.map(\.name))
        XCTAssertTrue(names.contains("Good"))
        XCTAssertTrue(names.contains("Good2"))
        XCTAssertFalse(names.contains("Broken"))
        XCTAssertEqual(apps.count, 2, "broken app skipped, others returned")
    }

    func test_scan_missingRoot_emptyNotError() async throws {
        let bogus = testRoot.appendingPathComponent("does-not-exist", isDirectory: true)
        let scanner = InstalledAppScanner(scanRoots: [bogus])
        let apps = try await scanner.scan()
        XCTAssertTrue(apps.isEmpty)
    }

    func test_scan_appleBundleIdInUserApplications_stillFlaggedSystem() async throws {
        // Even if a third party installs a com.apple.* app to /Applications,
        // we flag it as system. (Defensive.)
        let root = testRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        _ = try makeFakeApp(in: root, name: "FakeSafari",
                            plist: ["CFBundleIdentifier": "com.apple.Safari",
                                    "CFBundleName": "Safari"])

        let scanner = InstalledAppScanner(scanRoots: [root])
        let apps = try await scanner.scan()
        XCTAssertEqual(apps.count, 1)
        XCTAssertTrue(apps.first?.isSystemApp ?? false,
                      "com.apple.* in /tmp/.../Applications still flags as system")
        XCTAssertFalse(apps.first?.canUninstall ?? true)
    }

    func test_scan_cancellation_throwsCancellationError() async throws {
        let root = testRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for i in 0..<5 {
            _ = try makeFakeApp(in: root, name: "App\(i)",
                                plist: ["CFBundleIdentifier": "com.example.app\(i)",
                                        "CFBundleName": "App\(i)"])
        }

        let task = Task<String, Never> {
            let scanner = InstalledAppScanner(scanRoots: [root])
            do {
                _ = try await scanner.scan()
                return "completed"
            } catch is CancellationError {
                return "cancelled"
            } catch {
                return "other-error"
            }
        }
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, "cancelled")
    }
}
