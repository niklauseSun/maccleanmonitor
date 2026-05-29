# Safety Model

This document is the implementation companion to the **Safety Rules**, **Protected Paths**, **Risk Levels**, **File Categories**, **CleanPlan Requirements**, **WeChat Rules**, **Developer Cache Rules**, and **Logging Rules** sections of [AGENTS.md](../AGENTS.md). Where this document and AGENTS.md disagree, AGENTS.md wins.

This file expands on the *how*: deletion pipeline state machine, `PathGuard` algorithm, `TrashService` contract, audit format, and test patterns.

## Vocabulary (canonical)

The following are defined in [AGENTS.md](../AGENTS.md) — this section just points to them.

- [`RiskLevel`](../AGENTS.md#risk-levels): `safe | medium | high | protected`. There is no "low" or "unknown" risk level. Unknown files are unmatched files; the policy is "unmatched ⇒ never default-selected, never treated as `safe`" (see [Unknown Files](#unknown-files) below).
- [`FileCategory`](../AGENTS.md#file-categories): `cache | log | download | largeFile | duplicate | developerCache | wechatFile | browserCache | appLeftover | dockerCache | unknown`.
- [`CleanPlan` / `CleanItem` / `CleanAction`](../AGENTS.md#cleanplan-requirements).
- [`UninstallPlan` / `UninstallItem` / `UninstallItemType`](../AGENTS.md#uninstallplan-requirements).
- [Protected Paths](../AGENTS.md#protected-paths).

## Deletion Pipeline (state machine)

Every destructive feature — `Cleaner`, `Uninstaller`, future leftover analyzer — passes through the same six states. State transitions are one-way; failure jumps to `Reported`, not back to `Scanning`.

```text
Idle → Scanning → Classifying → Planning → Confirming → Executing → Reported
                                              │            │
                                              └─ Cancel ──┘  (Cancel returns to Idle with empty Report)
```

Component map:

| State       | Owner                                             | Output                                |
|-------------|---------------------------------------------------|---------------------------------------|
| Scanning    | `FileScanner` / `DirectoryScanner` / etc.         | `[ScanResult]` (path, size, mtime)    |
| Classifying | `RuleEngine` + `RiskClassifier`                   | `[ClassifiedItem]` (+ category, risk) |
| Planning    | `CleanPlanBuilder` / `UninstallPlanBuilder`       | `CleanPlan` / `UninstallPlan`         |
| Confirming  | Feature view (`Features/Cleaner` etc.)            | User-edited plan                      |
| Executing   | `CleanExecutor` / `UninstallExecutor`             | `CleanReport` / `UninstallReport`     |
| Reported    | `CleanHistoryService` / `UninstallHistoryService` | History entry written, UI updated     |

A `CleanPlan` (or `UninstallPlan`) is frozen at the **Confirming → Executing** transition. Executors operate on the snapshot. If the user wants to revise selection, the feature returns to **Planning** and produces a new plan; it does not mutate the in-flight one.

## PathGuard

`PathGuard` is the gatekeeper between `Planning` and `Executing`. Every executor MUST run every candidate `URL` through `PathGuard.assert(_:)` before passing it to `TrashService`. The guard's job is to refuse paths that the rule engine should never have produced, treating them as a programming error.

Required checks, in order:

1. **Standardize** the URL (`url.standardizedFileURL.resolvingSymlinksInPath()`). Reject if standardization changes a leading `/Users/<user>` to anything outside `$HOME`.
2. **Reject** if the resolved path equals or is an ancestor of any [Protected Path](../AGENTS.md#protected-paths).
3. **Reject** if any component of the *resolved* path contains `..` (a defense in depth — `URL.standardized` should remove them).
4. **Reject** if the path equals `/Applications` or `~/Applications` themselves.
5. **Reject** if the path is under `/System/Applications`, `/System/Library`, or `/Library/Apple`.
6. **Reject** if `FileManager.default.fileExists(atPath:isDirectory:)` reports a directory AND the matched rule does not have a `directoryAllowed: true` flag. (Default deny for directory-level deletion; rules opt in case-by-case — e.g., Xcode `DerivedData/<project>`.)
7. **Reject** if the path is a symlink whose target resolves outside the rule's expected root (defense against symlink swap attacks during the time between scan and execute).
8. **Reject** unknown paths with `risk == nil` or `category == .unknown` unless the user has explicitly confirmed each one (the executor passes a per-item flag).

`PathGuard` throws structured errors (`PathGuardError.protected`, `.outsideHome`, `.symlinkEscape`, `.directoryNotAllowed`, `.unknownNotConfirmed`). Executors record the rejection in the report and continue with the next item — they do not abort the batch.

## Unknown Files

A path that no rule matches is classified `category = .unknown` and **has no `RiskLevel` until the user makes a decision**. UI surfaces unknowns in their own group with these rules:

- Never default-selected.
- No "select all" affordance on the unknown group.
- Each unknown selection requires per-item confirmation in the confirmation dialog.
- `PathGuard` rejects unknowns unless the executor passes `userConfirmedUnknowns: Set<URL>` containing the path.

## TrashService Contract

`TrashService` is the single, audited file-removal gateway. It is one of the modules listed under [Cleaner modules in AGENTS.md](../AGENTS.md#core-modules); both `CleanExecutor` and `UninstallExecutor` call into it.

**Contract:**

- **Sole entry point for removal.** No other module — `Cleaner`, `Uninstaller`, `LeftoverScanner`, `Monitor`, tests, scripts — may call `FileManager.removeItem`, `unlink`, `NSWorkspace.recycle`, or `FileManager.trashItem` directly. Code review must reject any such call outside `TrashService`.
- **Default mechanism.** `FileManager.default.trashItem(at:resultingItemURL:)`. Fallback to `NSWorkspace.shared.recycle(_:completionHandler:)` only when `trashItem` returns a known transient error (e.g., `NSFileWriteVolumeReadOnlyError`).
- **Never permanent.** There is no permanent-delete code path in scope. If one is ever added, it MUST be a separately named method, take an explicit `confirmation: PermanentDeletionConfirmation` token, be excluded from any automated flow, and require a docs amendment.
- **Idempotent.** Calling on a non-existent path returns `.success(noOp: true)`.
- **Per-item independence.** Each item runs in its own `do/catch`. One failure never aborts the batch. Failures are aggregated into the report.
- **Pre-flight PathGuard.** `TrashService` re-asserts via `PathGuard` even though executors already did. Defense in depth.
- **Audit.** Each attempt logs to OSLog (`subsystem = bundleID`, `category = "trash"`) at `.notice`, including: source feature (`cleaner` / `uninstaller`), path digest (SHA-256 truncated to 12 hex chars), size, success/error code. Full path is logged only at `.debug` and only when the user has enabled debug logging in Settings.
- **Tested only against temp directories.** All unit tests operate inside `FileManager.default.temporaryDirectory`. No test may write to or remove from a real user directory or the real `~/.Trash`. Tests use a `MockTrashService` or a sandboxed real implementation pointed at a temp subtree.

Illustrative surface (not normative — match the project's style):

```swift
protocol TrashService {
    func trash(_ urls: [URL], source: TrashSource) async -> [TrashResult]
}

enum TrashSource { case cleaner, uninstaller, leftovers }

struct TrashResult {
    let url: URL
    let outcome: Outcome
    enum Outcome {
        case trashed(resultingURL: URL)
        case noOp                    // path did not exist
        case rejected(PathGuardError)
        case failed(Error)
    }
}
```

## WeChat Specifics

[AGENTS.md → WeChat Rules](../AGENTS.md#wechat-rules) is canonical. Implementation notes:

- The WeChat scanner uses `FileManager.default.enumerator(at:includingPropertiesForKeys:options:)` with `[.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey]` — no content reads.
- File classification (image/video/audio/file/backup) is by extension and parent-directory name, never by content sniffing.
- Any path containing `Message/` as a directory component (other than well-known `MessageTemp/` subdirs documented in rules) MUST be classified `high` or `protected`. Add a unit test that proves any `Message_*.db`, `Message_*.db-wal`, `Message_*.db-shm` is `protected`.
- The WeChat surface is read-only for analysis. To delete WeChat caches the user goes through the normal Cleaner flow with a generated `CleanPlan`.

## Process & System Constraints

- **No process termination** as a default behavior. `RunningAppDetector` only detects and surfaces; it does not call `terminate(_:)` or `forceTerminate(_:)`.
- If a graceful quit is ever needed (e.g., during uninstall of a running app), it requires explicit per-app user consent in the confirmation dialog. `forceTerminate(_:)` is out of scope entirely.
- **No memory purging**, `purge`, swap clearing, or vm tuning.
- **No LaunchAgent / LaunchDaemon unloads** outside an explicit `UninstallPlan` whose item is `category = .appLeftover` and `riskLevel = .medium` or higher, requiring per-item user selection.
- **No privileged helpers** installed unless explicitly requested in a future task. The default is no helper, no SMJobBless / SMAppService usage.

## Audit & Logging

Per [AGENTS.md → Logging Rules](../AGENTS.md#logging-rules), use OSLog. This document specifies the record shapes:

| Event                    | Subsystem (bundle id) / Category | Level     | Fields                                                                      |
|--------------------------|----------------------------------|-----------|-----------------------------------------------------------------------------|
| Scan start / end         | `…/scan`                         | `.notice` | feature, rootURL digest, item count, duration                               |
| PathGuard rejection      | `…/guard`                        | `.notice` | feature, reason, path digest, size                                          |
| Trash attempt success    | `…/trash`                        | `.notice` | feature, path digest, size, resulting-URL digest                            |
| Trash attempt failure    | `…/trash`                        | `.error`  | feature, path digest, size, error code, error domain                        |
| Permission denied        | `…/permissions`                  | `.error`  | feature, kind (`fda`, `userSelectedFolder`, ...), path digest               |
| Monitor sampling failure | `…/monitor`                      | `.error`  | service (`cpu`, `memory`, `disk`, `network`, `temperature`, `fan`), reason  |

Default level **never** records file *contents*, full paths of user files, chat text, or auth tokens. `.debug` level may include full paths and is only enabled by Settings → "Verbose logging" with an explanation.

History persistence (via `CleanHistoryService` / `UninstallHistoryService`) keeps `CleanReport` and `UninstallReport` records for at least 30 days. Retention is user-configurable but never zero by default.

## Testing Patterns

[AGENTS.md → Testing Requirements](../AGENTS.md#testing-requirements) lists what to test. This section specifies *how*.

- **Fixture root.** All filesystem tests stand up a fresh subtree under `FileManager.default.temporaryDirectory.appendingPathComponent("MacCleanerMonitorTests-\(UUID())")` and tear it down at end-of-test.
- **Fixture builders.** Add a `FilesystemFixture` helper in `Tests/Helpers/` that can lay out trees declaratively (e.g., from a dictionary). Keeps tests readable.
- **TrashService in tests.** Use a `MockTrashService` that records calls and simulates outcomes — or a real `TrashService` whose `PathGuard` is restricted to the fixture root via dependency injection. Never let the real `FileManager.trashItem` run against a path outside the fixture.
- **PathGuard tests.** Exhaustively test each protected path, symlink escape, `..` injection, directory-vs-file rules. These are the most security-sensitive tests in the project.
- **Rules engine.** Snapshot tests over fixture trees. A change to `Resources/Rules/*.json` should produce a diff in snapshot tests, forcing review.
- **`.app` bundle fixtures.** For uninstaller tests, ship hand-crafted minimal `Test.app` bundles under `Tests/Fixtures/` with synthesized `Info.plist`. See [Docs/uninstaller.md → Testing](uninstaller.md#testing).

No destructive test may run against any real user directory. CI must fail loudly if a test attempts to.

## Cross-References

- [AGENTS.md → Safety Rules](../AGENTS.md#safety-rules)
- [AGENTS.md → Protected Paths](../AGENTS.md#protected-paths)
- [AGENTS.md → CleanPlan Requirements](../AGENTS.md#cleanplan-requirements)
- [Docs/architecture.md → Data Flow](architecture.md#data-flow)
- [Docs/uninstaller.md → UninstallPlan flow](uninstaller.md#uninstallplan-flow)
- [Docs/permissions.md](permissions.md)
