import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class PathGuardTests: XCTestCase {
    private var testHome: URL!
    private var pathGuard: PathGuard!

    override func setUpWithError() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PathGuardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        testHome = temp.standardizedFileURL.resolvingSymlinksInPath()
        pathGuard = PathGuard(homeDirectory: testHome)
    }

    override func tearDownWithError() throws {
        if let testHome {
            try? FileManager.default.removeItem(at: testHome)
        }
        testHome = nil
        pathGuard = nil
    }

    // MARK: - System root paths are protected

    func test_root_isProtected() {
        let url = URL(fileURLWithPath: "/")
        XCTAssertTrue(pathGuard.isProtectedPath(url))
        XCTAssertFalse(pathGuard.canClean(url))
    }

    func test_systemRoots_areProtected() {
        for path in ["/System", "/System/Applications", "/System/Library",
                     "/Library", "/Library/Apple", "/Applications",
                     "/bin", "/sbin", "/usr", "/etc", "/var", "/private"] {
            let url = URL(fileURLWithPath: path)
            XCTAssertTrue(pathGuard.isProtectedPath(url), "expected protected: \(path)")
            XCTAssertFalse(pathGuard.canClean(url), "expected !canClean: \(path)")
        }
    }

    func test_systemSubtree_blockedForCleaning() {
        // Any descendant of /System, /bin, /sbin, /usr, /etc must be rejected.
        for path in ["/System/Applications/Calculator.app",
                     "/System/Library/Frameworks/Foo.framework",
                     "/bin/ls",
                     "/sbin/launchd",
                     "/usr/local/bin/foo",
                     "/etc/passwd",
                     "/etc/hosts"] {
            let url = URL(fileURLWithPath: path)
            XCTAssertFalse(pathGuard.canClean(url), "expected blocked: \(path)")
        }
    }

    func test_etcSymlinkResolution_blocked() {
        // /etc on macOS resolves to /private/etc. PathGuard resolves symlinks and
        // blocks the subtree on the resolved path as well.
        let url = URL(fileURLWithPath: "/etc/passwd")
        XCTAssertFalse(pathGuard.canClean(url))
    }

    // MARK: - User home root + protected user dirs

    func test_homeDirectoryItself_isProtected() {
        XCTAssertTrue(pathGuard.isProtectedPath(testHome))
        XCTAssertFalse(pathGuard.canClean(testHome))
    }

    func test_protectedUserDirs_areBlocked() {
        for sub in ["Library", "Documents", "Desktop", "Pictures",
                    "Movies", "Music", "Applications"] {
            let url = testHome.appendingPathComponent(sub)
            XCTAssertTrue(pathGuard.isProtectedPath(url), "expected protected: ~/\(sub)")
            XCTAssertFalse(pathGuard.canClean(url), "expected !canClean: ~/\(sub)")
        }
    }

    func test_descendantOfProtectedUserDir_isCleanable() {
        // A child file under ~/Library/Caches is allowed at the PathGuard layer
        // (the rule engine decides whether to actually clean it).
        let url = testHome.appendingPathComponent("Library/Caches/com.example/file.bin")
        XCTAssertFalse(pathGuard.isProtectedPath(url))
        XCTAssertTrue(pathGuard.canClean(url))
    }

    func test_unprotectedUserDir_isCleanable() {
        // ~/Downloads is intentionally not in the protected list per spec.
        let url = testHome.appendingPathComponent("Downloads/installer.dmg")
        XCTAssertTrue(pathGuard.canClean(url))
    }

    // MARK: - Parent traversal

    func test_parentTraversal_rejected() {
        let url = testHome.appendingPathComponent("Library/../../etc/passwd")
        XCTAssertTrue(pathGuard.isProtectedPath(url))
        XCTAssertFalse(pathGuard.canClean(url))
    }

    func test_parentTraversal_anyPosition_rejected() {
        let url = URL(fileURLWithPath: "/Users/somebody/../etc/passwd")
        XCTAssertFalse(pathGuard.canClean(url))
    }

    // MARK: - Temp paths pass

    func test_arbitraryTempFile_isCleanable() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PathGuardTests-allow-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: temp) }
        XCTAssertFalse(pathGuard.isProtectedPath(temp))
        XCTAssertTrue(pathGuard.canClean(temp))
    }

    func test_nestedTempDir_isCleanable() {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("PathGuardTests-deep/\(UUID().uuidString)/inner/file.txt")
        XCTAssertTrue(pathGuard.canClean(temp))
    }

    // MARK: - Uninstall — system apps blocked, user apps allowed

    func test_canUninstall_userAppInApplications_allowed() {
        let url = URL(fileURLWithPath: "/Applications/Foo.app")
        XCTAssertTrue(pathGuard.canUninstallApp(url))
    }

    func test_canUninstall_userAppInHomeApplications_allowed() {
        let url = testHome.appendingPathComponent("Applications/Foo.app")
        // ~/Applications/Foo.app — the parent ~/Applications is protected exactly,
        // but a specific .app inside is uninstallable.
        XCTAssertTrue(pathGuard.canUninstallApp(url))
    }

    func test_canUninstall_systemAppRejected() {
        let url = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        XCTAssertFalse(pathGuard.canUninstallApp(url))
    }

    func test_canUninstall_systemSubtreeRejected() {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/Foo.app")
        XCTAssertFalse(pathGuard.canUninstallApp(url))
    }

    func test_canUninstall_applicationsRootRejected() {
        XCTAssertFalse(pathGuard.canUninstallApp(URL(fileURLWithPath: "/Applications")))
        XCTAssertFalse(pathGuard.canUninstallApp(testHome.appendingPathComponent("Applications")))
    }

    func test_canUninstall_parentTraversalRejected() {
        let url = URL(fileURLWithPath: "/Applications/../System/Applications/Calculator.app")
        XCTAssertFalse(pathGuard.canUninstallApp(url))
    }

    // MARK: - Throws API mirrors Bool API

    func test_assertCanClean_throwsForProtected() {
        XCTAssertThrowsError(try pathGuard.assertCanClean(URL(fileURLWithPath: "/etc"))) { error in
            guard let err = error as? PathGuardError else {
                return XCTFail("expected PathGuardError, got \(error)")
            }
            switch err {
            case .protectedPath, .systemSubtree:
                break
            default:
                XCTFail("expected protected/systemSubtree, got \(err)")
            }
        }
    }

    func test_assertCanClean_doesNotThrowForUnprotected() throws {
        let url = testHome.appendingPathComponent("Library/Caches/com.example/file.bin")
        try pathGuard.assertCanClean(url)
    }

    func test_assertCanUninstallApp_throwsForSystem() {
        XCTAssertThrowsError(
            try pathGuard.assertCanUninstallApp(URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        )
    }
}
