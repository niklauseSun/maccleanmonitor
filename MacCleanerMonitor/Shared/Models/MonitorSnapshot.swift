import Foundation

struct MonitorSnapshot: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let timestamp: Date
    let cpu: CPUUsage?
    let memory: MemoryUsage?
    let disks: [DiskUsage]
    let network: NetworkUsage?
}
