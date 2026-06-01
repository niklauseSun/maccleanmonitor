import Foundation

struct InstalledApp: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let appURL: URL
    let name: String
    let bundleIdentifier: String?
    let version: String?
    let executableName: String?
    let size: Int64
    let isSystemApp: Bool
    let canUninstall: Bool
    /// True iff the bundle contains `Contents/_MASReceipt/receipt` — Apple's
    /// mandatory marker for Mac App Store installs. Side-loaded apps (.dmg
    /// drag-installs, homebrew cask, dev builds) lack the receipt.
    let isFromAppStore: Bool

    /// Default `isFromAppStore = false` so existing call sites (tests, fixtures,
    /// preview data) keep compiling. Real reads from disk go through
    /// `AppBundleReader.readMetadata` which sets the flag explicitly.
    init(
        id: UUID,
        appURL: URL,
        name: String,
        bundleIdentifier: String?,
        version: String?,
        executableName: String?,
        size: Int64,
        isSystemApp: Bool,
        canUninstall: Bool,
        isFromAppStore: Bool = false
    ) {
        self.id = id
        self.appURL = appURL
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.executableName = executableName
        self.size = size
        self.isSystemApp = isSystemApp
        self.canUninstall = canUninstall
        self.isFromAppStore = isFromAppStore
    }

    /// Apple-bundled system apps don't have a MAS receipt but are obviously
    /// trustworthy. This is the "show in the default Applications list" filter.
    var isFromTrustedSource: Bool {
        isFromAppStore || isSystemApp
    }

    /// Returns a copy with `size` replaced. Used by the scanner's two-phase
    /// load: metadata first (size=0), then sizes filled in asynchronously.
    func withSize(_ newSize: Int64) -> InstalledApp {
        InstalledApp(
            id: id,
            appURL: appURL,
            name: name,
            bundleIdentifier: bundleIdentifier,
            version: version,
            executableName: executableName,
            size: newSize,
            isSystemApp: isSystemApp,
            canUninstall: canUninstall,
            isFromAppStore: isFromAppStore
        )
    }
}
