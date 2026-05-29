# AGENTS.md

## Project Overview

This project is a native macOS cleaner, uninstaller, and system monitor app built with Swift and SwiftUI.

The app has three main goals:

1. Help users inspect and safely clean unnecessary files.
2. Help users uninstall macOS applications and inspect related leftover files.
3. Monitor system status such as CPU usage, memory usage, disk usage, network activity, and optionally temperature or fan information.

The app must be conservative, transparent, and user-controlled.

Primary principles:

- Never delete user data without explicit confirmation.
- Prefer scan and preview over automatic cleaning.
- Do not perform aggressive system optimization.
- Do not bypass macOS permissions.
- Do not read private user content.
- Do not permanently delete files by default.
- Move files to Trash whenever possible.
- Unknown files must never be selected automatically.
- High-risk files must never be selected automatically.
- System applications and protected paths must never be uninstallable.

## Tech Stack

Language:

- Swift

UI:

- SwiftUI
- AppKit only when SwiftUI does not provide the required macOS behavior

System APIs:

- Foundation
- AppKit
- Combine
- OSLog
- Mach APIs for CPU and memory statistics
- FileManager
- ProcessInfo
- IOKit only when necessary and explicitly approved
- DiskArbitration only when needed

Storage:

- SwiftData, Core Data, SQLite, or local JSON depending on existing project setup

Charts:

- Swift Charts if available in the deployment target

Do not introduce third-party dependencies unless the task explicitly requires them.

## Target Platform

- Native macOS app
- Prefer macOS 13+
- Keep deployment target consistent with the existing Xcode project

## Expected Project Structure

Use or preserve this structure when possible:

```text
MacCleanerMonitor/
├── App/
│   ├── MacCleanerMonitorApp.swift
│   ├── AppDelegate.swift
│   └── MenuBarController.swift
├── Features/
│   ├── Dashboard/
│   ├── Cleaner/
│   ├── Uninstaller/
│   ├── Monitor/
│   ├── Settings/
│   └── History/
├── Core/
│   ├── Scanner/
│   ├── Cleaner/
│   ├── Uninstaller/
│   ├── Monitor/
│   ├── Rules/
│   ├── Storage/
│   ├── Permissions/
│   └── Security/
├── Shared/
│   ├── Components/
│   ├── Models/
│   ├── Utils/
│   └── Extensions/
├── Resources/
│   ├── Rules/
│   └── Assets.xcassets
├── Docs/
└── Tests/
```

Do not create a completely different architecture unless explicitly requested.

## Core Modules

Cleaner modules:

- FileScanner
- DirectoryScanner
- LargeFileScanner
- CacheScanner
- LogScanner
- WeChatScanner
- DeveloperCacheScanner
- RuleEngine
- RiskClassifier
- PathGuard
- CleanPlanBuilder
- CleanExecutor
- TrashService
- CleanHistoryService

Uninstaller modules:

- InstalledAppScanner
- AppBundleReader
- AppIconLoader
- AppSizeCalculator
- LeftoverScanner
- UninstallPlanBuilder
- UninstallExecutor
- RunningAppDetector
- UninstallHistoryService

Monitor modules:

- CPUService
- MemoryService
- DiskService
- NetworkService
- ProcessService
- TemperatureService
- FanService
- BatteryService
- MenuBarMonitorService

Keep these modules separated.

Do not mix UI logic with filesystem deletion logic.

## Safety Rules

This is a cleaner and uninstaller app. Safety is mandatory.

Forbidden behavior:

- Do not use `rm -rf`.
- Do not permanently delete files by default.
- Do not recursively delete directories without a file-level plan.
- Do not delete system directories.
- Do not delete user documents by default.
- Do not delete chat databases.
- Do not parse private chat content.
- Do not bypass macOS permissions.
- Do not silently ignore deletion errors.
- Do not implement auto-cleaning without explicit user opt-in.
- Do not implement process killing as a default optimization feature.
- Do not modify login items without explicit user consent.
- Do not unload LaunchAgents or LaunchDaemons automatically.
- Do not remove privileged helpers automatically.
- Do not install privileged helper tools unless explicitly requested.

