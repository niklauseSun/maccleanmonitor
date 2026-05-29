# Architecture

This document describes the implementation architecture of MacCleanerMonitor. It is the companion to [AGENTS.md](../AGENTS.md), which defines the canonical module list, models, and rules. Where this document and AGENTS.md disagree, AGENTS.md wins.

This file specifies the *how* of the structure already listed in [AGENTS.md → Expected Project Structure](../AGENTS.md#expected-project-structure) and [AGENTS.md → Core Modules](../AGENTS.md#core-modules): layer boundaries, data flow, concurrency, storage, and how features talk to Core.

## Layer Model

Four layers. Dependencies only point downward.

```text
App     ─┐
         ▼
Features ─► Core ─► Shared
```

| Layer    | Contents                                                                    | May import                           |
|----------|-----------------------------------------------------------------------------|--------------------------------------|
| App      | `MacCleanerMonitorApp`, `AppDelegate`, `MenuBarController`                  | Features, Shared                     |
| Features | SwiftUI views, view models, navigation, per-feature coordinators            | Core, Shared                         |
| Core     | Pure services: scanners, executors, rule engine, monitor sources, storage   | Shared (system frameworks only)      |
| Shared   | Models (`CleanPlan`, `RiskLevel`, ...), components, utils, extensions       | System frameworks only               |

**Hard rules:**

- `Core` never imports `Features` or `App`.
- `Shared` never imports `Core`, `Features`, or `App`.
- Reverse dependencies require a PR-level justification AND an update to this document.
- UI logic (SwiftUI views, view models) never imports `FileManager.removeItem`. All filesystem mutation goes through `Core/.../*Executor` and `TrashService`.

## Module Map

Authoritative module list lives in [AGENTS.md → Core Modules](../AGENTS.md#core-modules). Folder placement:

```text
Core/
├── Scanner/              # FileScanner, DirectoryScanner, LargeFileScanner
├── Cleaner/              # CacheScanner, LogScanner, WeChatScanner, DeveloperCacheScanner
│                         # CleanPlanBuilder, CleanExecutor, CleanHistoryService
│                         # TrashService lives here (alongside CleanExecutor) — single deletion gateway
├── Uninstaller/          # InstalledAppScanner, AppBundleReader, AppIconLoader,
│                         # AppSizeCalculator, LeftoverScanner, UninstallPlanBuilder,
│                         # UninstallExecutor, RunningAppDetector, UninstallHistoryService
├── Monitor/              # CPUService, MemoryService, DiskService, NetworkService,
│                         # ProcessService, TemperatureService, FanService, BatteryService,
│                         # MenuBarMonitorService
├── Rules/                # RuleEngine, RiskClassifier
├── Storage/              # SwiftData or Core Data stack, JSON rule loader
├── Permissions/          # FullDiskAccessChecker, UserSelectedFolderBookmarkStore, TCCStateProbe
└── Security/             # PathGuard, hashing utilities for log digests
```

Notes:

- `TrashService` is logically separate but physically lives in `Core/Cleaner/` (next to `CleanExecutor`) since AGENTS.md groups them. Both `Cleaner` and `Uninstaller` import it.
- `PathGuard` lives in `Core/Security/` because both Cleaner and Uninstaller use it.
- `Resources/Rules/*.json` holds the rule data; `Core/Rules` holds the engine that loads and evaluates them.

## Data Flow

### Cleaner

```text
[User picks scan scope]
        │
        ▼
FileScanner / DirectoryScanner / CacheScanner / DeveloperCacheScanner / WeChatScanner
        │   yields ScanResult { url, size, mtime, hint? }
        ▼
RuleEngine.classify(_:)  ──► matches against Resources/Rules/*.json
        │   yields ClassifiedItem { ...scan, category, ruleId? }
        ▼
RiskClassifier.risk(for:) ──► returns RiskLevel; unmatched ⇒ category=.unknown
        │
        ▼
CleanPlanBuilder.build(_:) ──► returns CleanPlan
        │
        ▼
Features/Cleaner UI ──► user edits selection (defaults per Docs/safety.md)
        │   on Confirm
        ▼
CleanExecutor.execute(_:)
        │   for each selected item:
        │     PathGuard.assert(url)
        │     TrashService.trash([url], source: .cleaner)
        ▼
CleanReport
        │
        ▼
CleanHistoryService.record(_:)
```

### Uninstaller

```text
InstalledAppScanner    ──► [InstalledApp] from /Applications & ~/Applications
        │   excludes system paths (see Docs/uninstaller.md)
        ▼
User selects one InstalledApp
        ▼
AppBundleReader        ──► reads Info.plist (no mutation)
AppSizeCalculator      ──► computes bundle size
RunningAppDetector     ──► is the app currently running?
LeftoverScanner        ──► scans ~/Library/{Application Support,Caches,Preferences,Logs,
                          Saved Application State,Containers,Group Containers,
                          HTTPStorages,WebKit} for matches by bundle ID / name / vendor
        │
        ▼
UninstallPlanBuilder   ──► UninstallPlan with default-selection rules from
                          Docs/uninstaller.md and AGENTS.md → App Leftover Scan Rules
        │
        ▼
Features/Uninstaller UI ──► user reviews, may unselect any item, sees running-app warning
        │   on Confirm
        ▼
UninstallExecutor
        │   for each selected item:
        │     PathGuard.assert(url)
        │     TrashService.trash([url], source: .uninstaller)
        ▼
UninstallReport
        │
        ▼
UninstallHistoryService.record(_:)
```

### Monitor

Monitor is a continuous, read-only pipeline. See [Docs/monitor.md](monitor.md) for sampling details.

```text
Timer (1s default)
   │
   ▼
[CPUService, MemoryService, DiskService, NetworkService, BatteryService,
 TemperatureService (experimental), FanService (experimental)]
   │   each publishes a snapshot via Combine / AsyncStream
   ▼
MonitorViewModel (Features/Monitor) ──► main-window UI
MenuBarMonitorService (App)         ──► menu bar UI (2s interval, fewer fields)
```

Both consumers subscribe to the same underlying sources — no duplicate sampling.

## Concurrency

- **All filesystem IO runs off the main thread.** Use `Task.detached` or a dedicated background queue. UI updates hop back via `@MainActor` or `MainActor.run { }`.
- **Scanners.** Implement as `actor`s (or `Sendable` value types) that expose `AsyncStream<ScanResult>` for progress reporting. Cancellable via `Task.cancel()`; check `Task.isCancelled` at each directory boundary.
- **Executors.** Sequential per-batch by default. Each item is independent; one failure does not abort. Optionally parallelize at the file level with `withTaskGroup` and a small concurrency cap (e.g., 4) — but only after benchmarks show benefit, since Trash operations on a single volume serialize anyway.
- **Monitor services.** Use `Timer.publish(every:on:in:)` on a background `RunLoop`, or `Task { while !cancelled { try await Task.sleep(); … } }`. Minimum interval 1 second (AGENTS.md → System Monitoring Rules).
- **View models.** Mark as `@MainActor`. Use `@Observable` (macOS 14+) or `ObservableObject` consistently across the codebase — pick one in the first Features PR.
- **Cancellation.** Every scan is cancellable. Cancel on view disappear, on user action, and on app termination. Long-running scans must check cancellation between enumerator iterations.

## Storage

- **History** (`CleanReport`, `UninstallReport`): SwiftData if deployment target ≥ macOS 14, otherwise Core Data. Choose at project init; do not mix.
- **Rules**: `Resources/Rules/*.json` shipped with the bundle. Loaded by `Core/Storage` rule loader at startup; cached in-memory. No remote rule fetches in scope.
- **User preferences**: `UserDefaults` for simple toggles (verbose logging, polling intervals); SwiftData / Core Data for richer state (saved scopes, security-scoped bookmarks).
- **Security-scoped bookmarks** for any folder the user grants access to outside the sandbox-default paths. Persist in the storage layer with the `withSecurityScopedAccess` helper utility in `Shared/Utils/`.

## Rule File Format

`Resources/Rules/*.json` defines what each scanner can match. Schema (illustrative):

```json
{
  "id": "xcode.derived-data",
  "category": "developerCache",
  "defaultRisk": "medium",
  "directoryAllowed": true,
  "match": {
    "pathGlob": "~/Library/Developer/Xcode/DerivedData/*",
    "minDepth": 1,
    "maxDepth": 1
  },
  "reason": "Xcode derived build artifacts can be regenerated by rebuilding."
}
```

- Globs resolve `~` to the running user's home.
- `directoryAllowed: true` is the opt-in flag PathGuard checks (default deny for directory deletion).
- Risk is *default*; the user can opt in to higher actions but the engine never produces a lower risk than declared.

Rules are versioned in source control. Changing a rule must update snapshot tests.

## Menu Bar Integration

- Use `MenuBarExtra` (macOS 13+). `App/MenuBarController.swift` owns the menu bar item.
- The menu bar consumes the *same* `MonitorService` instances as the main window — no second sampling pipeline.
- Menu bar uses a slower interval (default 2 s) by reading values that the underlying services already publish at their native rate. The menu bar throttles its rendering; it does not throttle the data source.
- The menu bar must not trigger scans, cleans, or uninstalls. It can open the main window and quit the app.

## Testing Strategy

Mirrors [AGENTS.md → Testing Requirements](../AGENTS.md#testing-requirements). Architectural specifics:

- `Tests/` mirrors the source tree: `Tests/Core/Cleaner/`, `Tests/Core/Uninstaller/`, `Tests/Core/Monitor/`, etc.
- Filesystem fixtures live under `Tests/Fixtures/` and `FileManager.default.temporaryDirectory`.
- `MockTrashService`, `MockFileManager`, `MockRunningAppDetector` live under `Tests/Mocks/`.
- Snapshot tests for rule engine; goldens stored under `Tests/Snapshots/`.
- No test writes to real user directories or real `~/.Trash`.
- Build target separation: prefer a single Xcode target with `@testable import` for now; consider an SPM-style modularization only if it adds value.

## Build & Run

Per [AGENTS.md → Build and Validation](../AGENTS.md#build-and-validation):

```bash
xcodebuild -scheme MacCleanerMonitor -configuration Debug build
xcodebuild test -scheme MacCleanerMonitor
```

Add `swiftlint` to the run-script build phase only if a `.swiftlint.yml` exists.

## Cross-References

- [AGENTS.md → Expected Project Structure](../AGENTS.md#expected-project-structure)
- [AGENTS.md → Core Modules](../AGENTS.md#core-modules)
- [Docs/safety.md → Deletion Pipeline](safety.md#deletion-pipeline-state-machine)
- [Docs/uninstaller.md](uninstaller.md)
- [Docs/monitor.md](monitor.md)
- [Docs/permissions.md](permissions.md)
