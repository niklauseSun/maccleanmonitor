import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class StoragePathClassifierTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/Users/alice")
    private var classifier: StoragePathClassifier!

    override func setUp() {
        super.setUp()
        classifier = StoragePathClassifier(homeDirectory: home)
    }

    private func classify(_ path: String) -> StorageCategory {
        classifier.classify(URL(fileURLWithPath: path))
    }

    // MARK: - Applications

    func test_appsBundle_inSystemApplications_isApplications() {
        // Don't use a real app name like Safari — those are symlinked into
        // `/System/Cryptexes/...` on modern macOS, so `resolvingSymlinksInPath()`
        // would resolve them to a `.macOSSystem` path and the test would lie
        // about what the classifier actually does for non-system apps.
        XCTAssertEqual(classify("/Applications/MyFakeUserApp.app"), .applications)
    }

    func test_appsBundle_inUserApplications_isApplications() {
        XCTAssertEqual(classify("/Users/alice/Applications/MyTool.app"), .applications)
    }

    func test_applicationsRootItself_isApplications() {
        XCTAssertEqual(classify("/Applications"), .applications)
    }

    // MARK: - Developer

    func test_xcodeDerivedData_isDeveloper() {
        XCTAssertEqual(
            classify("/Users/alice/Library/Developer/Xcode/DerivedData/Foo-abc/Build"),
            .developer
        )
    }

    func test_iosDeviceSupport_isDeveloper() {
        XCTAssertEqual(
            classify("/Users/alice/Library/Developer/Xcode/iOS DeviceSupport/17.0"),
            .developer
        )
    }

    func test_swiftPMCache_isDeveloper() {
        XCTAssertEqual(
            classify("/Users/alice/Library/Caches/org.swift.swiftpm/repositories"),
            .developer
        )
    }

    func test_cocoaPodsCache_isDeveloper() {
        XCTAssertEqual(
            classify("/Users/alice/Library/Caches/CocoaPods/Pods"),
            .developer
        )
    }

    func test_dockerContainer_isDeveloper() {
        XCTAssertEqual(
            classify("/Users/alice/Library/Containers/com.docker.docker/Data"),
            .developer
        )
    }

    func test_npmCache_isDeveloper() {
        XCTAssertEqual(classify("/Users/alice/.npm/_cacache"), .developer)
    }

    func test_gradleCache_isDeveloper() {
        XCTAssertEqual(classify("/Users/alice/.gradle/caches"), .developer)
    }

    func test_cargoCache_isDeveloper() {
        XCTAssertEqual(classify("/Users/alice/.cargo/registry"), .developer)
    }

    func test_goModuleCache_isDeveloper() {
        XCTAssertEqual(classify("/Users/alice/go/pkg/mod"), .developer)
    }

    // MARK: - Trash

    func test_userTrash_isTrash() {
        XCTAssertEqual(classify("/Users/alice/.Trash/oldfile.bin"), .trash)
    }

    func test_userTrashRoot_isTrash() {
        XCTAssertEqual(classify("/Users/alice/.Trash"), .trash)
    }

    func test_volumeTrash_isTrash() {
        XCTAssertEqual(classify("/Volumes/External/.Trashes/501/dump.bin"), .trash)
    }

    // MARK: - Other Users & Shared

    func test_usersShared_isShared() {
        XCTAssertEqual(classify("/Users/Shared/Database"), .shared)
    }

    func test_otherUserHome_isShared() {
        XCTAssertEqual(classify("/Users/bob/Documents/report.pdf"), .shared)
    }

    func test_currentUserHome_isNotShared() {
        // ~/Documents is currently `.unknown` (not bucketed) — but it MUST NOT
        // fall through into `.shared`. This is the regression guard.
        XCTAssertNotEqual(classify("/Users/alice/Documents/report.pdf"), .shared)
    }

    // MARK: - System Data

    func test_systemLibrary_isSystemData() {
        XCTAssertEqual(classify("/Library/Caches/something"), .systemData)
    }

    func test_userLibraryCaches_genericPath_isSystemData() {
        // ~/Library/Caches/<random vendor> not matching dev rules
        XCTAssertEqual(
            classify("/Users/alice/Library/Caches/com.example.unrelated"),
            .systemData
        )
    }

    func test_varFolders_isSystemData() {
        XCTAssertEqual(classify("/var/folders/aa/bb/T/temp.dat"), .systemData)
    }

    func test_privateVar_isSystemData() {
        XCTAssertEqual(classify("/private/var/log/system.log"), .systemData)
    }

    // MARK: - macOS (sealed system volume)

    func test_systemRoot_isMacOSSystem() {
        XCTAssertEqual(classify("/System/Library/Frameworks/Foo.framework"), .macOSSystem)
    }

    func test_libraryApple_isMacOSSystem() {
        XCTAssertEqual(classify("/Library/Apple/System/Library/SomeFile"), .macOSSystem)
    }

    // MARK: - Precedence (more specific rule wins)

    func test_devCacheUnderUserLibrary_beatsSystemData() {
        // ~/Library/Developer/... could also match the generic ~/Library/
        // systemData rule. Developer must win.
        let category = classify("/Users/alice/Library/Developer/Xcode/Archives/foo")
        XCTAssertEqual(category, .developer)
    }

    func test_dockerContainerUnderUserLibrary_beatsSystemData() {
        let category = classify("/Users/alice/Library/Containers/com.docker.docker/Data")
        XCTAssertEqual(category, .developer)
    }

    func test_libraryAppleUnderSystemLibrary_isMacOSSystemNotSystemData() {
        // `/Library/Apple/...` could match `/Library/` systemData. macOSSystem wins.
        XCTAssertEqual(classify("/Library/Apple/usr/libexec"), .macOSSystem)
    }

    // MARK: - Unknown fallback

    func test_homeDocuments_currentlyUnknown() {
        // Documented coverage gap: per-user data (~/Documents, ~/Desktop,
        // ~/Downloads, ~/Pictures, ~/Movies, ~/Music) is not yet bucketed.
        // This test pins that gap so it's a visible decision, not silent
        // absorption into `.systemData` or `.shared`.
        XCTAssertEqual(classify("/Users/alice/Documents/report.pdf"), .unknown)
        XCTAssertEqual(classify("/Users/alice/Desktop/note.md"), .unknown)
        XCTAssertEqual(classify("/Users/alice/Downloads/x.zip"), .unknown)
        XCTAssertEqual(classify("/Users/alice/Pictures/photo.heic"), .unknown)
    }

    func test_completelyUnknownPath_isUnknown() {
        XCTAssertEqual(classify("/tmp/random/place"), .unknown)
    }

    // MARK: - All cases reachable

    func test_allCases_haveAtLeastOnePassingMapping() {
        // Sanity that every enum case is reachable from at least one
        // path the classifier can produce. If a future contributor adds a
        // case without mapping rules, this fails fast.
        let reachable: Set<StorageCategory> = [
            classify("/Applications/MyFakeUserApp.app"),
            classify("/Users/alice/Library/Developer/Xcode/DerivedData"),
            classify("/Users/alice/.Trash/x"),
            classify("/Users/Shared/db"),
            classify("/Library/Caches/x"),
            classify("/System/Library/x"),
            classify("/totally/foreign"),
        ]
        for category in StorageCategory.allCases {
            XCTAssertTrue(reachable.contains(category),
                          "StorageCategory.\(category.rawValue) is unreachable — add a mapping rule or a test fixture")
        }
    }
}
