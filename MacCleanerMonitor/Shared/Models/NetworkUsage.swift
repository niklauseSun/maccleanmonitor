import Foundation

enum InterfaceKind: String, Codable, Hashable, Sendable {
    case wifi
    case ethernet
    case cellular
    case loopback
    case other
}

enum NetworkPathStatus: String, Codable, Hashable, Sendable {
    case satisfied
    case unsatisfied
    case requiresConnection
    case unknown
}

struct InterfaceTraffic: Identifiable, Codable, Hashable, Sendable {
    let name: String
    let kind: InterfaceKind
    let bytesInPerSec: UInt64
    let bytesOutPerSec: UInt64

    var id: String { name }
}

struct NetworkUsage: Codable, Hashable, Sendable {
    let interfaces: [InterfaceTraffic]
    let pathStatus: NetworkPathStatus
    let isExpensive: Bool

    var totalBytesInPerSec: UInt64 { interfaces.reduce(0) { $0 + $1.bytesInPerSec } }
    var totalBytesOutPerSec: UInt64 { interfaces.reduce(0) { $0 + $1.bytesOutPerSec } }
}
