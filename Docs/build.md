# Build & Run

This document explains how to turn the Swift source in this repo into a runnable macOS app. Two paths:

- [Option A — Xcode project](#option-a--xcode-project-recommended) (recommended for development; gets you breakpoints, XCTest, code signing, asset compiler)
- [Option B — `swiftc` ad-hoc bundle](#option-b--swiftc-ad-hoc-bundle) (no Xcode project needed; useful for CI smoke builds and "just show me the window")

## Option A — Xcode project (recommended)

### One-time setup

1. Xcode → **File → New → Project → macOS App**
2. Settings:
   - Product Name: `MacCleanerMonitor`
   - Bundle Identifier: `com.maccleanermonitor.dev` (or your own)
   - Language: **Swift**
   - Interface: **SwiftUI**
   - Storage: **None**
   - Uncheck **Include Tests** (we already have them under `Tests/`)
3. Save the project at a scratch location, then move the generated `MacCleanerMonitor.xcodeproj` into this repo root next to `App/` `Features/` etc. (Alternatively, save directly into the repo root and let Xcode overlay.)

### Wire up our sources

4. In the new project, **delete** the Xcode-generated files:
   - `ContentView.swift`
   - `<ProjectName>App.swift`
   - Any auto-generated `Preview Content/` (we ship our own `#Preview` macros)
5. Drag the following 5 directories into Project Navigator. **Choose "Create folder references"** (blue + yellow folder icons → keeps directory layout in sync with disk):
   - `App/`
   - `Features/`
   - `Core/`
   - `Shared/`
   - `Resources/`
6. Drag `Tests/` into Project Navigator. When Xcode asks, **create a new Unit Test target** named `MacCleanerMonitorTests` and assign the dragged files to it.
7. Project settings → `MacCleanerMonitor` target → **General** tab:
   - Minimum Deployments: **macOS 13.0**
8. Project settings → **Signing & Capabilities**:
   - Signing: **Sign to Run Locally** (no Developer ID needed for local dev)
   - Click **+ Capability** → add **App Sandbox**
   - Click **+ Capability** → drag in the existing `MacCleanerMonitor.entitlements` from disk (overrides the auto-generated one)
9. Project settings → **Build Settings** → `MacCleanerMonitor` target:
   - Search for `Code Signing Entitlements` → set to `MacCleanerMonitor.entitlements`
   - Search for `Asset Catalog App Icon Set Name` → set to `AppIcon`
10. Project settings → `MacCleanerMonitorTests` target → **Build Phases** → **Compile Sources**: verify every `*Tests.swift` is listed.

### Run

- **⌘B** — build
- **⌘R** — run (main window + menu bar item)
- **⌘U** — run all XCTests
- **⌘,** — open Settings (with menu-bar toggle)

### Common gotchas

| Symptom | Fix |
|---|---|
| Build error: "Cannot find 'PathGuard'" etc. | Folder references not added to main target's Compile Sources phase. Re-drag with Target Membership ticked. |
| App launches but window doesn't appear | `WindowGroup(id: "main")` requires macOS 13+. Confirm Deployment Target is 13.0, not earlier. |
| Tests fail "no such module 'MacCleanerMonitor'" | Test target's product module name doesn't match. Build Settings → Tests → Product Module Name = `MacCleanerMonitor`. |
| Scans return empty for `~/Library/...` | Sandbox is on. Either grant Full Disk Access (System Settings → Privacy & Security → Full Disk Access → add MacCleanerMonitor) or set `com.apple.security.app-sandbox` to `false` for local dev. |
| Menu bar item missing | Check `@AppStorage("menuBarEnabled")` in Settings — toggle is on. If still missing, verify `MenuBarExtra` Scene is present in `MacCleanerMonitorApp.swift`. |

## Option B — `swiftc` ad-hoc bundle

For quick iteration without an Xcode project, build a `.app` bundle by hand:

```bash
cd /path/to/MacCleanerMonitor
SDK=$(xcrun --sdk macosx --show-sdk-path)
ARCH=$(uname -m)
BUILD=/tmp/MacCleanerMonitor-build
APP="$BUILD/MacCleanerMonitor.app"

rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Minimal Info.plist
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>MacCleanerMonitor</string>
    <key>CFBundleIdentifier</key><string>com.maccleanermonitor.dev</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>MacCleanerMonitor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Compile all source (skip Tests — they depend on XCTest target setup)
swiftc -O \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macos13.0" \
  -module-name MacCleanerMonitor \
  -o "$APP/Contents/MacOS/MacCleanerMonitor" \
  $(find App Features Core Shared -name '*.swift')

open "$APP"
```

To stop:

```bash
pkill -f 'MacCleanerMonitor.app/Contents/MacOS/MacCleanerMonitor'
```

### Ad-hoc bundle limitations

- No code signing → can't distribute, but local dev runs fine
- No App Sandbox → app can read anywhere (use Option A for sandbox testing)
- No app icon → uses default Swift binary icon in dock
- No hardened runtime / notarization → distribution to other machines hits Gatekeeper
- Menu bar item appears 1–2 s after launch (vs. immediate in proper Xcode build)

## Permissions

For features that read `~/Library` (caches, logs, application support, leftover scan):

- **Sandboxed builds** need **Full Disk Access** in System Settings → Privacy & Security → Full Disk Access → add MacCleanerMonitor
- **Without FDA**, those scans return empty (no error, just no results)
- **Ad-hoc binary** (Option B) bypasses sandbox entirely — handy for development, never ship this way

See [Docs/permissions.md](permissions.md) for the full permission model.

## Continuous integration (future)

Once `MacCleanerMonitor.xcodeproj` exists in the repo, CI can run:

```bash
xcodebuild -scheme MacCleanerMonitor -configuration Debug build
xcodebuild test -scheme MacCleanerMonitor -destination 'platform=macOS'
```

Headless CI runners need:
- Xcode CLI tools (`xcode-select --install`) for `xcodebuild`
- An xcconfig or env override for code signing (`CODE_SIGN_IDENTITY=-` for ad-hoc)

## Cross-references

- [AGENTS.md → Build and Validation](../AGENTS.md#build-and-validation)
- [Docs/permissions.md → Entitlements Strategy](permissions.md#entitlements-strategy)
- [Docs/architecture.md → Module dependency direction](architecture.md#module-map)