All cleaning must follow this flow:

1. Scan
2. Classify
3. Generate CleanPlan
4. Show preview
5. Ask for explicit confirmation
6. Move selected items to Trash
7. Record clean history

All uninstall operations must follow this flow:

1. Scan installed applications
2. Select one application
3. Read bundle metadata
4. Scan related leftovers
5. Generate UninstallPlan
6. Show uninstall preview
7. Ask for explicit confirmation
8. Move selected items to Trash
9. Record uninstall history

Only CleanExecutor, UninstallExecutor, or TrashService may perform file-moving or deletion operations.

## Protected Paths

The following paths are protected and must never be deleted directly:

```text
/
~
/System
/Library
/Applications
/System/Applications
/System/Library
/bin
/sbin
/usr
/etc
/var
/private
~/Library
~/Documents
~/Desktop
~/Pictures
~/Movies
~/Music
```

The app may scan selected user folders for analysis, but protected root folders must not be selected for cleaning.

Path safety requirements:

- Standardize paths before checking.
- Resolve symlinks where possible.
- Prevent `../` bypass.
- Prevent symlink bypass.
- Prevent deleting parent directories.
- Prefer file-level cleaning over directory-level cleaning.
- Unknown locations must be treated as unsafe.
- Never delete `/Applications` or `~/Applications` themselves.
- Never uninstall apps inside `/System/Applications`.

## Risk Levels

Every scanned item must have a risk level:

```swift
enum RiskLevel: String, Codable {
    case safe
    case medium
    case high
    case protected
}
```

Meaning:

- `safe`: cache, logs, temporary files that are generally safe to clean
- `medium`: downloads, archives, developer caches, old build artifacts, app preferences
- `high`: user data, app support data, chat attachments, backups, containers
- `protected`: system files, user documents, chat databases, system apps, shared app data

Default selection behavior:

- `safe`: may be selected by default
- `medium`: not selected by default unless the user selects the category
- `high`: never selected by default
- `protected`: cannot be selected

Unknown files must never be selected by default.

## File Categories

Use these categories:

```swift
enum FileCategory: String, Codable {
    case cache
    case log
    case download
    case largeFile
    case duplicate
    case developerCache
    case wechatFile
    case browserCache
    case appLeftover
    case dockerCache
    case unknown
}
```

## CleanPlan Requirements

All cleaning must be based on a CleanPlan.

Example:

```swift
struct CleanPlan: Identifiable, Codable {
    let id: UUID
    let items: [CleanItem]
    let totalSize: Int64
    let totalCount: Int
    let highestRiskLevel: RiskLevel
    let createdAt: Date
}

struct CleanItem: Identifiable, Codable {
    let id: UUID
    let url: URL
    let size: Int64
    let category: FileCategory
    let riskLevel: RiskLevel
    let action: CleanAction
    let reason: String
}

enum CleanAction: String, Codable {
    case moveToTrash
}
```

The CleanExecutor must:

- Move files to Trash by default.
- Record each attempted action.
- Record success or failure.
- Return detailed errors.
- Never silently skip dangerous files.
- Never clean protected paths.
- Never clean unknown paths by default.

## WeChat Rules

For Mac WeChat, the app may inspect storage under:

```text
~/Library/Containers/com.tencent.xinWeChat
```

Allowed:

- Count file size.
- Classify images, videos, audio, files, and backups.
- Show storage usage by file type.
- Allow user-selected cleanup of attachments after preview.

Forbidden:

- Do not parse chat database content.
- Do not read private chat text.
- Do not bypass encryption.
- Do not delete `Message` by default.
- Do not delete the entire `com.tencent.xinWeChat` container.
- Do not default-select WeChat backups or message databases.

