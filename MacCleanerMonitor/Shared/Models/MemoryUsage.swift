import Foundation

enum MemoryPressure: String, Codable, Hashable, Sendable {
    case normal
    case warning
    case critical
}

struct MemoryUsage: Codable, Hashable, Sendable {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let activeBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let pressure: MemoryPressure

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }
}
