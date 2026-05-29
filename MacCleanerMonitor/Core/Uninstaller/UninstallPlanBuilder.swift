import Foundation

struct UninstallPlanBuilder: Sendable {
    func build(for app: InstalledApp, leftovers: [UninstallItem]) -> UninstallPlan {
        var items: [UninstallItem] = []
        items.reserveCapacity(leftovers.count + 1)

        // App bundle is included only when canUninstall == true.
        // System apps still get a plan so the user can clean leftovers,
        // but the plan never carries a bundle item that could not be
        // trashed (which PathGuard would reject anyway — this is the
        // upstream filter so the items[] only contains actionable rows).
        if app.canUninstall {
            items.append(Self.makeAppBundleItem(for: app))
        }

        items.append(contentsOf: leftovers)

        let totalSize = items.reduce(0) { $0 + $1.size }
        let highestRisk = items
            .map(\.riskLevel)
            .max(by: { Self.severity($0) < Self.severity($1) })
            ?? .safe

        return UninstallPlan(
            id: UUID(),
            app: app,
            items: items,
            totalSize: totalSize,
            highestRiskLevel: highestRisk,
            createdAt: Date()
        )
    }

    private static func makeAppBundleItem(for app: InstalledApp) -> UninstallItem {
        UninstallItem(
            id: UUID(),
            url: app.appURL,
            size: app.size,
            type: .appBundle,
            riskLevel: .safe,
            defaultSelected: true,
            reason: "Application bundle"
        )
    }

    private static func severity(_ r: RiskLevel) -> Int {
        switch r {
        case .safe:      return 0
        case .medium:    return 1
        case .high:      return 2
        case .protected: return 3
        }
    }
}
