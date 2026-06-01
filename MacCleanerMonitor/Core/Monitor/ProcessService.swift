import Foundation
import Darwin
import OSLog

/// Lists running processes on the current user account and reports their
/// memory footprint via `proc_pid_rusage(RUSAGE_INFO_V4)`. Read-only: this
/// service never sends signals, never kills processes, never inspects argv
/// or environment. Per Docs/monitor.md it's observation only.
///
/// Coverage: own-user processes. `proc_listpids(PROC_ALL_PIDS, ...)` returns
/// every PID on the system but `proc_pid_rusage` requires sufficient
/// privileges, and on macOS that means "same UID OR root". We silently skip
/// PIDs we can't read — most are system daemons under launchd as `_<uid>`
/// (e.g. `_coreaudiod`) which is the right behavior for a user-facing list.
struct ProcessService: Sendable {
    enum Failure: LocalizedError, Sendable, Equatable {
        case listFailed(errno: Int32)

        var errorDescription: String? {
            switch self {
            case .listFailed(let e):
                return "proc_listpids failed (errno=\(e))"
            }
        }
    }

    /// Hard cap on returned rows. The UI only displays ~20–50 at a time, and
    /// the sort + view-update cost grows with the list size. Higher caps are
    /// trivial syscalls (~1 ms each) but blow up the @Published payload.
    static let defaultLimit = 50

    /// Returns the top-N processes by memory footprint, descending. `limit ==
    /// 0` returns all visible processes. `nil` limit applies the default cap.
    func sample(limit: Int? = nil) async throws -> ProcessSample {
        let pids = try Self.listAllPIDs()
        var samples: [ProcessInfoSample] = []
        samples.reserveCapacity(pids.count)
        for pid in pids where pid > 0 {
            if let info = Self.read(pid: pid) {
                samples.append(info)
            }
        }
        samples.sort { $0.memoryBytes > $1.memoryBytes }
        let effective = limit ?? Self.defaultLimit
        let trimmed = (effective > 0 && samples.count > effective)
            ? Array(samples.prefix(effective))
            : samples
        Self.log.notice("Process sample: scanned=\(pids.count, privacy: .public) readable=\(samples.count, privacy: .public) returned=\(trimmed.count, privacy: .public)")
        return ProcessSample(timestamp: Date(), processes: trimmed)
    }

    // MARK: - PID enumeration

    private static func listAllPIDs() throws -> [pid_t] {
        // Probe required buffer size by calling with NULL buffer.
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0 else {
            throw Failure.listFailed(errno: errno)
        }
        // Pad +50 PIDs of headroom — between probe and read more processes
        // may have spawned. Without headroom new PIDs get truncated; we'd
        // rather read a few extra than miss the busiest user app.
        let slots = Int(needed) / MemoryLayout<pid_t>.size + 50
        var buffer = [pid_t](repeating: 0, count: slots)
        let written = buffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            proc_listpids(UInt32(PROC_ALL_PIDS),
                          0,
                          ptr.baseAddress,
                          Int32(slots * MemoryLayout<pid_t>.size))
        }
        guard written > 0 else {
            throw Failure.listFailed(errno: errno)
        }
        let count = Int(written) / MemoryLayout<pid_t>.size
        return Array(buffer.prefix(count))
    }

    // MARK: - Per-PID read

    /// Per-PID lookup using `proc_pidinfo(PROC_PIDTASKINFO)`. We previously
    /// tried `proc_pid_rusage(RUSAGE_INFO_V4)` for `ri_phys_footprint`, but
    /// the `rusage_info_t *` typedef (a `void **`) makes the Swift binding
    /// require a `withMemoryRebound` dance that some macOS versions silently
    /// reject (returns non-zero, no rusage written). `proc_pidinfo` takes a
    /// plain `UnsafeMutableRawPointer` and is the canonical low-level API
    /// for per-process info from Swift.
    ///
    /// `pti_resident_size` is RSS in bytes — not exactly Activity Monitor's
    /// "Memory" column (which adds compressed pages on top via the
    /// rusage path) but very close, and stable across macOS versions.
    private static func read(pid: pid_t) -> ProcessInfoSample? {
        // 1. Executable path. `proc_pidpath` returns 0 on failure, which is
        //    normal for other-user processes — we silently skip them.
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4) // PROC_PIDPATHINFO_MAXSIZE
        let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        guard pathLen > 0 else { return nil }
        let path = String(cString: pathBuf)
        let name = (path as NSString).lastPathComponent

        // 2. Task info — gives us RSS via pti_resident_size.
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let got = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr, size)
        }
        // proc_pidinfo returns the number of bytes written, which must equal
        // `size` for the struct to be fully populated.
        guard got == size else { return nil }

        return ProcessInfoSample(
            pid: pid,
            name: name,
            executablePath: path,
            memoryBytes: info.pti_resident_size
        )
    }

    private static let log = Logger(subsystem: "MacCleanerMonitor", category: "monitor.process")
}
