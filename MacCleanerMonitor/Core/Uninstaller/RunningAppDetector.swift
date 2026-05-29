import Foundation
import AppKit

struct RunningAppDetector: Sendable {
    struct RunningInstance: Sendable, Hashable {
        let bundleIdentifier: String?
        let processIdentifier: pid_t
        let localizedName: String?
        let executableURL: URL?
    }

    init() {}

    // MARK: - Bool checks

    func isRunning(bundleIdentifier: String) -> Bool {
        !instances(bundleIdentifier: bundleIdentifier).isEmpty
    }

    func isRunning(executableName: String) -> Bool {
        !instances(executableName: executableName).isEmpty
    }

    func isRunning(_ app: InstalledApp) -> Bool {
        if let bid = app.bundleIdentifier, !bid.isEmpty,
           isRunning(bundleIdentifier: bid) {
            return true
        }
        if let exe = app.executableName, !exe.isEmpty,
           isRunning(executableName: exe) {
            return true
        }
        return false
    }

    // MARK: - Detailed instance info

    func instances(bundleIdentifier: String) -> [RunningInstance] {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .map(RunningInstance.init(from:))
    }

    func instances(executableName: String) -> [RunningInstance] {
        let lower = executableName.lowercased()
        return NSWorkspace.shared.runningApplications
            .filter { app in
                let exec = app.executableURL?.lastPathComponent.lowercased() ?? ""
                let local = app.localizedName?.lowercased() ?? ""
                return exec == lower || local == lower
            }
            .map(RunningInstance.init(from:))
    }

    func instances(for app: InstalledApp) -> [RunningInstance] {
        var results: [RunningInstance] = []
        if let bid = app.bundleIdentifier, !bid.isEmpty {
            results.append(contentsOf: instances(bundleIdentifier: bid))
        }
        if let exe = app.executableName, !exe.isEmpty {
            // Dedup by pid — bundle-ID match and executable match may overlap.
            let knownPIDs = Set(results.map(\.processIdentifier))
            for r in instances(executableName: exe) where !knownPIDs.contains(r.processIdentifier) {
                results.append(r)
            }
        }
        return results
    }
}

private extension RunningAppDetector.RunningInstance {
    init(from app: NSRunningApplication) {
        self.init(
            bundleIdentifier: app.bundleIdentifier,
            processIdentifier: app.processIdentifier,
            localizedName: app.localizedName,
            executableURL: app.executableURL
        )
    }
}
