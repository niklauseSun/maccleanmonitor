import Foundation

struct DiskUsage: Identifiable, Codable, Hashable, Sendable {
    let volumeName: String
    let mountPoint: URL
    let totalBytes: Int64
    let availableBytes: Int64
    let isInternal: Bool
    let isRemovable: Bool

    var id: URL { mountPoint }
    var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }
}
