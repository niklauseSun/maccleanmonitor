import Foundation

/// Computes per-app cache size and produces `UninstallItem`s for a focused
/// "clear cache" flow. Distinct from `LeftoverScanner` on purpose:
///
/// - `LeftoverScanner` is the broad sweeper used by the full uninstall flow.
///   It scans 9 `~/Library/*` locations and includes fuzzy / name / vendor
///   matches that may be high-risk or protected.
/// - `AppCacheCalculator` is the narrow, surgical lookup used by the
///   "Clear cache" row button. It only considers
///   `~/Library/Caches/<bundleIdentifier>` — the one location every macOS
///   sandboxed app uses for its own discardable data, and the one match
///   that is unambiguously safe and unambiguously *this app's*.
///
/// Anything more aggressive (fuzzy app-name match, vendor cache dirs,
/// HTTPStorages, WebKit) belongs in the full Uninstall flow with risk
/// review, not in a one-tap cache clear.
struct AppCacheCalculator: Sendable {
    let homeDirectory: URL

    /// Matches `InstalledAppScanner.sizeConcurrency` — bundle size walks and
    /// cache size walks are the same kind of I/O.
    static let concurrency = InstalledAppScanner.sizeConcurrency

    init(homeDirectory: URL? = nil) {
        // Default to `URL.realUserHome` (NOT
        // `FileManager.homeDirectoryForCurrentUser`) — see UserHomeDirectory.swift.
        // The sandbox container fake-home has no caches, so the calculator
        // would silently return 0 for every app and the "Clear cache" button
        // would never appear.
        let base = homeDirectory ?? URL.realUserHome
        self.homeDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
    }

    // MARK: - Public API

    /// Cache directories considered cleanable for this app. Currently just the
    /// exact bundle-ID match in `~/Library/Caches/`. Returns `[]` for apps
    /// without a bundle identifier, or whose cache dir doesn't exist.
    func cacheURLs(for app: InstalledApp) -> [URL] {
        guard let bid = app.bundleIdentifier, !bid.isEmpty else { return [] }
        let url = homeDirectory
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(bid, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              isDir.boolValue
        else { return [] }
        return [url]
    }

    /// Total cache bytes for an app. Sums the file allocated sizes across
    /// every URL in `cacheURLs(for:)`. Synchronous, I/O bound — call off the
    /// main actor / in parallel via `cacheSizeStream(for:)`.
    func cacheSize(for app: InstalledApp) -> Int64 {
        cacheURLs(for: app)
            .map { AppBundleReader.computeBundleSize(at: $0) }
            .reduce(0, +)
    }

    /// Streams `(appURL, totalCacheBytes)` as walks complete, with bounded
    /// concurrency. Same producer-consumer pattern as
    /// `InstalledAppScanner.sizeStream`.
    func cacheSizeStream(for apps: [InstalledApp]) -> AsyncStream<(URL, Int64)> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: (URL, Int64).self) { group in
                    var iterator = apps.makeIterator()
                    var inFlight = 0

                    for _ in 0..<Self.concurrency {
                        guard let app = iterator.next() else { break }
                        group.addTask {
                            return (app.appURL, self.cacheSize(for: app))
                        }
                        inFlight += 1
                    }

                    while inFlight > 0 {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        guard let result = await group.next() else { break }
                        inFlight -= 1
                        continuation.yield(result)
                        if let app = iterator.next() {
                            group.addTask {
                                return (app.appURL, self.cacheSize(for: app))
                            }
                            inFlight += 1
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Builds `UninstallItem`s for the Clear-Cache flow. Always `.safe` /
    /// `.cache` / `defaultSelected = true`. Sizes are computed inline (one
    /// walk per dir) since the caller is about to show them in a confirm
    /// dialog and needs an accurate total.
    func cacheItems(for app: InstalledApp) -> [UninstallItem] {
        cacheURLs(for: app).map { url in
            UninstallItem(
                id: UUID(),
                url: url,
                size: AppBundleReader.computeBundleSize(at: url),
                type: .cache,
                riskLevel: .safe,
                defaultSelected: true,
                reason: "App cache (~/Library/Caches/\(app.bundleIdentifier ?? "?"))"
            )
        }
    }
}
