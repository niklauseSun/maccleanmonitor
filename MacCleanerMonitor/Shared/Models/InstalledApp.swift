import Foundation

struct InstalledApp: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let appURL: URL
    let name: String
    let bundleIdentifier: String?
    let version: String?
    let executableName: String?
    let size: Int64
    let isSystemApp: Bool
    let canUninstall: Bool
}
