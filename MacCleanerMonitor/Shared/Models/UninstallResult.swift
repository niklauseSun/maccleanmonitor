import Foundation

struct UninstallResult: Identifiable, Sendable, Hashable, Codable {
    let id: UUID
    let planId: UUID
    let appName: String
    let appBundleIdentifier: String?
    let startedAt: Date
    let finishedAt: Date
    let items: [UninstallResultItem]
    let reclaimedBytes: Int64

    init(planId: UUID,
         appName: String,
         appBundleIdentifier: String?,
         startedAt: Date,
         finishedAt: Date,
         items: [UninstallResultItem],
         reclaimedBytes: Int64) {
        self.id = UUID()
        self.planId = planId
        self.appName = appName
        self.appBundleIdentifier = appBundleIdentifier
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.items = items
        self.reclaimedBytes = reclaimedBytes
    }

    var successCount: Int { items.filter(\.outcome.isSuccess).count }
    var failureCount: Int { items.count - successCount }
    var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }
    var bundleRemoved: Bool {
        items.contains { $0.type == .appBundle && $0.outcome.isSuccess }
    }
}

struct UninstallResultItem: Identifiable, Sendable, Hashable, Codable {
    let id: UUID
    let url: URL
    let originalSize: Int64
    let type: UninstallItemType
    let outcome: Outcome

    init(url: URL, originalSize: Int64, type: UninstallItemType, outcome: Outcome) {
        self.id = UUID()
        self.url = url
        self.originalSize = originalSize
        self.type = type
        self.outcome = outcome
    }

    enum Outcome: Sendable, Hashable, Codable {
        case trashed(resultingURL: URL)
        case noOp
        case rejected(reason: String)
        case failed(reason: String)

        var isSuccess: Bool {
            switch self {
            case .trashed, .noOp:    return true
            case .rejected, .failed: return false
            }
        }

        var isReclaiming: Bool {
            if case .trashed = self { return true }
            return false
        }
    }
}
