import Foundation

struct AppBundleReader: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case notABundle(URL)
        case noInfoPlist(URL)
        case malformedInfoPlist(URL, reason: String)

        var errorDescription: String? {
            switch self {
            case .notABundle(let url):
                return "Not a .app bundle: \(url.path)"
            case .noInfoPlist(let url):
                return "Missing Contents/Info.plist: \(url.path)"
            case .malformedInfoPlist(let url, let reason):
                return "Malformed Info.plist at \(url.path): \(reason)"
            }
        }
    }

    init() {}

    /// Reads bundle metadata WITHOUT computing size. ~ms per app — used by the
    /// fast first pass in `InstalledAppScanner.scanMetadata()` so the list
    /// renders before any size has been walked. Size is filled in later via a
    /// separate, parallel pass.
    func readMetadata(at url: URL) throws -> InstalledApp {
        guard url.pathExtension == "app" else {
            throw Failure.notABundle(url)
        }

        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")

        let data: Data
        do {
            data = try Data(contentsOf: infoPlistURL)
        } catch {
            throw Failure.noInfoPlist(url)
        }

        let plist: [String: Any]
        do {
            let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = obj as? [String: Any] else {
                throw Failure.malformedInfoPlist(url, reason: "Info.plist root is not a dictionary")
            }
            plist = dict
        } catch let f as Failure {
            throw f
        } catch {
            throw Failure.malformedInfoPlist(url, reason: error.localizedDescription)
        }

        let bundleId = plist["CFBundleIdentifier"] as? String
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
        let executable = plist["CFBundleExecutable"] as? String
        let isSystem = Self.isSystemApp(url: url, bundleID: bundleId)
        let isFromMAS = Self.isMacAppStoreApp(at: url)

        return InstalledApp(
            id: UUID(),
            appURL: url,
            name: name,
            bundleIdentifier: bundleId,
            version: version,
            executableName: executable,
            size: 0,
            isSystemApp: isSystem,
            canUninstall: !isSystem,
            isFromAppStore: isFromMAS
        )
    }

    /// Reads metadata AND computes bundle size. Kept for callers (and tests)
    /// that need a fully-populated `InstalledApp` synchronously.
    func read(at url: URL) throws -> InstalledApp {
        let metadata = try readMetadata(at: url)
        return metadata.withSize(Self.computeBundleSize(at: url))
    }

    /// True iff this `.app` is a built-in / OS-managed system app that the
    /// user must not be allowed to uninstall.
    ///
    /// Path-only check (after symlink resolution):
    /// - `/System/...`     — sealed system volume (everything under SSV)
    /// - `/Library/Apple/` — Apple-managed support content
    ///
    /// Bundle ID is NOT used here, even for `com.apple.*` prefixes. Many
    /// Apple-authored apps install into `/Applications/` and are
    /// user-removable: Xcode (`com.apple.dt.Xcode`), GarageBand, iMovie,
    /// Pages (`com.apple.iWork.Pages`), Numbers, Keynote, Final Cut Pro,
    /// Logic Pro, Compressor, Motion, Apple Configurator, etc. They ship
    /// with `com.apple.*` IDs from the Mac App Store but are not part of
    /// the OS — flagging them as system would silently hide them from the
    /// Applications list and remove the Uninstall button.
    ///
    /// Apple's true system apps that historically appeared in `/Applications/`
    /// (Safari, Mail, Photos) are now symlinks into
    /// `/System/Cryptexes/.../System/Applications/`. `resolvingSymlinksInPath()`
    /// follows them, so the `/System/` prefix check catches them too.
    ///
    /// The `bundleID` parameter is kept for future layered checks
    /// (Docs/uninstaller.md → 4-layer protection): a curated denylist (Layer 4)
    /// for known historically-placed Apple apps, and a codesign-based check
    /// (Layer 3). Neither is implemented yet.
    static func isSystemApp(url: URL, bundleID: String?) -> Bool {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath().path
        if resolved.hasPrefix("/System/") { return true }
        if resolved.hasPrefix("/Library/Apple/") { return true }
        _ = bundleID
        return false
    }

    /// Mac App Store installs ship a receipt at
    /// `<bundle>/Contents/_MASReceipt/receipt`. Apple has required this since
    /// MAS launch; receipt-less bundles in `/Applications` are sideloaded
    /// (.dmg drag-installs, homebrew cask, downloaded zips, dev builds).
    ///
    /// We only check for file existence — we don't parse, verify, or trust
    /// the receipt contents. The presence is enough to classify the *source*;
    /// receipt validation would be cargo-cult for a non-MAS app (we're not
    /// enforcing licensing).
    static func isMacAppStoreApp(at url: URL) -> Bool {
        let receipt = url
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("_MASReceipt", isDirectory: true)
            .appendingPathComponent("receipt")
        return FileManager.default.fileExists(atPath: receipt.path)
    }

    /// Recursively walks the bundle summing `totalFileAllocatedSize`. Slow for
    /// big bundles (Xcode: seconds, many syscalls) — call off the main actor
    /// and in parallel with other bundles via `InstalledAppScanner.sizeStream`.
    static func computeBundleSize(at url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        for case let item as URL in enumerator {
            if Task.isCancelled { return total }
            let values = try? item.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
            ])
            if values?.isSymbolicLink == true { continue }
            if values?.isRegularFile == true {
                total += Int64(values?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}
