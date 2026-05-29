import Foundation

enum PathGuardError: Error, Sendable, Equatable {
    case invalidURL
    case emptyPath
    case parentTraversal
    case protectedPath(String)
    case systemSubtree(String)
    case systemApplicationsBundle(String)
}

struct PathGuard: Sendable {
    let homeDirectory: URL

    init(homeDirectory: URL? = nil) {
        let base = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        self.homeDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
    }

    func isProtectedPath(_ url: URL) -> Bool {
        guard let normalized = try? normalize(url) else { return true }
        return checkProtected(normalized) != nil
    }

    func canClean(_ url: URL) -> Bool {
        (try? assertCanClean(url)) != nil
    }

    func canUninstallApp(_ url: URL) -> Bool {
        (try? assertCanUninstallApp(url)) != nil
    }

    func assertCanClean(_ url: URL) throws {
        let normalized = try normalize(url)
        if let err = checkProtected(normalized) { throw err }
    }

    func assertCanUninstallApp(_ url: URL) throws {
        let normalized = try normalize(url)
        if let err = checkProtected(normalized) { throw err }
        if isUnderSystem(normalized) {
            throw PathGuardError.systemApplicationsBundle(normalized.path)
        }
    }

    private func normalize(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw PathGuardError.invalidURL }
        guard !url.path.isEmpty else { throw PathGuardError.emptyPath }
        if url.pathComponents.contains("..") {
            throw PathGuardError.parentTraversal
        }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private func checkProtected(_ url: URL) -> PathGuardError? {
        let path = url.path
        if protectedExactPaths.contains(path) {
            return .protectedPath(path)
        }
        for prefix in Self.subtreeProtectedPrefixes where path.hasPrefix(prefix) {
            return .systemSubtree(prefix)
        }
        for prefix in homeSubtreeProtectedPrefixes where path.hasPrefix(prefix) {
            return .systemSubtree(prefix)
        }
        return nil
    }

    private func isUnderSystem(_ url: URL) -> Bool {
        let p = url.path
        return p == "/System" || p.hasPrefix("/System/")
    }

    private var protectedExactPaths: Set<String> {
        let home = homeDirectory.path
        var paths: Set<String> = [
            "/",
            home,
            "/System",
            "/System/Applications",
            "/System/Library",
            "/Library",
            "/Library/Apple",
            "/Applications",
            "/bin",
            "/sbin",
            "/usr",
            "/etc",
            "/private/etc",
            "/var",
            "/private/var",
            "/private",
        ]
        // User personal-data roots.
        for sub in ["Library", "Documents", "Desktop", "Pictures", "Movies", "Music", "Applications"] {
            paths.insert("\(home)/\(sub)")
        }
        // Cloud-sync mount points: trashing anything inside cascades to
        // every device (iCloud) or another machine (Dropbox/OneDrive/Box).
        // Containers/Group Containers — sandbox state we should never blanket-touch.
        // Keychains — credential store, absolutely never.
        for sub in [
            "Library/Mobile Documents",   // iCloud Drive
            "Library/CloudStorage",        // 3rd-party sync (Dropbox, OneDrive, Box, Google Drive)
            "Library/Keychains",           // Keychain database files
            "Library/Containers",          // sandbox per-app data roots (delete by uninstall, not by cleaner)
            "Library/Group Containers",    // shared sandbox state across apps
        ] {
            paths.insert("\(home)/\(sub)")
        }
        return paths
    }

    /// Subtree prefixes — paths under these are entirely off-limits, no
    /// exceptions. Each entry must end in '/' so prefix-match works correctly.
    /// Add a new entry to both this list AND `protectedExactPaths` if the root
    /// itself should also be exact-blocked (e.g. `/etc` vs `/etc/`).
    private static let subtreeProtectedPrefixes: [String] = [
        "/System/",
        "/Library/Apple/",          // Apple-controlled vendor dir under /Library
        "/bin/",
        "/sbin/",
        "/usr/",
        "/etc/",
        "/private/etc/",
    ]

    /// Per-home subtree prefixes — computed because they include the user's
    /// home directory path. Same semantics as `subtreeProtectedPrefixes` but
    /// have to be derived at runtime from `homeDirectory`.
    private var homeSubtreeProtectedPrefixes: [String] {
        let home = homeDirectory.path
        return [
            "\(home)/Library/Mobile Documents/",
            "\(home)/Library/CloudStorage/",
            "\(home)/Library/Keychains/",
            // WeChat container — AGENTS.md / Docs/safety.md WeChat Rules:
            // never auto-delete Message DBs, never read chat content. Block
            // the whole container subtree pre-emptively so any future scanner
            // that traverses ~/Library/Containers/* has nothing to grab here.
            // Cleanup of WeChat-specific cache subdirs would need explicit
            // rule entries that override this; today they don't exist.
            "\(home)/Library/Containers/com.tencent.xinWeChat/",
        ]
    }
}