`Message` must be treated as high risk or protected.

## Developer Cache Rules

The app may scan developer caches such as:

```text
~/Library/Developer/Xcode/DerivedData
~/Library/Developer/Xcode/Archives
~/Library/Developer/Xcode/iOS DeviceSupport
~/.gradle/caches
~/.npm
~/.pnpm-store
~/.yarn
```

Rules:

- Developer caches are medium risk by default.
- Do not delete project source directories.
- Do not delete `node_modules` automatically.
- `node_modules` may be scanned and shown as large directories, but must not be selected by default.
- Docker cleanup should use Docker CLI commands where possible, not manual deletion of Docker internal files.

## Uninstaller Rules

The app may provide a macOS application uninstaller feature.

Allowed application scan locations:

```text
/Applications
~/Applications
```

Protected application locations:

```text
/System/Applications
/System/Library
/Library/Apple
```

The uninstaller may scan `.app` bundles and read:

- `Contents/Info.plist`
- `CFBundleIdentifier`
- `CFBundleName`
- `CFBundleDisplayName`
- `CFBundleShortVersionString`
- `CFBundleVersion`
- `CFBundleExecutable`

The uninstaller must not modify an application during scanning.

The uninstaller must never permanently delete apps or leftovers by default.

Only UninstallExecutor may perform uninstall actions.

## InstalledApp Model

Use or adapt this model:

```swift
struct InstalledApp: Identifiable, Hashable, Codable {
    let id: UUID
    let appURL: URL
    let name: String
    let bundleIdentifier: String?
    let version: String?
    let executableName: String?
    let size: Int64
    let isSystemApp: Bool
    let canUninstall: Bool
}
```

## UninstallPlan Requirements

All app uninstall operations must be based on an UninstallPlan.

Example:

```swift
struct UninstallPlan: Identifiable, Codable {
    let id: UUID
    let app: InstalledApp
    let items: [UninstallItem]
    let totalSize: Int64
    let highestRiskLevel: RiskLevel
    let createdAt: Date
}

struct UninstallItem: Identifiable, Codable {
    let id: UUID
    let url: URL
    let size: Int64
    let type: UninstallItemType
    let riskLevel: RiskLevel
    let defaultSelected: Bool
    let reason: String
}

enum UninstallItemType: String, Codable {
    case appBundle
    case applicationSupport
    case cache
    case preference
    case log
    case savedState
    case container
    case groupContainer
    case webKit
    case httpStorage
    case unknownLeftover
}
```

The UninstallPlan must include:

- App bundle path
- App name
- Bundle identifier
- App version if available
- Related leftover files
- Total size
- Risk level for each item
- Reason why each leftover is considered related
- Whether each item is selected by default

## App Leftover Scan Rules

The app may scan the following user-level locations for application leftovers:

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

Leftover matching should use conservative matching signals:

- Bundle identifier
- App name
- Executable name
- Known vendor-specific rules
- Known app-specific rules

Risk rules:

- Exact Bundle ID cache match: safe
- Exact Bundle ID log match: safe
- Exact Bundle ID preference plist: medium
- Exact Bundle ID Application Support directory: medium
- Saved Application State: safe
- Containers: high
- Group Containers: high
- AppName fuzzy match: high
- Vendor-only match: high or protected
- Shared directories: protected

Default selection rules:

- App bundle: selected by default if not protected
- Safe leftovers: selected by default
- Medium leftovers: not selected by default unless the user chooses them
- High-risk leftovers: never selected by default
- Protected leftovers: cannot be selected

The uninstaller must not delete shared vendor directories by default.

Examples of shared directories that must not be selected by default:

```text
~/Library/Application Support/Microsoft
~/Library/Application Support/Google
~/Library/Application Support/Adobe
~/Library/Application Support/JetBrains
```

If a leftover cannot be confidently linked to the selected app, it must be marked as high risk or protected.

## Uninstaller Forbidden Behavior

Forbidden:

