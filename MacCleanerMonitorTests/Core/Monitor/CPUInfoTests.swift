import XCTest
#if canImport(MacCleanerMonitor)
@testable import MacCleanerMonitor
#endif

final class CPUInfoTests: XCTestCase {

    // MARK: - Helpers

    private func make(arch: CPUInfo.Architecture,
                      perf: Int,
                      eff: Int,
                      brand: String = "Test CPU") -> CPUInfo {
        CPUInfo(
            brand: brand,
            architecture: arch,
            physicalCores: perf + eff,
            logicalCores: perf + eff,
            performanceCores: perf,
            efficiencyCores: eff
        )
    }

    // MARK: - coreType mapping (Apple Silicon)

    func test_appleSilicon_firstPCoresAreClassifiedAsPerformance() {
        let info = make(arch: .appleSilicon, perf: 8, eff: 4)
        XCTAssertEqual(info.coreType(at: 0), .performance)
        XCTAssertEqual(info.coreType(at: 7), .performance, "last P-core is index 7 when perf=8")
    }

    func test_appleSilicon_remainingCoresAreClassifiedAsEfficiency() {
        let info = make(arch: .appleSilicon, perf: 8, eff: 4)
        XCTAssertEqual(info.coreType(at: 8), .efficiency, "first E-core is index 8 when perf=8")
        XCTAssertEqual(info.coreType(at: 11), .efficiency, "last E-core is index 11 (8 + 4 - 1)")
    }

    func test_appleSilicon_indexBeyondTotal_isGeneric() {
        let info = make(arch: .appleSilicon, perf: 8, eff: 4)
        XCTAssertEqual(info.coreType(at: 12), .generic, "out of bounds returns generic, not crash")
        XCTAssertEqual(info.coreType(at: 99), .generic)
    }

    // MARK: - coreType mapping (Intel)

    func test_intel_allCoresAreGeneric() {
        let info = make(arch: .intel, perf: 0, eff: 0)
        XCTAssertEqual(info.coreType(at: 0), .generic)
        XCTAssertEqual(info.coreType(at: 3), .generic)
    }

    func test_appleSiliconWithZeroSplit_treatsAllAsGeneric() {
        // Edge case: architecture says Apple Silicon but no perf/eff counts
        // (sysctl read failed). Should NOT mislabel — fall back to .generic.
        let info = CPUInfo(
            brand: "Apple M1",
            architecture: .appleSilicon,
            physicalCores: 4, logicalCores: 4,
            performanceCores: 0, efficiencyCores: 0
        )
        XCTAssertFalse(info.hasPerformanceEfficiencySplit)
        XCTAssertEqual(info.coreType(at: 0), .generic)
    }

    // MARK: - coreLabel

    func test_coreLabel_appleSilicon_useshPEPrefix() {
        let info = make(arch: .appleSilicon, perf: 8, eff: 4)
        XCTAssertEqual(info.coreLabel(at: 0), "P1", "P-cores labeled 1-indexed")
        XCTAssertEqual(info.coreLabel(at: 7), "P8")
        XCTAssertEqual(info.coreLabel(at: 8), "E1", "E-core numbering restarts from 1")
        XCTAssertEqual(info.coreLabel(at: 11), "E4")
    }

    func test_coreLabel_intel_usesGenericCorePrefix() {
        let info = make(arch: .intel, perf: 0, eff: 0)
        XCTAssertEqual(info.coreLabel(at: 0), "Core 1", "Intel cores labeled 1-indexed, no P/E split")
        XCTAssertEqual(info.coreLabel(at: 3), "Core 4")
    }

    // MARK: - summary

    func test_summary_appleSilicon_includesPEBreakdown() {
        let info = make(arch: .appleSilicon, perf: 8, eff: 4, brand: "Apple M3 Pro")
        XCTAssertEqual(info.summary, "Apple M3 Pro · 12 cores (8P + 4E)")
    }

    func test_summary_intel_singleCore_grammar() {
        let info = CPUInfo(
            brand: "Intel Core i3",
            architecture: .intel,
            physicalCores: 1, logicalCores: 1,
            performanceCores: 0, efficiencyCores: 0
        )
        XCTAssertEqual(info.summary, "Intel Core i3 · 1 core",
                       "singular grammar: '1 core' not '1 cores'")
    }

    func test_summary_intel_multipleCores() {
        let info = CPUInfo(
            brand: "Intel Core i7-1068NG7",
            architecture: .intel,
            physicalCores: 4, logicalCores: 8,
            performanceCores: 0, efficiencyCores: 0
        )
        XCTAssertEqual(info.summary, "Intel Core i7-1068NG7 · 8 cores")
    }

    // MARK: - .current (runs against real hardware)

    func test_current_returnsSaneValuesOnHost() {
        let info = CPUInfo.current
        XCTAssertFalse(info.brand.isEmpty, "brand should never be empty on a real Mac")
        XCTAssertGreaterThan(info.logicalCores, 0, "every Mac has at least 1 logical core")
        XCTAssertGreaterThanOrEqual(info.physicalCores, 1)
        XCTAssertLessThanOrEqual(info.physicalCores, info.logicalCores,
                                  "physical never exceeds logical (logical = physical * SMT)")
        if info.architecture == .appleSilicon {
            XCTAssertEqual(info.performanceCores + info.efficiencyCores, info.logicalCores,
                           "P + E should sum to logical on Apple Silicon")
        }
    }
}
