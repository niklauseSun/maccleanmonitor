import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class AppBundleReaderTests: XCTestCase {
    private var testRoot: URL!
    private var reader: AppBundleReader!

    override func setUpWithError() throws {
        testRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppBundleReaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: true)
        reader = AppBundleReader()
    }

    override func tearDownWithError() throws {
        if let testRoot { try? FileManager.default.removeItem(at: testRoot) }
        testRoot = nil
        reader = nil
    }

    private func makeFakeApp(name: String,
                             plist: [String: Any],
                             executableSize: Int = 0) throws -> URL {
        let url = testRoot.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        if executableSize > 0, let exec = plist["CFBundleExecutable"] as? String {
            let macos = contents.appendingPathComponent("MacOS")
            try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
            try Data(count: executableSize).write(to: macos.appendingPathComponent(exec))
        }
        return url
    }

    // MARK: - Happy path

    func test_validApp_allFieldsExtracted() throws {
        let url = try makeFakeApp(name: "Regular", plist: [
            "CFBundleIdentifier": "com.example.regular",
            "CFBundleName": "Regular",
            "CFBundleDisplayName": "Regular App",
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "100",
            "CFBundleExecutable": "Regular",
        ], executableSize: 8192)

        let app = try reader.read(at: url)
        XCTAssertEqual(app.appURL, url)
        XCTAssertEqual(app.name, "Regular App", "display name takes precedence")
        XCTAssertEqual(app.bundleIdentifier, "com.example.regular")
        XCTAssertEqual(app.version, "1.2.3")
        XCTAssertEqual(app.executableName, "Regular")
        XCTAssertGreaterThan(app.size, 0)
        XCTAssertFalse(app.isSystemApp)
        XCTAssertTrue(app.canUninstall)
    }

    // MARK: - Name fallback chain

    func test_nameFallback_toCFBundleName() throws {
        let url = try makeFakeApp(name: "OnlyName", plist: [
            "CFBundleIdentifier": "com.example.name-only",
            "CFBundleName": "OnlyName Pretty",
            // no CFBundleDisplayName
        ])
        let app = try reader.read(at: url)
        XCTAssertEqual(app.name, "OnlyName Pretty")
    }

    func test_nameFallback_toBundleFilename() throws {
        let url = try makeFakeApp(name: "Bare", plist: [
            "CFBundleIdentifier": "com.example.bare",
            // no display name, no bundle name
        ])
        let app = try reader.read(at: url)
        XCTAssertEqual(app.name, "Bare", "falls back to .app filename without extension")
    }

    // MARK: - Version fallback

    func test_versionFallback_toCFBundleVersion() throws {
        let url = try makeFakeApp(name: "VerFallback", plist: [
            "CFBundleIdentifier": "com.example.ver",
            "CFBundleVersion": "999",
            // no CFBundleShortVersionString
        ])
        let app = try reader.read(at: url)
        XCTAssertEqual(app.version, "999")
    }

    func test_version_missing_isNil() throws {
        let url = try makeFakeApp(name: "NoVer", plist: [
            "CFBundleIdentifier": "com.example.nover",
        ])
        let app = try reader.read(at: url)
        XCTAssertNil(app.version)
    }

    // MARK: - Missing fields

    func test_missingBundleIdentifier_returnsNil() throws {
        let url = try makeFakeApp(name: "NoID", plist: [
            "CFBundleName": "NoID",
        ])
        let app = try reader.read(at: url)
        XCTAssertNil(app.bundleIdentifier)
        XCTAssertFalse(app.isSystemApp, "path is under temp dir → not system")
    }

    // MARK: - System app detection

    func test_appleBundleID_aloneIsNotSystem_xcodeRegression() throws {
        // Apple-authored apps installable into /Applications (Xcode, Pages,
        // Keynote, GarageBand, iMovie, Final Cut Pro, Logic Pro, …) all carry
        // `com.apple.*` bundle IDs and are user-removable. They MUST NOT be
        // flagged as system based on bundle ID alone. Path is the only signal.
        let url = try makeFakeApp(name: "FakeXcode", plist: [
            "CFBundleIdentifier": "com.apple.dt.Xcode",
            "CFBundleName": "Xcode",
        ])
        let app = try reader.read(at: url)
        XCTAssertFalse(app.isSystemApp,
                       "com.apple.* bundle ID in /Applications/ is NOT system — Xcode is removable")
        XCTAssertTrue(app.canUninstall,
                      "user must be allowed to uninstall Xcode-like Apple apps")
    }

    func test_isSystemApp_path_systemApplications() {
        XCTAssertTrue(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/System/Applications/Calculator.app"),
            bundleID: nil
        ))
    }

    func test_isSystemApp_path_systemLibrary() {
        XCTAssertTrue(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/System/Library/CoreServices/Foo.app"),
            bundleID: nil
        ))
    }

    func test_isSystemApp_path_libraryApple() {
        XCTAssertTrue(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/Library/Apple/SomeApp.app"),
            bundleID: nil
        ))
    }

    func test_isSystemApp_appleBundleID_inUserApplications_notFlagged() {
        // Xcode-like case: Apple bundle ID, but installed at /Applications/Xcode.app.
        // Path doesn't start with /System/ → not system, user can uninstall.
        XCTAssertFalse(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/Applications/Xcode.app"),
            bundleID: "com.apple.dt.Xcode"
        ))
    }

    func test_isSystemApp_thirdParty_notFlagged() {
        XCTAssertFalse(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/Applications/ThirdParty.app"),
            bundleID: "com.example.regular"
        ))
    }

    func test_isSystemApp_userApplications_notFlagged() {
        XCTAssertFalse(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/Users/foo/Applications/Local.app"),
            bundleID: "com.local.app"
        ))
    }

    // MARK: - Errors

    func test_notABundle_throws() {
        let url = testRoot.appendingPathComponent("not-an-app.txt")
        try? Data("hello".utf8).write(to: url)
        XCTAssertThrowsError(try reader.read(at: url)) { error in
            guard case AppBundleReader.Failure.notABundle = error else {
                return XCTFail("expected .notABundle, got \(error)")
            }
        }
    }

    func test_missingInfoPlist_throws() throws {
        let url = testRoot.appendingPathComponent("Broken.app", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        XCTAssertThrowsError(try reader.read(at: url)) { error in
            guard case AppBundleReader.Failure.noInfoPlist = error else {
                return XCTFail("expected .noInfoPlist, got \(error)")
            }
        }
    }

    func test_malformedInfoPlist_throws() throws {
        let url = testRoot.appendingPathComponent("Garbage.app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("Contents"),
            withIntermediateDirectories: true
        )
        try Data("not-a-plist".utf8).write(to: url.appendingPathComponent("Contents/Info.plist"))
        XCTAssertThrowsError(try reader.read(at: url)) { error in
            guard case AppBundleReader.Failure.malformedInfoPlist = error else {
                return XCTFail("expected .malformedInfoPlist, got \(error)")
            }
        }
    }

    // MARK: - Mac App Store detection

    func test_isMacAppStoreApp_receiptPresent_returnsTrue() throws {
        let url = try makeFakeApp(name: "FromStore", plist: [
            "CFBundleIdentifier": "com.example.fromstore",
            "CFBundleName": "FromStore",
        ])
        let receiptDir = url.appendingPathComponent("Contents/_MASReceipt", isDirectory: true)
        try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
        try Data("fake-receipt-bytes".utf8).write(to: receiptDir.appendingPathComponent("receipt"))

        XCTAssertTrue(AppBundleReader.isMacAppStoreApp(at: url))
    }

    func test_isMacAppStoreApp_noReceipt_returnsFalse() throws {
        let url = try makeFakeApp(name: "Sideloaded", plist: [
            "CFBundleIdentifier": "com.example.sideloaded",
        ])
        XCTAssertFalse(AppBundleReader.isMacAppStoreApp(at: url))
    }

    func test_isMacAppStoreApp_receiptDirWithoutFile_returnsFalse() throws {
        // Empty `_MASReceipt/` dir with no `receipt` file inside is NOT a MAS install.
        let url = try makeFakeApp(name: "Half", plist: ["CFBundleIdentifier": "com.example.half"])
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("Contents/_MASReceipt", isDirectory: true),
            withIntermediateDirectories: true
        )
        XCTAssertFalse(AppBundleReader.isMacAppStoreApp(at: url))
    }

    func test_readMetadata_setsIsFromAppStore_whenReceiptPresent() throws {
        let url = try makeFakeApp(name: "FromStore", plist: [
            "CFBundleIdentifier": "com.example.fromstore",
            "CFBundleName": "FromStore",
            "CFBundleShortVersionString": "1.0",
        ])
        let receiptDir = url.appendingPathComponent("Contents/_MASReceipt", isDirectory: true)
        try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
        try Data(count: 8).write(to: receiptDir.appendingPathComponent("receipt"))

        let app = try reader.readMetadata(at: url)
        XCTAssertTrue(app.isFromAppStore)
        XCTAssertTrue(app.isFromTrustedSource, "MAS apps are trusted")
    }

    func test_readMetadata_isFromAppStoreFalse_whenNoReceipt() throws {
        let url = try makeFakeApp(name: "Sideloaded", plist: [
            "CFBundleIdentifier": "com.example.sideloaded",
            "CFBundleName": "Sideloaded",
        ])
        let app = try reader.readMetadata(at: url)
        XCTAssertFalse(app.isFromAppStore)
        XCTAssertFalse(app.isFromTrustedSource,
                       "sideloaded non-system non-MAS app is NOT trusted by default")
    }

    func test_systemApp_isTrustedEvenWithoutReceipt() throws {
        // A real system app (path under /System/) has no MAS receipt but is
        // still trusted. We exercise this by calling the path-based detector
        // directly with a /System/ URL — we can't create a fake bundle there
        // from a test (no permissions), so this verifies the contract via
        // the static detector + the InstalledApp model.
        XCTAssertTrue(AppBundleReader.isSystemApp(
            url: URL(fileURLWithPath: "/System/Applications/FakeCalculator.app"),
            bundleID: "com.apple.calculator"
        ))
        let synthetic = InstalledApp(
            id: UUID(),
            appURL: URL(fileURLWithPath: "/System/Applications/FakeCalculator.app"),
            name: "FakeCalculator",
            bundleIdentifier: "com.apple.calculator",
            version: "1.0",
            executableName: nil,
            size: 0,
            isSystemApp: true,
            canUninstall: false,
            isFromAppStore: false
        )
        XCTAssertFalse(synthetic.isFromAppStore)
        XCTAssertTrue(synthetic.isFromTrustedSource,
                      "system apps are trusted via isSystemApp, not isFromAppStore")
    }
}