- Do not uninstall system apps.
- Do not uninstall apps under `/System/Applications`.
- Do not delete `/Applications` itself.
- Do not delete `~/Applications` itself.
- Do not delete shared vendor directories by default.
- Do not permanently delete apps by default.
- Do not use `rm -rf`.
- Do not kill running apps automatically.
- Do not unload launch agents or daemons automatically.
- Do not remove privileged helpers automatically.
- Do not modify login items automatically.
- Do not delete browser profiles by default.
- Do not delete user documents created by the app by default.
- Do not delete app data when confidence is low.

## Running App Rules

Before uninstalling an app, check whether it is currently running.

If the app is running:

- Show a warning.
- Ask the user to quit the app manually.
- Do not kill the process automatically by default.
- Do not continue uninstalling files that may be locked or actively used.

Force quit behavior must not be implemented unless explicitly requested.

## System Monitoring Rules

The monitor feature may collect:

- CPU usage
- Memory usage
- Disk usage
- Network throughput
- Process list
- Battery information
- Temperature information if safely available
- Fan information if safely available

Rules:

- Monitoring must be read-only.
- Monitoring must not modify system settings.
- Monitoring must not kill processes by default.
- Monitoring must not install privileged helpers unless explicitly requested.
- Polling intervals must be reasonable to avoid high CPU usage.
- Default polling interval should be no less than 1 second.
- Background monitoring should be user-configurable.
- Menu bar monitoring should be lightweight.

## Temperature and Fan Rules

Temperature and fan monitoring are advanced and hardware-dependent.

Rules:

- Treat temperature and fan monitoring as optional or experimental.
- Do not rely on private APIs unless explicitly approved.
- Do not require administrator privileges by default.
- Do not fail the whole monitor module if sensors are unavailable.
- Clearly show unavailable sensor states in the UI.
- Intel Mac and Apple Silicon may require different implementations.
- Do not hardcode sensor keys without fallback behavior.
- Do not claim temperature data is available on every Mac.

The UI must show a clear fallback state such as:

```text
Temperature sensors are unavailable on this device.
```

## Permissions Rules

The app must respect macOS permissions.

Rules:

- Do not bypass sandbox restrictions.
- Use user-selected folders where possible.
- Use security-scoped bookmarks if persistent folder access is needed.
- Explain why a permission is needed before asking for it.
- If a directory cannot be accessed, show a recoverable error.
- Do not require Full Disk Access for basic usage.
- Full Disk Access, if needed, must be optional and explained.
- Do not ask for permissions before the feature actually needs them.

## UI Rules

The UI must clearly show:

- Total disk space
- Used disk space
- Available disk space
- Reclaimable space
- File categories
- Risk levels
- Selected file count
- Selected file size
- Whether cleaning is reversible
- Scan errors
- Permission errors
- Installed app list
- App name
- App icon
- App version
- Bundle identifier
- App size
- Leftover files
- Uninstall risk level
- System monitor data

Before cleaning, show a confirmation screen containing:

- Number of files
- Total size
- Highest risk level
- Whether files will be moved to Trash
- List of high-risk files if any

Before uninstalling, show a confirmation screen containing:

- App name
- App bundle path
- Bundle identifier
- Selected leftover files
- Total size
- Highest risk level
- Whether files will be moved to Trash
- Warning if the app is running

High-risk categories must show warning text.

## Menu Bar Rules

If the app includes a menu bar item:

- Keep the menu bar view lightweight.
- Show only essential status such as CPU, memory, and disk.
- Do not run expensive scans from the menu bar automatically.
- Provide a clear way to open the main window.
- Provide a clear way to quit the app.
- Do not enable launch at login without explicit user consent.

## Logging Rules

Use OSLog for app logs.

Do not log:

- Private file contents
- Chat text
- Full sensitive file paths unless needed for debugging
- Personal data
- Authentication tokens

Logs should be useful for:

