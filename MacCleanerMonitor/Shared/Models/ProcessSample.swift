import Foundation

/// A snapshot of the running processes on the current user account at a point
/// in time. Per [Docs/monitor.md → Process List](../../Docs/monitor.md) this is
/// read-only — the UI shows it for visibility, never with kill / terminate
/// affordances.
struct ProcessSample: Sendable, Hashable, Codable {
    let timestamp: Date
    /// Sorted in the order requested by the consumer (caller decides). The
    /// service returns by `memoryBytes` descending; the UI may re-sort.
    let processes: [ProcessInfoSample]
}

struct ProcessInfoSample: Identifiable, Sendable, Hashable, Codable {
    /// Unix process ID. Stable for the lifetime of the process; reused after.
    let pid: Int32
    /// Last path component of `proc_pidpath` (executable name). For
    /// `/Applications/Foo.app/Contents/MacOS/Foo`, this is "Foo". Long bundle
    /// names get truncated by `proc_name(16)`, so we use the path-derived
    /// version which keeps the full name.
    let name: String
    /// Full executable path. Used by "Reveal in Finder" affordances and tooltips.
    let executablePath: String
    /// `ri_phys_footprint` from `proc_pid_rusage(RUSAGE_INFO_V4)`. This is the
    /// value Activity Monitor's "Memory" column shows — compressed pages,
    /// internal RSS, plus accounting Apple does on top.
    let memoryBytes: UInt64

    /// `pid` is unique per snapshot.
    var id: Int32 { pid }
}
