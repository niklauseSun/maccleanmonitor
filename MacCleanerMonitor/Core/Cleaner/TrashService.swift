import Foundation
import OSLog

enum TrashSource: Sendable, Equatable {
    case cleaner
    case uninstaller
    case leftovers
}

struct TrashResult: Sendable, Equatable {
    let url: URL
    let outcome: Outcome

    enum Outcome: Sendable, Equatable {
        case trashed(resultingURL: URL)
        case noOp
        case rejected(reason: String)
        case failed(error: String)
    }
}

protocol TrashService: Sendable {
    func trash(_ urls: [URL], source: TrashSource) async -> [TrashResult]
}

struct DefaultTrashService: TrashService {
    let pathGuard: PathGuard

    init(pathGuard: PathGuard = PathGuard()) {
        self.pathGuard = pathGuard
    }

    func trash(_ urls: [URL], source: TrashSource) async -> [TrashResult] {
        var results: [TrashResult] = []
        results.reserveCapacity(urls.count)
        for url in urls {
            results.append(trashOne(url, source: source))
        }
        return results
    }

    private func trashOne(_ url: URL, source: TrashSource) -> TrashResult {
        // Defense in depth: PathGuard rejects protected/parent-traversal paths
        // before any FileManager call is ever made.
        if !pathGuard.canClean(url) {
            Self.log.error("PathGuard rejected trash request: \(url.path, privacy: .public) source=\(String(describing: source), privacy: .public)")
            return TrashResult(url: url, outcome: .rejected(reason: "PathGuard denied"))
        }

        // Idempotent: missing file → noOp, not an error.
        if !FileManager.default.fileExists(atPath: url.path) {
            Self.log.notice("Skip trash (file missing): \(url.path, privacy: .public)")
            return TrashResult(url: url, outcome: .noOp)
        }

        var nsResultingURL: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &nsResultingURL)
            let resulting = (nsResultingURL as URL?) ?? url
            Self.log.notice("Trashed \(url.path, privacy: .public) → \(resulting.path, privacy: .public) source=\(String(describing: source), privacy: .public)")
            return TrashResult(url: url, outcome: .trashed(resultingURL: resulting))
        } catch {
            Self.log.error("Trash failed \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return TrashResult(url: url, outcome: .failed(error: error.localizedDescription))
        }
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "trash")
}
