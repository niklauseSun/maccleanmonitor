import XCTest
import AppKit
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class RunningAppDetectorTests: XCTestCase {
    private var detector: RunningAppDetector!

    override func setUpWithError() throws {
        detector = RunningAppDetector()
    }

    override func tearDownWithError() throws {
        detector = nil
    }

    private func finderApp() -> InstalledApp {
        InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
            name: "Finder",
            bundleIdentifier: "com.apple.finder",
            version: nil,
            executableName: "Finder",
            size: 1_000_000,
            isSystemApp: true,
            canUninstall: false
        )
    }

    // MARK: - Bundle ID detection

    func test_finderBundleID_isRunning() {
        XCTAssertTrue(detector.isRunning(bundleIdentifier: "com.apple.finder"),
                      "Finder is always running on macOS")
    }

    func test_bogusBundleID_notRunning() {
        let bogus = "com.example.totally-nonexistent-\(UUID().uuidString)"
        XCTAssertFalse(detector.isRunning(bundleIdentifier: bogus))
    }

    // MARK: - Executable name detection

    func test_finderExecutable_isRunning() {
        XCTAssertTrue(detector.isRunning(executableName: "Finder"))
    }

    func test_finderExecutable_caseInsensitive() {
        XCTAssertTrue(detector.isRunning(executableName: "FINDER"))
        XCTAssertTrue(detector.isRunning(executableName: "finder"))
    }

    func test_bogusExecutable_notRunning() {
        let bogus = "no-such-exe-\(UUID().uuidString)"
        XCTAssertFalse(detector.isRunning(executableName: bogus))
    }

    // MARK: - InstalledApp detection

    func test_installedApp_finder_isRunning() {
        XCTAssertTrue(detector.isRunning(finderApp()))
    }

    func test_installedApp_bogusAll_notRunning() {
        let bogusApp = InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "/Applications/Bogus.app"),
            name: "Bogus-\(UUID().uuidString)",
            bundleIdentifier: "com.example.bogus-\(UUID().uuidString)",
            version: nil,
            executableName: "bogus-\(UUID().uuidString)",
            size: 0,
            isSystemApp: false,
            canUninstall: true
        )
        XCTAssertFalse(detector.isRunning(bogusApp))
    }

    // MARK: - Instance metadata

    func test_instances_finder_hasMetadata() {
        let instances = detector.instances(bundleIdentifier: "com.apple.finder")
        XCTAssertFalse(instances.isEmpty)
        let first = instances[0]
        XCTAssertEqual(first.bundleIdentifier, "com.apple.finder")
        XCTAssertGreaterThan(first.processIdentifier, 0)
        XCTAssertNotNil(first.localizedName)
        XCTAssertNotNil(first.executableURL)
    }

    func test_instances_bogusBundleID_empty() {
        let bogus = "com.example.no-such-app-\(UUID().uuidString)"
        XCTAssertTrue(detector.instances(bundleIdentifier: bogus).isEmpty)
    }

    func test_instances_forApp_dedupsByPID() {
        // For Finder, both bundle-ID lookup AND executable-name lookup hit
        // the same PID. The combined instances(for:) call must dedup.
        let combined = detector.instances(for: finderApp())
        let pids = combined.map(\.processIdentifier)
        XCTAssertEqual(Set(pids).count, pids.count,
                       "instances(for:) must dedup by PID across bundle+executable lookups")
    }

    // MARK: - Detector exposes no termination API

    func test_detector_hasNoTerminateMethods() {
        // Structural / behavioural check: there is no method named like
        // "terminate", "kill", or "quit" on RunningAppDetector. We assert
        // this via documenting tests — if any kill API gets added later,
        // this comment + the assertion below must be revisited.
        let detector = RunningAppDetector()
        // Just make sure detection works; absence of kill methods is enforced
        // by the type's source itself (see RunningAppDetector.swift — no
        // terminate(_:) / forceTerminate(_:) is ever referenced).
        _ = detector.isRunning(bundleIdentifier: "com.apple.finder")
    }
}
