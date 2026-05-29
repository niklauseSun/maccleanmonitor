# Uninstaller

This document specifies the uninstaller and leftover-analysis feature. It is the companion to [AGENTS.md → Uninstaller Rules](../AGENTS.md#uninstaller-rules), [InstalledApp Model](../AGENTS.md#installedapp-model), [UninstallPlan Requirements](../AGENTS.md#uninstallplan-requirements), [App Leftover Scan Rules](../AGENTS.md#app-leftover-scan-rules), [Uninstaller Forbidden Behavior](../AGENTS.md#uninstaller-forbidden-behavior), and [Running App Rules](../AGENTS.md#running-app-rules). Where this document and AGENTS.md disagree, AGENTS.md wins.

## Goals

1. Discover user-installable applications.
2. Calculate each app's bundle size and find its leftover files.
3. Produce an `UninstallPlan` the user can review item-by-item.
4. On confirmation, move bundle + selected leftovers to Trash via `TrashService`.
5. Never touch a system app. Never permanent-delete. Never auto-kill.

## Pipeline

```text
InstalledAppScanner
        │   reads /Applications, ~/Applications (NOT /System/Applications, /Library/Apple)
        ▼
[InstalledApp]
        │   user picks one
        ▼
AppBundleReader        ──► CFBundleIdentifier, name, version, executable name
AppSizeCalculator      ──► recursive size of the .app bundle
RunningAppDetector     ──► is the app currently running?
LeftoverScanner        ──► matches in ~/Library/{Application Support,Caches,Preferences,
                          Logs,Saved Application State,Containers,Group Containers,
                          HTTPStorages,WebKit} via bundle ID / name / vendor rules
        │
        ▼
UninstallPlanBuilder
        │   applies default-selection rules below
        ▼
UninstallPlan
        │   surfaced to UI; user edits selection; sees running-app warning if applicable
        │   on Confirm
        ▼
UninstallExecutor
        │   per item:
        │     PathGuard.assert(url)
        │     TrashService.trash([url], source: .uninstaller)
        ▼
UninstallReport
        ▼
UninstallHistoryService.record(_:)
```

## App Discovery

`InstalledAppScanner` enumerates:

```text
/Applications
~/Applications
```

For each entry that ends in `.app` and contains a readable `Contents/Info.plist`, build an `InstalledApp`. Skip:

- Symlinks pointing into `/System/Applications`, `/System/Library`, `/Library/Apple`.
- `.app` bundles whose resolved path is under any [Protected Path](../AGENTS.md#protected-paths).
- `.app` bundles inside another `.app` (nested helpers).

The scanner is **read-only**. It must not modify the bundle.

## System App Protection

A `.app` is considered a system app and `canUninstall = false` if **any** of the following holds:

1. **Path-based check** — resolved path is under any of:
   - `/System/`
   - `/System/Applications/`
   - `/System/Library/`
   - `/Library/Apple/`
2. **Bundle-ID prefix denylist** — `CFBundleIdentifier` starts with any of:
   - `com.apple.`
3. **Code signature check** — `codesign -dvv <bundle>` (or the equivalent `SecCodeCopySigningInformation` API) shows the signing authority as Apple:
   - `Authority=Software Signing` and `Authority=Apple Code Signing Certification Authority` and `Authority=Apple Root CA`
4. **Curated denylist** — a small list of first-party Apple bundle IDs that *can* live outside `/System/Applications/` on some macOS versions (e.g., `com.apple.Safari` historical placement). Stored in `Resources/Rules/system-apps.json`. Update with care.

A bundle that fails any check is shown in the UI with a lock icon and cannot be added to an `UninstallPlan`. `UninstallExecutor` re-asserts via `PathGuard` — protected paths are rejected at execute time too, even if the planner mistakenly included them. Defense in depth.

The `InstalledApp.isSystemApp` boolean is set by the scanner; `InstalledApp.canUninstall = !isSystemApp && !isInProtectedPath`.

## Bundle Reading

`AppBundleReader` reads `Contents/Info.plist` via `Bundle(url:)` and pulls the keys listed in AGENTS.md:

- `CFBundleIdentifier`
- `CFBundleName`
- `CFBundleDisplayName`
- `CFBundleShortVersionString`
- `CFBundleVersion`
- `CFBundleExecutable`

No other plist mutation, no `defaults read` shelling out, no opening Mach-O binaries.

Missing keys are tolerated. An app with no `CFBundleIdentifier` (rare for real apps) can only match leftovers by name — and name-only matches are `high` risk per [AGENTS.md → App Leftover Scan Rules](../AGENTS.md#app-leftover-scan-rules).

## Size Calculation

`AppSizeCalculator` walks the bundle with `FileManager.default.enumerator(...)` summing `URLResourceKey.totalFileAllocatedSizeKey`. The walk:

- Runs off the main thread (it can take seconds for large apps).
- Is cancellable.
- Reports progress for apps over a threshold (e.g., 500 MB).

Cache results by `(bundlePath, mtime)` so the size doesn't recompute on every UI refresh.

## Leftover Scanning

`LeftoverScanner` consults the locations listed in [AGENTS.md → App Leftover Scan Rules](../AGENTS.md#app-leftover-scan-rules):

```text
~/Library/Application Support
~/Library/Caches
~/Library/Preferences
~/Library/Logs
~/Library/Saved Application State
~/Library/Containers
~/Library/Group Containers
~/Library/HTTPStorages
~/Library/WebKit
```

### Matching Signals (most → least confident)

| Signal                                                                            | Confidence | Default risk          |
|-----------------------------------------------------------------------------------|------------|-----------------------|
| Directory name equals `CFBundleIdentifier` exactly                                | Very high  | per AGENTS.md table   |
| File name is `<CFBundleIdentifier>.plist`                                         | Very high  | medium (preferences)  |
| Directory name equals app's executable name (case-insensitive)                    | Medium     | medium                |
| Directory name fuzzy-matches `CFBundleName` (Levenshtein ≤ 2, length ≥ 4)         | Low        | high                  |
| Path matches a vendor rule (e.g., `Adobe/<product-X>`) and product matches the app| Medium     | high                  |
| Vendor directory only (no product narrowing)                                      | None       | protected (shared)    |

[AGENTS.md → App Leftover Scan Rules → Risk rules](../AGENTS.md#app-leftover-scan-rules) is the canonical risk table; this table is informative.

### Shared Vendor Directories

Some vendors share a single `Application Support/<Vendor>/` root across multiple products. Removing the shared root would damage other installed apps. These are `protected` and never default-selected.

Initial protected list (extend in `Resources/Rules/shared-vendor-dirs.json`):

```text
~/Library/Application Support/Adobe
~/Library/Application Support/Microsoft
~/Library/Application Support/Google
~/Library/Application Support/JetBrains
~/Library/Application Support/Zoom.us
~/Library/Application Support/Mozilla
~/Library/Application Support/Logitech
~/Library/Application Support/Citrix
~/Library/Group Containers/group.com.apple.*
```

Rule: if a leftover candidate is a *child* of a shared vendor root and clearly belongs to *this* app, the child can be offered (still not default-selected). The shared root itself is never offered.

### Confidence Floor

If a candidate cannot be linked to the selected app with at least Medium confidence by the table above, it is marked `high` risk. If it cannot be linked at all (vendor-only or fuzzy-only), it is `protected` and not surfaced for deletion.

## `UninstallPlan` Flow

See [AGENTS.md → UninstallPlan Requirements](../AGENTS.md#uninstallplan-requirements) for the canonical struct.

Default selection (also restated from AGENTS.md):

| Item                                  | Default                                          |
|---------------------------------------|--------------------------------------------------|
| `appBundle`                           | Selected (only if not in a Protected Path)       |
| `cache` matched by exact bundle ID    | Selected (`safe`)                                |
| `log` matched by exact bundle ID      | Selected (`safe`)                                |
| `savedState` matched by bundle ID     | Selected (`safe`)                                |
| `preference` matched by bundle ID     | **Not** selected (medium)                        |
| `applicationSupport` matched exactly  | **Not** selected (medium)                        |
| `container` / `groupContainer`        | **Not** selected (high)                          |
| `httpStorage` / `webKit`              | **Not** selected (high)                          |
| Vendor / fuzzy match                  | **Not** selected (high or protected)             |
| Shared vendor root                    | **Cannot** be selected (protected)               |
| `unknownLeftover`                     | **Not** selected; per-item user confirmation     |

The user may toggle any non-`protected` item. The UI must show counts and total size per risk level.

## Running App Handling

Per [AGENTS.md → Running App Rules](../AGENTS.md#running-app-rules):

- Before generating an `UninstallPlan`, call `RunningAppDetector.isRunning(bundleIdentifier:)`. Use `NSRunningApplication.runningApplications(withBundleIdentifier:)`.
- If running: show a warning banner in the confirmation UI:
  > "<App> is currently running. Quit it before continuing so files are not locked."
- Provide a button: **"Quit and reveal in Finder"** that calls `NSRunningApplication.terminate(_:)` (graceful) **only with explicit per-button user consent**. This is the only sanctioned use of `terminate(_:)`.
- **Never call `forceTerminate(_:)`.** Out of scope.
- **Never auto-terminate.** No "auto-quit and continue" toggle.
- After the user quits, allow them to "Re-check" and proceed.
- If the app is still running at execute time, `UninstallExecutor` skips files that report being in use (logging a per-item failure) and continues with the rest.

## Receipts & Login Items

These are NOT in the initial scope:

- Modifying / removing pkg receipts in `/var/db/receipts/`.
- Unloading LaunchAgents / LaunchDaemons (`launchctl unload`).
- Removing items from "Login Items" via `SMAppService.loginItem.unregister()` for *other* apps.
- Removing system extensions or network extensions.

The uninstaller may *report* the existence of these (read-only) so the user can take action manually, but it does not act on them in v1. A future task may add this — it requires a docs update.

## Cancellation & Failure

- The uninstall flow is cancellable at every stage; cancellation returns to Idle with no Report.
- If `UninstallExecutor` cannot trash a file (locked, in use, permission denied), it records the failure and continues. The final `UninstallReport` lists every failure with the reason.
- If the bundle itself can't be moved to Trash (e.g., admin-owned in `/Applications`), the report flags it and the UI offers a "Reveal in Finder" affordance — never a `sudo`-style escalation.

## UI Requirements

[AGENTS.md → UI Rules](../AGENTS.md#ui-rules) lists what the confirmation must show. Specifically for uninstall:

- App name, icon, bundle path, bundle identifier, version, size.
- Leftover list grouped by `UninstallItemType` with risk-level coloring.
- Total selected size.
- Highest selected risk level.
- "These will be moved to Trash — you can restore them."
- A warning banner if the app is running.
- A clearly disabled "Confirm" button if no items are selected.

## Testing

Per [AGENTS.md → Testing Requirements](../AGENTS.md#testing-requirements), uninstaller tests must cover:

- `.app` bundle scanning against a `Tests/Fixtures/Apps/` directory containing minimal synthesized `.app` bundles.
- `Info.plist` parsing edge cases (missing keys, malformed values).
- Bundle ID extraction.
- Size calculation determinism on fixtures.
- Protected system-app detection — both path-based and bundle-ID-based.
- Leftover matching: exact bundle ID, name, vendor, fuzzy.
- Shared vendor directory protection — every entry in the shared-vendor list is `protected`.
- Default selection: each `UninstallItemType` × `RiskLevel` cell.
- `PathGuard` rejection of protected paths if a planner mistakenly produces one.
- `TrashService` calls during execution use the mock or a temp-scoped real service; no test touches `/Applications` or `~/Applications`.

Test fixture conventions:

- `Tests/Fixtures/Apps/RegularApp.app/` — well-formed, with `CFBundleIdentifier = com.example.regular`.
- `Tests/Fixtures/Apps/NoBundleID.app/` — `Info.plist` lacks `CFBundleIdentifier`.
- `Tests/Fixtures/Apps/SystemApp.app/` — synthetic but with `com.apple.*` bundle ID; should be `isSystemApp = true`.
- `Tests/Fixtures/Library/` — simulated `~/Library` subtree for leftover matching tests.

## Cross-References

- [AGENTS.md → Uninstaller Rules](../AGENTS.md#uninstaller-rules)
- [AGENTS.md → InstalledApp Model](../AGENTS.md#installedapp-model)
- [AGENTS.md → UninstallPlan Requirements](../AGENTS.md#uninstallplan-requirements)
- [AGENTS.md → App Leftover Scan Rules](../AGENTS.md#app-leftover-scan-rules)
- [AGENTS.md → Running App Rules](../AGENTS.md#running-app-rules)
- [Docs/safety.md → PathGuard](safety.md#pathguard)
- [Docs/safety.md → TrashService Contract](safety.md#trashservice-contract)
- [Docs/permissions.md](permissions.md)
