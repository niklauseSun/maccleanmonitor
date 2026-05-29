import Foundation

struct CleanResult: Identifiable, Sendable, Hashable, Codable {
    let id: UUID
    let planId: UUID
    let startedAt: Date
    let finishedAt: Date
    let items: [CleanResultItem]
    let reclaimedBytes: Int64

    init(planId: UUID,
         startedAt: Date,
         finishedAt: Date,
         items: [CleanResultItem],
         reclaimedBytes: Int64) {
        self.id = UUID()
        self.planId = planId
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.items = items
        self.reclaimedBytes = reclaimedBytes
    }

    var successCount: Int { items.filter(\.outcome.isSuccess).count }
    var failureCount: Int { items.count - successCount }
    var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }
}

struct CleanResultItem: Identifiable, Sendable, Hashable, Codable {
    let id: UUID
    let url: URL
    let originalSize: Int64
    let outcome: Outcome

    init(url: URL, originalSize: Int64, outcome: Outcome) {
        self.id = UUID()
        self.url = url
        self.originalSize = originalSize
        self.outcome = outcome
    }

    enum Outcome: Sendable, Hashable, Codable {
        case trashed(resultingURL: URL)
        case noOp
        case rejected(reason: String)
        case failed(reason: String)

        var isSuccess: Bool {
            switch self {
            case .trashed, .noOp:      return true
            case .rejected, .failed:   return false
            }
        }

        var isReclaiming: Bool {
            if case .trashed = self { return true }
            return false
        }
    }
}
