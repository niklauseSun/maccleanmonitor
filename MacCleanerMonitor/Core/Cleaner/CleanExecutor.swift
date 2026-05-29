import Foundation
import OSLog

struct CleanExecutor: Sendable {
    let trashService: any TrashService
    let pathGuard: PathGuard

    init(trashService: any TrashService = DefaultTrashService(),
         pathGuard: PathGuard = PathGuard()) {
        self.trashService = trashService
        self.pathGuard = pathGuard
    }

    func execute(_ plan: CleanPlan) async -> CleanResult {
        let startedAt = Date()
        var resultItems: [CleanResultItem] = []
        resultItems.reserveCapacity(plan.items.count)
        var reclaimedBytes: Int64 = 0

        for item in plan.items {
            if Task.isCancelled { break }

            // Hard reject protected items at execution time as well — defense in depth.
            // CleanPlanBuilder should already have filtered, but if a plan was crafted
            // by other code, this catches it.
            if item.riskLevel == .protected {
                Self.log.error("Refused protected item at execute time: \(item.url.path, privacy: .public)")
                resultItems.append(CleanResultItem(
                    url: item.url,
                    originalSize: item.size,
                    outcome: .rejected(reason: "Protected risk level")
                ))
                continue
            }

            // PathGuard check independent of TrashService's own check — belt and suspenders.
            if !pathGuard.canClean(item.url) {
                Self.log.error("Executor PathGuard rejected: \(item.url.path, privacy: .public)")
                resultItems.append(CleanResultItem(
                    url: item.url,
                    originalSize: item.size,
                    outcome: .rejected(reason: "PathGuard denied")
                ))
                continue
            }

            // CleanAction is exhaustive in the model; future actions go here.
            switch item.action {
            case .moveToTrash:
                let trashResults = await trashService.trash([item.url], source: .cleaner)
                let trashOutcome = trashResults.first?.outcome ?? .failed(error: "TrashService returned no result")
                let cleanOutcome = Self.map(trashOutcome)
                resultItems.append(CleanResultItem(
                    url: item.url,
                    originalSize: item.size,
                    outcome: cleanOutcome
                ))
                if cleanOutcome.isReclaiming {
                    reclaimedBytes += item.size
                }
            }
        }

        let finishedAt = Date()
        Self.log.notice("Plan \(plan.id, privacy: .public) executed: items=\(resultItems.count) reclaimed=\(reclaimedBytes) duration=\(finishedAt.timeIntervalSince(startedAt))s")

        return CleanResult(
            planId: plan.id,
            startedAt: startedAt,
            finishedAt: finishedAt,
            items: resultItems,
            reclaimedBytes: reclaimedBytes
        )
    }

    private static func map(_ trashOutcome: TrashResult.Outcome) -> CleanResultItem.Outcome {
        switch trashOutcome {
        case .trashed(let resultingURL):
            return .trashed(resultingURL: resultingURL)
        case .noOp:
            return .noOp
        case .rejected(let reason):
            return .rejected(reason: reason)
        case .failed(let error):
            return .failed(reason: error)
        }
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "cleaner.executor")
}
