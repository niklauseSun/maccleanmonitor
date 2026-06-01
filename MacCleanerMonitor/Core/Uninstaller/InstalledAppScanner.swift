import Foundation
import OSLog

struct InstalledAppScanner: Sendable {
    let bundleReader: AppBundleReader
    let scanRoots: [URL]

    init(bundleReader: AppBundleReader = AppBundleReader(),
         scanRoots: [URL]? = nil) {
        self.bundleReader = bundleReader
        if let scanRoots {
            self.scanRoots = scanRoots
        } else {
            // `URL.realUserHome` (NOT `FileManager.homeDirectoryForCurrentUser`)
            // to dodge the sandbox container faked-home that would give us
            // `~/Library/Containers/<bundleID>/Data/Applications` — which is
            // never where the user installs anything.
            let home = URL.realUserHome
            self.scanRoots = [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                home.appendingPathComponent("Applications", isDirectory: true),
                // Intentionally NOT scanning `/System/Applications` or its
                // `Utilities/` subdir: the UI filters out `isSystemApp` anyway,
                // so scanning Apple-bundled apps would just burn time on
                // bundle reads we'd immediately discard. If a future feature
                // needs the system list (e.g. an "About this Mac" panel), add
                // a dedicated scanner rather than re-broadening this one.
            ]
        }
    }

    /// Bounded parallelism for size walks. Bundle size calculation is I/O
    /// bound (stat per file); too many concurrent walks just thrash the disk
    /// queue. 6 is a tuned sweet spot — `sysctl -n hw.activecpu` is overkill
    /// since we're not CPU bound.
    static let sizeConcurrency = 6

    func scan() async throws -> [InstalledApp] {
        // Back-compat full scan: metadata + sizes. Slow for big bundles.
        // Prefer `scanMetadata()` + `sizeStream()` for UI flows.
        var apps: [InstalledApp] = []
        for root in scanRoots {
            try Task.checkCancellation()
            let found = await scanRoot(root, sized: true)
            apps.append(contentsOf: found)
        }
        return apps
    }

    /// Fast metadata-only scan. Each app has `size = 0`; fill in via
    /// `sizeStream(for:)` afterward. ~ms per app instead of seconds.
    func scanMetadata() async throws -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for root in scanRoots {
            try Task.checkCancellation()
            let found = await scanRoot(root, sized: false)
            apps.append(contentsOf: found)
        }
        return apps
    }

    /// Streams `(appURL, size)` pairs as bundle walks complete, with bounded
    /// concurrency. Cancelling the consuming task cancels in-flight walks.
    func sizeStream(for apps: [InstalledApp]) -> AsyncStream<(URL, Int64)> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: (URL, Int64).self) { group in
                    var iterator = apps.makeIterator()

                    // Seed the group with up to N initial walks.
                    var inFlight = 0
                    for _ in 0..<Self.sizeConcurrency {
                        guard let app = iterator.next() else { break }
                        group.addTask {
                            let size = AppBundleReader.computeBundleSize(at: app.appURL)
                            return (app.appURL, size)
                        }
                        inFlight += 1
                    }

                    // Drain results; refill so concurrency stays at the cap.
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
                                let size = AppBundleReader.computeBundleSize(at: app.appURL)
                                return (app.appURL, size)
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

    private func scanRoot(_ root: URL, sized: Bool) async -> [InstalledApp] {
        guard FileManager.default.fileExists(atPath: root.path) else {
            return []
        }

        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            Self.log.error("Cannot list \(root.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }

        var apps: [InstalledApp] = []
        for child in children {
            if Task.isCancelled { break }

            guard child.pathExtension == "app" else { continue }

            let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }

            do {
                let app = sized
                    ? try bundleReader.read(at: child)
                    : try bundleReader.readMetadata(at: child)
                apps.append(app)
            } catch {
                Self.log.notice("Skip \(child.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        return apps
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "uninstaller.scanner")
}
