import Foundation

struct HistoryPathSanitizer: Sendable {
    let homeDirectory: URL

    init(homeDirectory: URL? = nil) {
        let base = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        self.homeDirectory = base.standardizedFileURL.resolvingSymlinksInPath()
    }

    func sanitize(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = homeDirectory.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~/" + String(path.dropFirst(home.count + 1))
        }
        return path
    }
}

struct CleanFailureRecord: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    let path: String
    let reason: String

    init(id: UUID = UUID(), path: String, reason: String) {
        self.id = id
        self.path = path
        self.reason = reason
    }
}

struct CleanHistoryRecord: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    let planId: UUID
    let executedAt: Date
    let durationSeconds: Double
    let totalItemCount: Int
    let successCount: Int
    let failureCount: Int
    let reclaimedBytes: Int64
    let failures: [CleanFailureRecord]

    init(planId: UUID,
         executedAt: Date,
         durationSeconds: Double,
         totalItemCount: Int,
         successCount: Int,
         failureCount: Int,
         reclaimedBytes: Int64,
         failures: [CleanFailureRecord]) {
        self.id = UUID()
        self.planId = planId
        self.executedAt = executedAt
        self.durationSeconds = durationSeconds
        self.totalItemCount = totalItemCount
        self.successCount = successCount
        self.failureCount = failureCount
        self.reclaimedBytes = reclaimedBytes
        self.failures = failures
    }

    init(from result: CleanResult, sanitizer: HistoryPathSanitizer) {
        let failures = result.items
            .filter { !$0.outcome.isSuccess }
            .map { item -> CleanFailureRecord in
                CleanFailureRecord(
                    path: sanitizer.sanitize(item.url),
                    reason: Self.reasonText(item.outcome)
                )
            }
        self.init(
            planId: result.planId,
            executedAt: result.startedAt,
            durationSeconds: result.duration,
            totalItemCount: result.items.count,
            successCount: result.successCount,
            failureCount: result.failureCount,
            reclaimedBytes: result.reclaimedBytes,
            failures: failures
        )
    }

    private static func reasonText(_ outcome: CleanResultItem.Outcome) -> String {
        switch outcome {
        case .trashed, .noOp:        return "success"
        case .rejected(let reason):  return "Rejected: \(reason)"
        case .failed(let reason):    return "Failed: \(reason)"
        }
    }
}
