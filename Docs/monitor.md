# System Monitor

This document specifies the monitor feature. It is the companion to [AGENTS.md → System Monitoring Rules](../AGENTS.md#system-monitoring-rules), [Temperature and Fan Rules](../AGENTS.md#temperature-and-fan-rules), and [Menu Bar Rules](../AGENTS.md#menu-bar-rules). Where this document and AGENTS.md disagree, AGENTS.md wins.

The monitor is **read-only**. It samples system state, displays it in the main window and the menu bar, and never modifies anything. It does not kill processes, does not change settings, does not install helpers.

## Services Overview

| Service                 | Source                                                                  | Default interval (main) | Menu bar interval |
|-------------------------|-------------------------------------------------------------------------|-------------------------|-------------------|
| `CPUService`            | `host_processor_info(.cpuLoadInfo)` → per-core ticks; total CPU usage    | 1 s                     | 2 s               |
| `MemoryService`         | `host_statistics64(.hostVMInfo64)` → vm stats; pressure via `vm_pressure`| 1 s                     | 2 s               |
| `DiskService`           | `URLResourceKey.volumeAvailableCapacityKey` etc., plus DiskArbitration   | 2 s                     | 5 s               |
| `NetworkService`        | `NWPathMonitor` for connectivity; `getifaddrs` byte counters for rates  | 1 s                     | 2 s               |
| `ProcessService`        | `proc_listpids` + `proc_pidinfo` for top processes (own user)            | 2 s                     | — (not shown)     |
| `BatteryService`        | `IOPowerSources` public API                                              | 5 s                     | 5 s               |
| `TemperatureService`    | **Experimental** — see [Temperature & Fan](#temperature--fan-experimental) | off (flagged)        | off               |
| `FanService`            | **Experimental** — see [Temperature & Fan](#temperature--fan-experimental) | off (flagged)        | off               |
| `MenuBarMonitorService` | Aggregates above, throttled for menu bar display                         | —                       | drives the 2 s tick|

Intervals are *defaults*; the user can adjust within sane bounds (minimum 1 s per AGENTS.md → System Monitoring Rules).

## Sampling APIs (public only)

### CPU

`host_processor_info(_, PROCESSOR_CPU_LOAD_INFO, ...)` returns per-CPU tick counts:

- `CPU_STATE_USER`
- `CPU_STATE_SYSTEM`
- `CPU_STATE_IDLE`
- `CPU_STATE_NICE`

Compute usage as the delta of (user + system + nice) over the delta of total ticks, between consecutive samples. Never display absolute ticks.

`CPUService` exposes:

```swift
struct CPUSample {
    let timestamp: Date
    let totalUsage: Double          // 0.0...1.0
    let perCoreUsage: [Double]      // 0.0...1.0 per core
}
```

### Memory

`host_statistics64(_, HOST_VM_INFO64, ...)` returns `vm_statistics64_data_t`:

- `free_count`, `active_count`, `inactive_count`, `wire_count`, `compressor_page_count`, `internal_page_count`, `external_page_count`, etc.

Page size from `vm_kernel_page_size`.

Memory pressure: read `vm_pressure_monitor` via `host_statistics(.hostLoadInfo)` or via `os_proc_available_memory()` for own-process hints. Surface a pressure indicator (normal / warning / critical) rather than only raw numbers.

```swift
struct MemorySample {
    let timestamp: Date
    let totalBytes: UInt64
    let usedBytes: UInt64
    let activeBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let pressure: MemoryPressure    // .normal | .warning | .critical
}
```

### Disk

Per-volume capacity via `URL.resourceValues(forKeys:)`:

- `.volumeTotalCapacityKey`
- `.volumeAvailableCapacityKey`
- `.volumeAvailableCapacityForImportantUsageKey`
- `.volumeAvailableCapacityForOpportunisticUsageKey`
- `.volumeLocalizedNameKey`
- `.volumeIsRemovableKey`
- `.volumeIsInternalKey`

Use DiskArbitration (`DASessionCreate`, `DASessionScheduleWithRunLoop`) only if you need mount / unmount notifications. Read-only.

Disk *I/O throughput* (read/write per second) is **out of scope for v1** — `iostat`-like data requires entitlements or shelling out. Skip in v1; reserve for future.

```swift
struct DiskSample {
    let timestamp: Date
    let volumes: [VolumeInfo]
}

struct VolumeInfo {
    let name: String
    let mountPoint: URL
    let totalBytes: Int64
    let availableBytes: Int64
    let isInternal: Bool
    let isRemovable: Bool
}
```

### Network

Use **both** sources:

- `NWPathMonitor` for connectivity status (reachability, expensiveness, constrained, interface type).
- `getifaddrs` + `if_data` deltas for bytes-in / bytes-out per interface. Filter to active, non-loopback interfaces.

Compute throughput as the delta over the sample interval, scaled to bytes/sec.

```swift
struct NetworkSample {
    let timestamp: Date
    let interfaces: [InterfaceTraffic]
    let pathStatus: NWPath.Status
    let isExpensive: Bool
}

struct InterfaceTraffic {
    let name: String
    let kind: InterfaceKind        // wifi | ethernet | cellular | other
    let bytesInPerSec: UInt64
    let bytesOutPerSec: UInt64
}
```

### Process List

`proc_listpids(PROC_ALL_PIDS, 0, ...)` + `proc_pidpath` + `proc_pid_rusage(PID, RUSAGE_INFO_V4, ...)` for CPU / memory of own-user processes. Other users' processes are not surfaced.

```swift
struct ProcessSample {
    let timestamp: Date
    let top: [ProcessInfoSample]      // sorted by CPU descending, limit ~50
}

struct ProcessInfoSample {
    let pid: Int32
    let name: String
    let cpuPercent: Double
    let memoryBytes: UInt64
}
```

`ProcessService` is **observation only**. It does not call `kill`, `terminate`, or `signal`. The UI shows a list with a "Reveal in Activity Monitor" affordance — never a "Force quit" button.

### Battery

`IOPowerSources.copyPowerSourcesInfo()` + `IOPSCopyPowerSourcesList()` for state, capacity %, time-to-empty, is-charging. Public API, no entitlement.

```swift
struct BatterySample {
    let timestamp: Date
    let isPresent: Bool
    let isCharging: Bool
    let percent: Double?            // 0...1
    let timeToEmptyMinutes: Int?    // nil if charging / unknown
    let cycleCount: Int?
}
```

## Temperature & Fan (experimental)

[AGENTS.md → Temperature and Fan Rules](../AGENTS.md#temperature-and-fan-rules) is canonical. Implementation guidance:

- **Default state: off.** Behind a `Settings → Experimental → Temperature & fan monitoring` toggle, default `false`. No menu bar UI until toggled.
- **No private APIs.** Forbidden: undocumented SMC keys, `SMCKit`-style private channels, `IOAVAGXClient`, `AppleSMC` private symbols, anything copied from third-party reverse-engineering. Public Apple APIs only.
- **No kext, no helper.** No kernel extension, no privileged helper, no `sudo`.
- **Acceptable approach (initial sketch — to be reconsidered when the flag is enabled):**
  - On Apple Silicon: `IOHIDEventSystemClient` against the published `AppleHIDPowerSensor` family for temperatures, where Apple exposes any. If Apple does not expose a stable public reading, surface "Temperature sensors are unavailable on this device."
  - On Intel: similar approach against public IOKit registry entries.
- **Graceful absence.** If sensors are unavailable, the UI shows the literal text required by AGENTS.md:
  > Temperature sensors are unavailable on this device.
- **Independent failure.** A failure in `TemperatureService` or `FanService` must not affect any other monitor service. Each runs in its own task; errors are logged to OSLog `…/monitor` and surfaced as `.unavailable` in the UI.
- **No hardcoded sensor key list shipped to users.** Any per-model probe table lives in `Resources/Rules/sensors.json` with explicit fallbacks; missing entries return `.unavailable`.
- **Do not claim universal availability.** UI copy must not say "Temperature: 0°C" when reading failed — it says "Unavailable".

This module is reserved-only in v1. Do not implement readings before the flag is approved and the API choice is documented.

## Menu Bar Integration

`App/MenuBarController.swift` owns the `MenuBarExtra`. It:

- Subscribes to the **same** `CPUService`, `MemoryService`, `NetworkService`, `DiskService` instances as the main window. No duplicate sampling.
- Renders a compact label: e.g., `CPU 24% · MEM 12.3 GB · ↓ 1.2 MB/s ↑ 0.4 MB/s`.
- Refreshes its label at the menu bar interval (2 s). The underlying services may emit faster; the menu bar throttles its rendering, not the source.
- Does NOT show temperature or fan in v1 (flag-gated and off by default).
- Provides menu items:
  - **Open MacCleanerMonitor** — opens the main window.
  - **Quit** — quits the app.
- Does NOT include scan / clean / uninstall triggers. The menu bar is a status surface only.
- Does NOT enable launch at login without explicit user consent in Settings.

## Concurrency

- Each service owns a `Task` loop that samples on its interval, publishes via `AsyncStream<Sample>` (or `@Published` on an `@MainActor` view model that consumes a `Combine` publisher).
- Cancellation: services are cancellable; the app cancels them on window close (for views that don't need background data) and on app termination.
- All view-model state is `@MainActor`; samples hop to the main actor at publish time, not at sampling time.
- Sampling never blocks on file I/O. Anything beyond a few microseconds (rare here) runs off the sampling timer.

## Persistence

- Monitor samples are **not** persisted by default. The UI shows a rolling in-memory window (e.g., last 60 samples).
- A future task may add opt-in time-series persistence for the dashboard. Not in scope for v1.
- Settings (intervals, experimental flags) live in `UserDefaults`.

## Charts

Per [AGENTS.md → Tech Stack](../AGENTS.md#tech-stack), use Swift Charts if available in the deployment target. No third-party charting library.

## UI Requirements

[AGENTS.md → UI Rules](../AGENTS.md#ui-rules) and [Menu Bar Rules](../AGENTS.md#menu-bar-rules) are canonical. Specifically for monitor:

- Show CPU total + per-core, memory used / total + pressure, disk usage per internal volume, network throughput per active interface.
- Show "Unavailable" states clearly when a sensor / metric isn't accessible.
- Process list (main window only) is read-only with a "Reveal in Activity Monitor" affordance.
- Battery shown only if present.
- Temperature / fan panels hidden entirely when the experimental flag is off.

## Failure Modes & Logging

- Any sampling failure logs to OSLog `…/monitor` at `.error` per [Docs/safety.md → Audit & Logging](safety.md#audit--logging), with the service name and a brief reason. Never log path contents or process arguments.
- Each service has a backoff: if it fails 3 consecutive samples, it pauses for 30 s before retrying.
- A persistent failure surfaces as "Unavailable" in the UI, not silent zeros.

## Testing

Per [AGENTS.md → Testing Requirements](../AGENTS.md#testing-requirements):

- `DiskService` — fixture-based capacity math.
- `CPUService` — delta computation from injected tick samples (test does not call Mach APIs directly; it uses the service's pure-function helpers).
- `MemoryService` — page-count → byte conversion, pressure mapping.
- `NetworkService` — delta computation from injected `if_data` snapshots.
- `BatteryService` — parsing of fixture `IOPowerSources` snapshots (record real ones and replay).
- `TemperatureService` / `FanService` — fallback behavior when sensors return errors / are missing; never run against real hardware in CI.
- `MenuBarMonitorService` — verifies it consumes existing publishers and doesn't open new sampling timers.

Use dependency injection so services receive sources/clocks for testability:

```swift
protocol CPUTickSource { func read() throws -> [CPUTicks] }
protocol Clock { var now: Date { get } }
```

## Cross-References

- [AGENTS.md → System Monitoring Rules](../AGENTS.md#system-monitoring-rules)
- [AGENTS.md → Temperature and Fan Rules](../AGENTS.md#temperature-and-fan-rules)
- [AGENTS.md → Menu Bar Rules](../AGENTS.md#menu-bar-rules)
- [Docs/architecture.md → Monitor data flow](architecture.md#monitor)
- [Docs/permissions.md → CPU / memory / disk / network monitor](permissions.md#required-permissions-by-feature)
- [Docs/safety.md → Audit & Logging](safety.md#audit--logging)
