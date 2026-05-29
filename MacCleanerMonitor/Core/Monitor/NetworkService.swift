import Foundation
import Network

actor NetworkService {
    enum Failure: LocalizedError, Sendable, Equatable {
        case getifaddrsFailed(code: Int32)

        var errorDescription: String? {
            switch self {
            case .getifaddrsFailed(let code): return "getifaddrs failed (errno=\(code))"
            }
        }
    }

    private struct Counters {
        let bytesIn: UInt64
        let bytesOut: UInt64
    }

    private var previous: [String: Counters] = [:]
    private var previousTime: Date?

    private let pathMonitor: NWPathMonitor
    private var pathStatus: NetworkPathStatus = .unknown
    private var pathIsExpensive: Bool = false

    init() {
        let monitor = NWPathMonitor()
        self.pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            let status = NetworkService.translate(path.status)
            let expensive = path.isExpensive
            Task { await self?.updatePath(status: status, isExpensive: expensive) }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    deinit {
        pathMonitor.cancel()
    }

    func sample() throws -> NetworkUsage {
        let now = Date()
        let current = try Self.readCounters()

        let dt = max(0.001, previousTime.map { now.timeIntervalSince($0) } ?? 1.0)

        var traffics: [InterfaceTraffic] = []
        traffics.reserveCapacity(current.count)
        for (name, counters) in current {
            let bytesIn: UInt64
            let bytesOut: UInt64
            if let prev = previous[name] {
                bytesIn  = counters.bytesIn  >= prev.bytesIn  ? counters.bytesIn  - prev.bytesIn  : 0
                bytesOut = counters.bytesOut >= prev.bytesOut ? counters.bytesOut - prev.bytesOut : 0
            } else {
                bytesIn = 0
                bytesOut = 0
            }
            let inPerSec  = UInt64(Double(bytesIn)  / dt)
            let outPerSec = UInt64(Double(bytesOut) / dt)
            traffics.append(InterfaceTraffic(
                name: name,
                kind: Self.classify(name),
                bytesInPerSec:  inPerSec,
                bytesOutPerSec: outPerSec
            ))
        }

        previous = current
        previousTime = now

        return NetworkUsage(
            interfaces: traffics.sorted { $0.name < $1.name },
            pathStatus: pathStatus,
            isExpensive: pathIsExpensive
        )
    }

    private func updatePath(status: NetworkPathStatus, isExpensive: Bool) {
        self.pathStatus = status
        self.pathIsExpensive = isExpensive
    }

    private static func translate(_ status: NWPath.Status) -> NetworkPathStatus {
        switch status {
        case .satisfied:          return .satisfied
        case .unsatisfied:        return .unsatisfied
        case .requiresConnection: return .requiresConnection
        @unknown default:         return .unknown
        }
    }

    private static func classify(_ name: String) -> InterfaceKind {
        if name.hasPrefix("lo")   { return .loopback }
        if name.hasPrefix("awdl") || name.hasPrefix("llw") { return .wifi }
        if name.hasPrefix("en")   { return .ethernet }
        return .other
    }

    private static func readCounters() throws -> [String: Counters] {
        var counters: [String: Counters] = [:]
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddrPtr) == 0 else {
            throw Failure.getifaddrsFailed(code: errno)
        }
        defer { freeifaddrs(ifaddrPtr) }

        var ptr = ifaddrPtr
        while let current = ptr {
            let interface = current.pointee

            if let addr = interface.ifa_addr {
                let family = Int32(addr.pointee.sa_family)
                if family == AF_LINK {
                    let flags = Int32(interface.ifa_flags)
                    let isLoopback = (flags & IFF_LOOPBACK) != 0
                    if !isLoopback, let data = interface.ifa_data {
                        let name = String(cString: interface.ifa_name)
                        let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                        counters[name] = Counters(
                            bytesIn:  UInt64(ifData.ifi_ibytes),
                            bytesOut: UInt64(ifData.ifi_obytes)
                        )
                    }
                }
            }

            ptr = interface.ifa_next
        }

        return counters
    }
}
