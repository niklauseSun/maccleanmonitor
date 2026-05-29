import Foundation

struct CleanPlan: Identifiable, Codable, Sendable {
    let id: UUID
    let items: [CleanItem]
    let totalSize: Int64
    let totalCount: Int
    let highestRiskLevel: RiskLevel
    let createdAt: Date
}

struct CleanItem: Identifiable, Codable, Sendable {
    let id: UUID
    let url: URL
    let size: Int64
    let category: FileCategory
    let riskLevel: RiskLevel
    let action: CleanAction
    let reason: String
}

enum CleanAction: String, Codable, Sendable {
    case moveToTrash
}
