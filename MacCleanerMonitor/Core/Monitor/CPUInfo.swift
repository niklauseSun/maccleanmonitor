import Foundation
import Darwin

/// Hardware-level CPU description: brand, architecture, and the
/// performance/efficiency core split on Apple Silicon. Read once at startup;
/// these values do NOT change across the process lifetime.
///
/// `host_processor_info(.cpuLoadInfo)` (the sampling source used by
/// `CPUService`) returns per-core ticks indexed 0..N. On Apple Silicon, the
/// ordering is: `hw.perflevel0` (performance cores) first, then
/// `hw.perflevel1` (efficiency cores). `coreType(at:)` maps a logical core
/// index to its tier using that contract.
struct CPUInfo: Sendable, Hashable {
    let brand: String
    let architecture: Architecture
    /// Distinct silicon cores (post-hyperthreading).
    let physicalCores: Int
    /// What `host_processor_info` enumerates — what the UI gets per-tick.
    let logicalCores: Int
    /// `hw.perflevel0.logicalcpu` on Apple Silicon, 0 elsewhere.
    let performanceCores: Int
    /// `hw.perflevel1.logicalcpu` on Apple Silicon, 0 elsewhere.
    let efficiencyCores: Int

    enum Architecture: String, Sendable, Hashable {
        case appleSilicon
        case intel
        case unknown
    }

    enum CoreType: Sendable, Hashable {
        case performance
        case efficiency
        /// Intel cores or any case the topology can't classify.
        case generic
    }

    /// True if the CPU has a meaningful P/E split. Intel doesn't.
    var hasPerformanceEfficiencySplit: Bool {
        architecture == .appleSilicon
            && performanceCores > 0
            && efficiencyCores > 0
    }

    /// Maps a logical core index (0..logicalCores-1) to its tier. Order
    /// matches `host_processor_info`: P-cores first, then E-cores.
    func coreType(at index: Int) -> CoreType {
        guard hasPerformanceEfficiencySplit else { return .generic }
        if index < performanceCores { return .performance }
        if index < performanceCores + efficiencyCores { return .efficiency }
        return .generic
    }

    /// "P1" / "E2" on Apple Silicon, "Core 3" on Intel. 1-indexed for humans.
    func coreLabel(at index: Int) -> String {
        switch coreType(at: index) {
        case .performance:
            return "P\(index + 1)"
        case .efficiency:
            return "E\(index - performanceCores + 1)"
        case .generic:
            return "Core \(index + 1)"
        }
    }

    /// Long-form description like "Apple M3 Pro · 12 cores (8P + 4E)" or
    /// "Intel Core i7-1068NG7 · 8 cores".
    var summary: String {
        if hasPerformanceEfficiencySplit {
            return "\(brand) · \(logicalCores) cores (\(performanceCores)P + \(efficiencyCores)E)"
        } else {
            return "\(brand) · \(logicalCores) core\(logicalCores == 1 ? "" : "s")"
        }
    }

    // MARK: - Detection (runs once at app startup)

    static let current: CPUInfo = detect()

    private static func detect() -> CPUInfo {
        let brand = (sysctlString("machdep.cpu.brand_string") ?? "Unknown CPU")
            .trimmingCharacters(in: .whitespaces)
        let physical = sysctlInt("hw.physicalcpu") ?? 0
        let logical = sysctlInt("hw.logicalcpu") ?? physical

        // `hw.nperflevels` = 2 on Apple Silicon (perflevel0 = P, perflevel1 = E),
        // 1 on Intel. We use this rather than parsing the brand string.
        let nperflevels = sysctlInt("hw.nperflevels") ?? 1
        let isAppleSilicon = nperflevels >= 2

        let perf = isAppleSilicon
            ? (sysctlInt("hw.perflevel0.logicalcpu") ?? 0)
            : 0
        let eff = isAppleSilicon
            ? (sysctlInt("hw.perflevel1.logicalcpu") ?? 0)
            : 0

        return CPUInfo(
            brand: brand,
            architecture: isAppleSilicon ? .appleSilicon : .intel,
            physicalCores: physical,
            logicalCores: logical,
            performanceCores: perf,
            efficiencyCores: eff
        )
    }

    // MARK: - sysctl helpers

    /// Read a sysctl string value by name. Returns `nil` if the key doesn't
    /// exist or the read fails.
    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }

    /// Read a sysctl integer. Tries 64-bit first, falls back to 32-bit since
    /// some keys are `int` and others are `quad`. Returns nil only if both
    /// attempts fail (key missing).
    private static func sysctlInt(_ name: String) -> Int? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }

        if size == MemoryLayout<Int64>.size {
            var value: Int64 = 0
            var s = size
            guard sysctlbyname(name, &value, &s, nil, 0) == 0 else { return nil }
            return Int(value)
        }
        if size == MemoryLayout<Int32>.size {
            var value: Int32 = 0
            var s = size
            guard sysctlbyname(name, &value, &s, nil, 0) == 0 else { return nil }
            return Int(value)
        }
        return nil
    }
}
