import Foundation

actor CPUService {
    enum Failure: LocalizedError, Sendable, Equatable {
        case machFailed(code: Int32)
        case unexpectedShape

        var errorDescription: String? {
            switch self {
            case .machFailed(let code): return "CPU sampling failed (kern_return=\(code))"
            case .unexpectedShape:      return "CPU sampling returned unexpected shape"
            }
        }
    }

    private struct CoreTicks {
        let user: UInt32
        let system: UInt32
        let idle: UInt32
        let nice: UInt32
    }

    private var previous: [CoreTicks] = []

    func sample() throws -> CPUUsage {
        let current = try readTicks()
        defer { previous = current }

        guard previous.count == current.count, !previous.isEmpty else {
            return CPUUsage(
                totalUsage: 0,
                perCoreUsage: Array(repeating: 0, count: current.count)
            )
        }

        var perCore: [Double] = []
        perCore.reserveCapacity(current.count)
        var totalBusy: Double = 0
        var totalAll: Double = 0

        for (prev, curr) in zip(previous, current) {
            let dUser   = curr.user   &- prev.user
            let dSystem = curr.system &- prev.system
            let dIdle   = curr.idle   &- prev.idle
            let dNice   = curr.nice   &- prev.nice

            let busy = Double(dUser) + Double(dSystem) + Double(dNice)
            let total = busy + Double(dIdle)

            let fraction = total > 0 ? min(busy / total, 1.0) : 0
            perCore.append(fraction)

            totalBusy += busy
            totalAll  += total
        }

        let totalUsage = totalAll > 0 ? min(totalBusy / totalAll, 1.0) : 0
        return CPUUsage(totalUsage: totalUsage, perCoreUsage: perCore)
    }

    private func readTicks() throws -> [CoreTicks] {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var cpuInfoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            processor_flavor_t(PROCESSOR_CPU_LOAD_INFO),
            &cpuCount,
            &cpuInfo,
            &cpuInfoCount
        )
        guard result == KERN_SUCCESS, let cpuInfo else {
            throw Failure.machFailed(code: result)
        }
        defer {
            // `cpuInfoCount` is the number of `integer_t` elements Mach
            // allocated; size in bytes is `count * sizeof(integer_t)`. We use
            // MemoryLayout<integer_t>.stride (equals .size for integer_t —
            // a primitive 32-bit int with no trailing padding). Do NOT change
            // this to MemoryLayout<CoreTicks>.stride or similar — Mach
            // allocates per integer_t, not per our struct.
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: cpuInfo)),
                vm_size_t(cpuInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }

        let expected = Int(cpuCount) * Int(CPU_STATE_MAX)
        guard Int(cpuInfoCount) == expected else {
            throw Failure.unexpectedShape
        }

        var ticks: [CoreTicks] = []
        ticks.reserveCapacity(Int(cpuCount))
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * Int(CPU_STATE_MAX)
            ticks.append(CoreTicks(
                user:   UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]),
                idle:   UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]),
                nice:   UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)])
            ))
        }
        return ticks
    }
}
