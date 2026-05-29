import Foundation

struct UninstallPlan: Identifiable, Codable, Sendable {
    let id: UUID
    let app: InstalledApp
    let items: [UninstallItem]
    let totalSize: Int64
    let highestRiskLevel: RiskLevel
    let createdAt: Date
}

struct UninstallItem: Identifiable, Codable, Sendable {
    let id: UUID
    let url: URL
    let size: Int64
    let type: UninstallItemType
    let riskLevel: RiskLevel
    let defaultSelected: Bool
    let reason: String
}

enum UninstallItemType: String, Codable, Sendable {
    case appBundle
    case applicationSupport
    case cache
    case preference
    case log
    case savedState
    case container
    case groupContainer
    case webKit
    case httpStorage
    case unknownLeftover
}
