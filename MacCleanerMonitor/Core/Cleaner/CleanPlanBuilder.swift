import Foundation

struct CleanPlanBuilder: Sendable {
    func build(from files: [ScannedFile]) -> CleanPlan {
        var items: [CleanItem] = []
        items.reserveCapacity(files.count)

        for file in files {
            // Hard reject: protected risk
            if file.riskLevel == .protected { continue }
            // Hard reject: PathGuard says not cleanable
            if !file.canClean { continue }

            items.append(CleanItem(
                id: UUID(),
                url: file.url,
                size: file.size,
                category: file.category,
                riskLevel: file.riskLevel,
                action: .moveToTrash,
                reason: Self.makeReason(for: file)
            ))
        }

        let totalSize = items.reduce(0) { $0 + $1.size }
        let highestRisk = items
            .map(\.riskLevel)
            .max(by: { Self.severity($0) < Self.severity($1) })
            ?? .safe

        return CleanPlan(
            id: UUID(),
            items: items,
            totalSize: totalSize,
            totalCount: items.count,
            highestRiskLevel: highestRisk,
            createdAt: Date()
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

    private static func makeReason(for file: ScannedFile) -> String {
        "\(file.category.rawValue) (\(file.riskLevel.rawValue))"
    }
}
