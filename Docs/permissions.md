# Permissions

This document specifies how the app interacts with macOS permission systems. It is the companion to [AGENTS.md → Permissions Rules](../AGENTS.md#permissions-rules). Where this document and AGENTS.md disagree, AGENTS.md wins.

The app **never bypasses macOS permissions**. There are no scripted-click tricks, no TCC database edits, no private AppleEvents to defeat prompts. Every permission is requested by the standard system flow, in context, with an in-app explanation.

## macOS Permission Model (recap)

macOS layers permissions in roughly three tiers:

1. **App Sandbox entitlements** — declared in `MacCleanerMonitor.entitlements`. Determine which capabilities the app can ever request.
2. **TCC (Transparency, Consent, and Control)** — runtime prompts triggered when sandboxed code touches a protected resource (Documents, Downloads, Desktop, removable volumes, etc.). The user grants or denies per-app.
3. **Full Disk Access (FDA)** — a manual System Settings opt-in granting read access to TCC-protected locations *en masse*. Never auto-grantable; the user must enable it in System Settings → Privacy & Security → Full Disk Access.

The app uses all three. The strategy: ship sandboxed, request the minimum, escalate only when a feature needs it, always with explanation.

## Sandboxing & Entitlements Strategy

Start with App Sandbox enabled (`com.apple.security.app-sandbox = true`).

Default entitlements (initial scope):

| Entitlement                                                | Reason                                                                 |
|------------------------------------------------------------|------------------------------------------------------------------------|
| `com.apple.security.app-sandbox`                           | Required for App Store distribution; baseline isolation.               |
| `com.apple.security.files.user-selected.read-write`        | User-picked folders in cleaner / scope selection.                      |
| `com.apple.security.files.bookmarks.app-scope`             | Persist security-scoped bookmarks for re-opened folders.               |
| `com.apple.security.network.client`                        | Reserved for future telemetry/update checks (opt-in; not used in v1).  |

Entitlements to **avoid** unless a future task explicitly requires and documents them:

- `com.apple.security.temporary-exception.*` — anti-pattern; do not use.
- Disabling the sandbox — only with a documented justification and a docs update.
- `com.apple.security.cs.disable-library-validation` — never.
- `com.apple.security.cs.allow-unsigned-executable-memory` — never.

The Hardened Runtime should be enabled for notarization. No `com.apple.security.cs.*` exceptions in the initial scope.

## Required Permissions, by Feature

| Feature                              | What it needs                                                                                  | How to obtain                                                                                  |
|--------------------------------------|------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------|
| Disk space overview                  | Read attributes of mounted volumes via `URLResourceKey.volumeAvailableCapacityKey` etc.        | No prompt; works in sandbox.                                                                   |
| Scan `~/Documents`, `~/Downloads`, `~/Desktop`, `~/Pictures`, `~/Movies`, `~/Music` | First-access TCC prompt per directory.                              | Trigger the prompt by attempting the read in response to a user gesture; show explanation pane first. |
| Scan `~/Library/*` (caches, logs, Application Support, Containers, etc.) | Full Disk Access **or** the user manually granting via folder picker. | Detect missing access; show a guidance card with a button that opens `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`. Never claim auto-grant. |
| App leftover scan in `~/Library/...` | Same as above (FDA recommended for broad coverage).                                            | Same as above.                                                                                 |
| Uninstaller (read `/Applications`)   | None for `/Applications`; user-selected for elsewhere.                                         | Default-readable.                                                                              |
| Uninstaller (delete app bundle)      | Write to `/Applications` requires sandbox exception or user-selected file write.               | Sandbox blocks direct write to `/Applications`. Use `NSWorkspace.shared.recycle` with a user-confirmed `URL` so the system extends entitlement transiently. If a future scope requires non-recycle paths, document an explicit decision. |
| WeChat container size analysis       | Read access to `~/Library/Containers/com.tencent.xinWeChat/` — requires FDA.                   | Detect, guide to FDA. Only size statistics; never content reads.                               |
| Developer cache scan                 | `~/Library/Developer/...` requires FDA; `~/.gradle`, `~/.npm`, etc. may be user-selectable.    | Prefer user-selected folder approach for `~/.*`; require FDA for `~/Library/Developer/`.       |
| CPU / memory monitor                 | None.                                                                                          | Mach APIs work in sandbox.                                                                     |
| Disk monitor                         | None for volume capacity.                                                                      | `statfs` and DiskArbitration are sandbox-safe for own-app and mounted-volume queries.          |
| Network monitor                      | None for `NWPathMonitor`; `getifaddrs` deltas also fine.                                       | Sandbox-safe. No raw packet capture.                                                           |
| Process list                         | `proc_listpids` / `kinfo_proc` for own user's processes is permitted in sandbox.               | Sandbox-safe. Other-user processes are not surfaced.                                           |
| Menu bar item                        | None.                                                                                          | Standard `MenuBarExtra`.                                                                       |
| Temperature / fan (experimental)     | IOKit `IOServiceMatching("AppleSMC")` or `IOHIDEventSystemClient` — public APIs only.          | Off by default behind a feature flag. See [Docs/monitor.md → Temperature & Fan](monitor.md#temperature--fan-experimental). **No private APIs.** |
| Launch at login (optional)           | `SMAppService.mainApp.register()` (macOS 13+) — user-initiated only.                           | Never enable without explicit user opt-in in Settings.                                         |

## Permissions the App Will NOT Request

These are out of scope. Adding any requires a future task and a docs update.

- **Accessibility** (`com.apple.security.automation.apple-events` with Accessibility privileges) — we do not automate other apps.
- **Screen Recording** — not needed for any feature in scope.
- **Camera / Microphone / Contacts / Calendar / Reminders / Photos / Location** — none of these.
- **AppleEvents to other apps** — we do not script other apps.
- **Admin / Authorization Services (`AuthorizationCreate`)** — no privileged operations in v1.
- **Privileged helper tools (SMJobBless / SMAppService daemons)** — explicitly excluded by AGENTS.md.
- **Kernel extensions / system extensions** — not used; no driver work.

## Permission Detection Pattern

`Core/Permissions/` centralizes detection. Features observe, never probe directly.

Recommended shape:

```swift
enum PermissionKind {
    case fullDiskAccess
    case userSelectedFolder(URL)      // a specific folder bookmark
    case launchAtLogin
}

enum PermissionState {
    case granted
    case denied
    case undetermined
    case requiresUserAction(guidance: PermissionGuidance)
}

protocol PermissionsChecker {
    func state(of kind: PermissionKind) async -> PermissionState
    func requestUserSelectedFolder(prompt: String) async -> URL?
    func openSystemSettings(for kind: PermissionKind)
}
```

### Detecting Full Disk Access

There is no public API that directly answers "do I have FDA?". The standard pattern is a *probe*:

1. Attempt to list a known FDA-gated path (e.g., `~/Library/Safari/Bookmarks.plist` or any path that exists on every Mac and requires FDA).
2. Catch the error; treat permission errors (`NSCocoaErrorDomain` `NSFileReadNoPermissionError`, `EPERM`) as `denied`.
3. Success → `granted`.

Implement the probe in `Core/Permissions/FullDiskAccessChecker`. Cache the result for the session; re-check when the user returns from System Settings.

When `denied`:

- Show an in-app explanation describing *why* and *what gets enabled*.
- Provide a button that opens `x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`.
- Provide a "Re-check" button that re-runs the probe.
- Do not silently retry on a loop.

### Security-Scoped Bookmarks

For user-selected folders that should be remembered across launches, use security-scoped bookmarks.

- Create with `URL.bookmarkData(options: .withSecurityScope, ...)`.
- Persist via `Core/Storage`.
- Resolve at access time with `URL(resolvingBookmarkData:options: .withSecurityScope, ...)`.
- Always wrap access in `startAccessingSecurityScopedResource() ... stopAccessingSecurityScopedResource()`.
- A helper `withSecurityScopedAccess(url:_:) async throws -> T` belongs in `Shared/Utils/`.

### Request Timing

[AGENTS.md → Permissions Rules](../AGENTS.md#permissions-rules) is explicit: *do not ask for permissions before the feature actually needs them*.

Concretely:

- Do not show an FDA card on first launch.
- Do not prompt for any folder access in the onboarding flow.
- Surface permission needs when the user clicks a feature button that requires them, with an inline explanation.

## Error Handling on Permission Denial

When a permission is denied or missing:

1. **Do not** silently skip files. Show a permission card in place of results.
2. **Do not** retry on a loop or attempt to bypass.
3. **Do** explain which paths could not be read and why.
4. **Do** offer a concrete next step (open System Settings, pick a folder, etc.).
5. **Do** log a `.error` to OSLog `…/permissions` per [Docs/safety.md → Audit & Logging](safety.md#audit--logging).

`CleanExecutor` / `UninstallExecutor` treat a permission error during execution as a per-item failure recorded in the report; the batch continues.

## TCC Reset (for development)

Useful while testing detection. For developers only — never invoked from app code:

```bash
# Reset all TCC for the app to retest prompts
tccutil reset All <bundle-identifier>
```

Do not ship anything that calls `tccutil`.

## Cross-References

- [AGENTS.md → Permissions Rules](../AGENTS.md#permissions-rules)
- [Docs/architecture.md → Storage](architecture.md#storage)
- [Docs/safety.md → Audit & Logging](safety.md#audit--logging)
- [Docs/uninstaller.md → Running App Handling](uninstaller.md#running-app-handling)
- [Docs/monitor.md → Temperature & Fan (experimental)](monitor.md#temperature--fan-experimental)
