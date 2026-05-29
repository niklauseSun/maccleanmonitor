import Foundation

struct ScannedFile: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let size: Int64
    let category: FileCategory
    let riskLevel: RiskLevel
    let modifiedAt: Date?
    let canClean: Bool
    let defaultSelected: Bool
}
