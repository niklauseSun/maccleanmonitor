import Foundation

struct CPUUsage: Codable, Hashable, Sendable {
    let totalUsage: Double
    let perCoreUsage: [Double]
}
