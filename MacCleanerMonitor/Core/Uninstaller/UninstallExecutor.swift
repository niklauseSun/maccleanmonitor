import Foundation
import OSLog

struct UninstallExecutor: Sendable {
    let trashService: any TrashService
    let pathGuard: PathGuard

    init(trashService: any TrashService = DefaultTrashService(),
         pathGuard: PathGuard = PathGuard()) {
        self.trashService = trashService
        self.pathGuard = pathGuard
    }

    func execute(_ plan: UninstallPlan) async -> UninstallResult {
        let startedAt = Date()
        var resultItems: [UninstallResultItem] = []
        resultItems.reserveCapacity(plan.items.count)
        var reclaimedBytes: Int64 = 0

        Self.log.notice("Uninstall start plan=\(plan.id, privacy: .public) app=\(plan.app.name, privacy: .public) bundleID=\(plan.app.bundleIdentifier ?? "(nil)", privacy: .public) items=\(plan.items.count)")

        for item in plan.items {
            if Task.isCancelled { break }

            // Hard reject protected items at execution time as well.
            // CleanPlanBuilder / UninstallPlanBuilder should already have
            // filtered, but this catches programmer error.
            if item.riskLevel == .protected {
                Self.log.error("Refused protected item: \(item.url.path, privacy: .public)")
                resultItems.append(UninstallResultItem(
                    url: item.url,
                    originalSize: item.size,
                    type: item.type,
                    outcome: .rejected(reason: "Protected risk level")
                ))
                continue
            }

            // App bundle has a stricter PathGuard check (canUninstallApp) than
            // leftover items (canClean). canUninstallApp additionally rejects
            // anything under /System or /System/Applications.
            if item.type == .appBundle {
                // Plan-level safety: app marked as non-uninstallable shouldn't
                // have a bundle item, but if one slipped through, refuse.
                if !plan.app.canUninstall {
                    Self.log.error("Refused bundle for non-uninstallable app: \(plan.app.name, privacy: .public)")
                    resultItems.append(UninstallResultItem(
                        url: item.url,
                        originalSize: item.size,
                        type: item.type,
                        outcome: .rejected(reason: "App is marked as non-uninstallable (system app)")
                    ))
                    continue
                }
                if !pathGuard.canUninstallApp(item.url) {
                    Self.log.error("PathGuard rejected app bundle: \(item.url.path, privacy: .public)")
                    resultItems.append(UninstallResultItem(
                        url: item.url,
                        originalSize: item.size,
                        type: item.type,
                        outcome: .rejected(reason: "PathGuard denied app uninstall (system path)")
                    ))
                    continue
                }
            } else {
                // Leftover items use the looser canClean check.
                if !pathGuard.canClean(item.url) {
                    Self.log.error("PathGuard rejected leftover: \(item.url.path, privacy: .public)")
                    resultItems.append(UninstallResultItem(
                        url: item.url,
                        originalSize: item.size,
                        type: item.type,
                        outcome: .rejected(reason: "PathGuard denied")
                    ))
                    continue
                }
            }

            let trashResults = await trashService.trash([item.url], source: .uninstaller)
            let trashOutcome = trashResults.first?.outcome
                ?? .failed(error: "TrashService returned no result")
            let outcome = Self.map(trashOutcome)

            resultItems.append(UninstallResultItem(
                url: item.url,
                originalSize: item.size,
                type: item.type,
                outcome: outcome
            ))

            if outcome.isReclaiming {
                reclaimedBytes += item.size
            }
        }

        let finishedAt = Date()
        Self.log.notice("Uninstall finish plan=\(plan.id, privacy: .public) success=\(resultItems.filter(\.outcome.isSuccess).count) failed=\(resultItems.filter { !$0.outcome.isSuccess }.count) reclaimed=\(reclaimedBytes)")

        return UninstallResult(
            planId: plan.id,
            appName: plan.app.name,
            appBundleIdentifier: plan.app.bundleIdentifier,
            startedAt: startedAt,
            finishedAt: finishedAt,
            items: resultItems,
            reclaimedBytes: reclaimedBytes
        )
    }

    private static func map(_ trashOutcome: TrashResult.Outcome) -> UninstallResultItem.Outcome {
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

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "uninstaller.executor")
}
