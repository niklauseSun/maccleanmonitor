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
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.scanRoots = [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
            ]
        }
    }

    func scan() async throws -> [InstalledApp] {
        var apps: [InstalledApp] = []
        for root in scanRoots {
            try Task.checkCancellation()
            let found = await scanRoot(root)
            apps.append(contentsOf: found)
        }
        return apps
    }

    private func scanRoot(_ root: URL) async -> [InstalledApp] {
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
                let app = try bundleReader.read(at: child)
                apps.append(app)
            } catch {
                Self.log.notice("Skip \(child.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        return apps
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "uninstaller.scanner")
}
