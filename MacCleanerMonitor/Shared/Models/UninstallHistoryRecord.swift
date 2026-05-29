import Foundation

struct UninstallFailureRecord: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    let path: String
    let type: UninstallItemType
    let reason: String

    init(id: UUID = UUID(), path: String, type: UninstallItemType, reason: String) {
        self.id = id
        self.path = path
        self.type = type
        self.reason = reason
    }
}

struct UninstallHistoryRecord: Identifiable, Codable, Sendable, Hashable {
    let id: UUID
    let planId: UUID
    let executedAt: Date
    let durationSeconds: Double
    let appName: String
    let appBundleIdentifier: String?
    let totalItemCount: Int
    let successCount: Int
    let failureCount: Int
    let reclaimedBytes: Int64
    let bundleRemoved: Bool
    let failures: [UninstallFailureRecord]

    init(planId: UUID,
         executedAt: Date,
         durationSeconds: Double,
         appName: String,
         appBundleIdentifier: String?,
         totalItemCount: Int,
         successCount: Int,
         failureCount: Int,
         reclaimedBytes: Int64,
         bundleRemoved: Bool,
         failures: [UninstallFailureRecord]) {
        self.id = UUID()
        self.planId = planId
        self.executedAt = executedAt
        self.durationSeconds = durationSeconds
        self.appName = appName
        self.appBundleIdentifier = appBundleIdentifier
        self.totalItemCount = totalItemCount
        self.successCount = successCount
        self.failureCount = failureCount
        self.reclaimedBytes = reclaimedBytes
        self.bundleRemoved = bundleRemoved
        self.failures = failures
    }

    init(from result: UninstallResult, sanitizer: HistoryPathSanitizer) {
        let failures = result.items
            .filter { !$0.outcome.isSuccess }
            .map { item -> UninstallFailureRecord in
                UninstallFailureRecord(
                    path: sanitizer.sanitize(item.url),
                    type: item.type,
                    reason: Self.reasonText(item.outcome)
                )
            }
        self.init(
            planId: result.planId,
            executedAt: result.startedAt,
            durationSeconds: result.duration,
            appName: result.appName,
            appBundleIdentifier: result.appBundleIdentifier,
            totalItemCount: result.items.count,
            successCount: result.successCount,
            failureCount: result.failureCount,
            reclaimedBytes: result.reclaimedBytes,
            bundleRemoved: result.bundleRemoved,
            failures: failures
        )
    }

    private static func reasonText(_ outcome: UninstallResultItem.Outcome) -> String {
        switch outcome {
        case .trashed, .noOp:        return "success"
        case .rejected(let reason):  return "Rejected: \(reason)"
        case .failed(let reason):    return "Failed: \(reason)"
        }
    }
}