- scan failures
- permission failures
- clean execution failures
- uninstall failures
- monitor service failures

## Testing Requirements

Tests should cover:

Cleaner:

- PathGuard protected path behavior
- RuleEngine matching behavior
- RiskClassifier behavior
- CleanPlan generation
- CleanExecutor rejection of protected paths
- TrashService behavior with temporary test files

Uninstaller:

- `.app` bundle scanning
- Info.plist parsing
- Bundle identifier extraction
- App size calculation
- Protected system app detection
- Leftover matching by Bundle ID
- Leftover matching by App name
- Shared vendor directory protection
- UninstallPlan generation
- Default selection behavior
- Rejection of protected paths
- Moving temporary test apps to Trash or mock TrashService

Monitor:

- DiskService capacity calculations
- CPUService sampling calculations if implemented
- MemoryService calculations if implemented
- NetworkService delta calculations if implemented
- Fallback states for unavailable temperature or fan data

No destructive test should run against real user directories.

Use temporary directories and fixture `.app` bundles for tests.

## Build and Validation

Before completing a task, run or explain:

```bash
xcodebuild -scheme MacCleanerMonitor -configuration Debug build
```

If tests exist, run or explain:

```bash
xcodebuild test -scheme MacCleanerMonitor
```

If SwiftLint exists, run:

```bash
swiftlint
```

Do not claim tests passed unless they were actually run.

## Coding Style

- Prefer small, testable Swift types.
- Prefer protocols for system services when testing is useful.
- Use async/await for long-running scans.
- Use cancellation for scanning tasks.
- Keep UI responsive.
- Avoid blocking the main thread.
- Use `@MainActor` for UI state updates.
- Use `ObservableObject` or `@Observable` according to the project style.
- Avoid force unwraps.
- Avoid broad `try?` that hides errors.
- Return structured errors.
- Keep naming clear and domain-specific.
- Do not rewrite unrelated files.
- Do not introduce broad architectural changes unless requested.

## Documentation Index

This file is the canonical rule book. The documents under `Docs/` expand it with implementation detail. Where they disagree with this file, this file wins.

Before starting a task, read the documents relevant to its area:

- [Docs/safety.md](Docs/safety.md) — PathGuard algorithm, deletion pipeline state machine, TrashService contract, OSLog audit fields, fixture-based testing.
- [Docs/architecture.md](Docs/architecture.md) — layer dependency rules, module physical placement, data flow diagrams for Cleaner / Uninstaller / Monitor, rule JSON schema.
- [Docs/permissions.md](Docs/permissions.md) — Full Disk Access probe, entitlements allow / deny lists, security-scoped bookmarks, per-feature permission map.
- [Docs/uninstaller.md](Docs/uninstaller.md) — system app 4-layer protection (path + bundle ID + codesign + denylist), leftover matching signals, default-selection matrix, running-app handling.
- [Docs/monitor.md](Docs/monitor.md) — public sampling APIs per service, sampling intervals, menu bar integration, Temperature & Fan experimental gating.
- [Docs/build.md](Docs/build.md) — Xcode project setup checklist + `swiftc` ad-hoc bundle build, entitlements integration, common gotchas, CI sketch.

Recommended reading by task type:

- Touching deletion or file enumeration → `Docs/safety.md` + `Docs/architecture.md`.
- Adding an entitlement or hitting a TCC-protected path → `Docs/permissions.md`.
- Anything in `Core/Uninstaller/` or `Features/Uninstaller/` → `Docs/uninstaller.md` + `Docs/safety.md`.
- Anything in `Core/Monitor/`, `App/MenuBarController.swift`, or menu bar UI → `Docs/monitor.md`.
- Setting up the Xcode project, running tests, or distribution → `Docs/build.md`.
- New feature with cross-cutting impact → all six.

## Task Completion Response

When finishing a task, summarize:

1. What changed
2. Files changed
3. How to build or test
4. Safety considerations
5. Known limitations

Do not include unrelated explanations.
