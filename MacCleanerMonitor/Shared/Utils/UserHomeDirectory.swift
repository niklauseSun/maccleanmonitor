import Foundation

extension URL {
    /// The current user's REAL home directory — `/Users/<user>/` — NOT the
    /// sandbox-faked container path (`~/Library/Containers/<bundleID>/Data/`)
    /// returned by `FileManager.default.homeDirectoryForCurrentUser` when
    /// running sandboxed.
    ///
    /// Why this exists: scanners need user-facing paths like
    /// `~/Library/Caches/<bundleID>`, `~/Library/Application Support/<bundleID>`,
    /// `~/Applications`. Those live under the real home regardless of whether
    /// our process is sandboxed or not. If `homeDirectoryForCurrentUser` returns
    /// the container path (when sandbox is on), every scanner sees an empty
    /// world — no caches, no leftovers, broken cache-size column, broken
    /// uninstall preview leftover list.
    ///
    /// `NSHomeDirectoryForUser(NSUserName())` resolves to `/Users/<user>` even
    /// from inside a sandboxed process. Whether the process can actually READ
    /// the path is a separate question (sandbox + TCC handle that) — but the
    /// path itself is correct.
    ///
    /// Always use this for default `homeDirectory` parameters in scanners /
    /// calculators; never use `FileManager.default.homeDirectoryForCurrentUser`
    /// directly.
    static var realUserHome: URL {
        if let path = NSHomeDirectoryForUser(NSUserName()), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
                .standardizedFileURL
                .resolvingSymlinksInPath()
        }
        // Defensive fallback — shouldn't happen on a normal macOS install.
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
