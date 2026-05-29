import Foundation

struct MemoryService: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case machFailed(code: Int32)

        var errorDescription: String? {
            switch self {
            case .machFailed(let code): return "Memory sampling failed (kern_return=\(code))"
            }
        }
    }

    func sample() throws -> MemoryUsage {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let result = withUnsafeMutablePointer(to: &stats) { statsPtr in
            statsPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), host_flavor_t(HOST_VM_INFO64), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw Failure.machFailed(code: result)
        }

        let pageSize   = UInt64(vm_kernel_page_size)
        let active     = UInt64(stats.active_count)           * pageSize
        let wired      = UInt64(stats.wire_count)             * pageSize
        let compressed = UInt64(stats.compressor_page_count)  * pageSize

        let total = ProcessInfo.processInfo.physicalMemory
        let used = active + wired + compressed

        let fraction = total > 0 ? Double(used) / Double(total) : 0
        let pressure: MemoryPressure
        switch fraction {
        case ..<0.6:  pressure = .normal
        case ..<0.85: pressure = .warning
        default:      pressure = .critical
        }

        return MemoryUsage(
            totalBytes: total,
            usedBytes: used,
            activeBytes: active,
            wiredBytes: wired,
            compressedBytes: compressed,
            pressure: pressure
        )
    }
}
