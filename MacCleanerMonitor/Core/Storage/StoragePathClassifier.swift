import Foundation

/// Maps a filesystem URL onto a `StorageCategory`. Pure / synchronous /
/// injectable home directory — no FileManager probing, no IO, safe to call from
/// any actor.
///
/// Classification is path-prefix based and biased toward the more specific
/// rules: developer caches under `~/Library` win over the generic
/// `.systemData` bucket; iCloud Drive and Photos under `~/Library` win over
/// `.systemData`; etc.
///
/// Symlinks are resolved first so a symlinked `~/Library/Mobile Documents` in
/// `/tmp` still classifies as iCloud Drive, not as `.unknown`. Unknown paths
/// fall through to `.unknown` rather than being silently absorbed by
/// `.systemData` — the test suite asserts on this so coverage gaps are
/// loud, not silent.
struct StoragePathClassifier: Sendable {
    let homeDirectory: URL

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory.standardizedFileURL.resolvingSymlinksInPath()
    }

    func classify(_ url: URL) -> StorageCategory {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = homeDirectory.path

        // Order matters: more specific rules first.

        if Self.isMacOSSystem(path: path) { return .macOSSystem }

        if Self.isApplications(path: path, home: home) { return .applications }

        if Self.isDeveloper(path: path, home: home) { return .developer }

        if Self.isTrash(path: path, home: home) { return .trash }

        if Self.isShared(path: path, home: home) { return .shared }

        if Self.isSystemData(path: path, home: home) { return .systemData }

        return .unknown
    }

    // MARK: - Rules

    /// `/` and `/System/*` are the read-only sealed system volume. `/Library/Apple/`
    /// is Apple-managed support content treated as system by macOS.
    private static func isMacOSSystem(path: String) -> Bool {
        if path == "/System" || path.hasPrefix("/System/") { return true }
        if path.hasPrefix("/Library/Apple/") || path == "/Library/Apple" { return true }
        return false
    }

    private static func isApplications(path: String, home: String) -> Bool {
        if path == "/Applications" || path.hasPrefix("/Applications/") { return true }
        if path == "\(home)/Applications" || path.hasPrefix("\(home)/Applications/") { return true }
        return false
    }

    /// Developer tooling and language-runtime caches.
    ///
    /// Listed exhaustively (not regex) so each rule is greppable and the
    /// classifier remains O(1) per check. The list is intentionally
    /// inclusive — when we're unsure whether a dir is "developer" or
    /// generic "system data", err toward `.developer` so the Dashboard's
    /// developer slice is honest.
    private static func isDeveloper(path: String, home: String) -> Bool {
        let prefixes: [String] = [
            "\(home)/Library/Developer/",
            "\(home)/Library/Caches/com.apple.dt.Xcode",
            "\(home)/Library/Caches/com.apple.dt.",
            "\(home)/Library/Caches/CocoaPods",
            "\(home)/Library/Caches/org.swift.swiftpm",
            "\(home)/Library/Containers/com.docker.docker",
            "\(home)/.gradle",
            "\(home)/.m2",
            "\(home)/.npm",
            "\(home)/.yarn",
            "\(home)/.pnpm-store",
            "\(home)/.cargo",
            "\(home)/.rustup",
            "\(home)/.gem",
            "\(home)/.pyenv",
            "\(home)/.nvm",
            "\(home)/.deno",
            "\(home)/.bun",
            "\(home)/.go",
            "\(home)/go/pkg",
        ]
        return prefixes.contains { path == String($0.dropLast()) || path.hasPrefix($0) }
    }

    private static func isTrash(path: String, home: String) -> Bool {
        if path == "\(home)/.Trash" || path.hasPrefix("\(home)/.Trash/") { return true }
        // Per-volume trash: `/Volumes/<v>/.Trashes/<uid>/...` or `/.Trashes/...`
        if path.contains("/.Trashes/") || path.hasSuffix("/.Trashes") { return true }
        return false
    }

    /// `/Users/Shared` and any other user's home (paths under `/Users/` that
    /// are not the current user's home).
    private static func isShared(path: String, home: String) -> Bool {
        if path == "/Users/Shared" || path.hasPrefix("/Users/Shared/") { return true }
        if path == "/Users" { return false }
        guard path.hasPrefix("/Users/") else { return false }
        // Strip `/Users/` and check if the next segment is the current user.
        let tail = path.dropFirst("/Users/".count)
        let homeUser = (home as NSString).lastPathComponent
        if tail == homeUser || tail.hasPrefix("\(homeUser)/") { return false }
        return true
    }

    /// Generic system / user-library data. Catches everything under `/Library`,
    /// `/private`, `/var`, and `~/Library` that wasn't claimed by a more
    /// specific rule.
    private static func isSystemData(path: String, home: String) -> Bool {
        if path == "/Library" || path.hasPrefix("/Library/") { return true }
        if path == "/private" || path.hasPrefix("/private/") { return true }
        if path == "/var" || path.hasPrefix("/var/") { return true }
        if path == "/usr" || path.hasPrefix("/usr/") { return true }
        if path == "/opt" || path.hasPrefix("/opt/") { return true }
        if path == "/etc" || path.hasPrefix("/etc/") { return true }
        if path == "\(home)/Library" || path.hasPrefix("\(home)/Library/") { return true }
        return false
    }
}
