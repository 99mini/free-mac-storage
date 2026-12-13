# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Free Mac Storage is a lightweight native macOS app (SwiftUI, Swift Package Manager, no external dependencies, macOS 14+) that inspects and safely cleans disk space and shows system status (memory, CPU, battery, network) in a window and in the menu bar. UI strings, comments, README and release notes are written in Korean — keep that convention.

## Commands

```sh
swift build                                   # debug build (all targets)
swift test                                    # core tests (Swift Testing)
swift test --filter CleanerTests              # one suite
swift test --filter "CleanerTests/deletesWholeItemTargets"   # one test
swift run FreeMacStorage                      # run the app from source

./scripts/build-app.sh       # universal (arm64+x86_64) release build → "build/Free Mac Storage.app" (needs Xcode, not just CLT)
./scripts/install-local.sh   # build + install into /Applications (replaces only a copy with the same bundle ID)
./scripts/make-icon.sh       # redraw Resources/AppIcon.icns from scripts/make-icon.swift
./scripts/package-release.sh # build/FreeMacStorage.zip + .sha256 for GitHub Releases
```

Release flow (GitHub Actions, `.github/workflows/release.yml`): bump `VERSION`, commit, then push a matching tag: `git tag "v$(cat VERSION)" && git push origin main "v$(cat VERSION)"`. The workflow does the following:
1. Fails if the tag ≠ `v$(cat VERSION)`.
2. Runs the tests.
3. Runs `package-release.sh`.
4. Publishes the zip and `.sha256`.

`ci.yml` builds and tests on every push to `main` and on PRs (macos-15 runner, so code must compile with that runner's Xcode/Swift, not only the local toolchain).
Users install/update with `curl -fsSL https://raw.githubusercontent.com/99mini/free-mac-storage/main/install.sh | bash`, which downloads `releases/latest/download/FreeMacStorage.zip`, verifies SHA-256, bundle ID and codesign, then installs. The asset names `FreeMacStorage.zip` / `.sha256` are part of that contract.

Visual checks without screen-recording permission (debug builds only, code in `DebugSnapshot.swift`):

```sh
FMS_SNAPSHOT=/tmp/o.png swift run FreeMacStorage                       # overview tab
FMS_SNAPSHOT=/tmp/o.png FMS_SNAPSHOT_VIEW=menubar swift run FreeMacStorage
# FMS_SNAPSHOT_VIEW: overview | menubar | menubarlabel | home | largefiles | settings ; FMS_SNAPSHOT_DARK=1 for dark mode
# largefiles scans FMS_SNAPSHOT_ROOT (default ~/Downloads) and prints "found:" lines; FMS_SNAPSHOT_MODE=old shows the old-files view
```

`ImageRenderer` cannot draw AppKit-backed controls (`ProgressView` bars, `Picker`, `List` render as yellow placeholders; grouped `Form` renders blank). For those screens, verify with printed values instead. This is why the app uses the custom `MeterBar` instead of `ProgressView` for bars.

Gotchas:
- Editor/SourceKit often reports "No such module 'FreeMacStorageCore'" and similar errors; they are false positives. Trust `swift build`.
- If the repo directory is moved, the build cache breaks (module cache path mismatch); run `swift package clean`.

## Architecture

Two targets (see `Package.swift`):

- **`FreeMacStorageCore`**: UI-free, `Sendable` logic; all tests target it.
- **`FreeMacStorage`**: the SwiftUI executable.

### Cleanup pipeline (Core)

1. **`DefaultRules.all(paths:)`** is the only place cleanup targets are defined. Each `CleanupRule` has:
   - a category (`junk` or `developer`) and a risk level (`safe` or `review`)
   - a method: `delete` (immediate) or `trash` (recoverable)
   - targets
   - blocking apps (rule is skipped while they run)

   Each `CleanupTarget` has a scope: `wholeItem` removes the path itself, `contents` removes children but keeps the folder. `contents` targets can carry a `ChildFilter` (excluded names and prefixes, skipping caches of running apps, name→bundle-ID aliases).
2. **`Cleaner.plan(for:runningApps:)`** lists the exact items that would be removed. `measure` sums sizes over the plan, and `run` executes it. Size display and deletion therefore always agree.
3. **`SafetyGuard`** is checked during planning and again right before each removal.
   - Items must be strictly inside an allowed root (home, or the Chrome code-sign clone dir under `/var/folders/.../X`).
   - Protected folders (home, `~/Library`, `~/Documents`, …) can never be removed.
   - `~/Library/Caches` and `~/Library/Logs` are protected but "clearable": they can be emptied, not removed.
   - A `contents` container that is a symlink is rejected. The last path component of a removable item is not resolved, so a symlink child removes only the link.
4. **`CleanupReport.freedBytes`** is the volume free-space delta before/after, not the sum of folder sizes. APFS clones and hardlinks make folder sizes misleading. Every action is appended to `~/Library/Logs/FreeMacStorage/cleanup.log`.

"Running apps" is passed around as one `Set<String>` holding both bundle IDs and localized app names. Blocker checks use exact bundle IDs; `ChildFilter` matches folder names case-insensitively against either.

When adding a rule, keep the test `everyDefaultTargetPassesSafetyGuard` passing. If the new target sits under a protected folder, extend `protectedHomeRelative` or `clearableHomeRelative` deliberately.

Tests use a `Sandbox` (temp dir as fake home plus a fake `darwinUserTemp`) via `SystemPaths(home:darwinUserTemp:)`. Never point tests at the real home.

Other removal paths:
- **User-picked items** (big files, uninstalled apps) go through `Cleaner.trash(_:)` and `Cleaner.uninstall(app:leftovers:)`. Each item is validated right before it is moved to the Trash. The `move:` parameter lets tests avoid touching the real Trash.
- **External volumes**: `Cleaner.trash` uses `SafetyGuard.validateUserPicked`. It accepts home items (same rules as `validateRemovable`) or regular files strictly inside `SystemPaths.volumesRoot/<volume>/`. Volume system folders and Time Machine paths are rejected (`protectedVolumeNames`). Cleanup rules never get external access. Freed bytes are measured on the files' own volume. Tests inject `volumesRoot`.
- **`LargeFileFinder`** does one scan for the 파일 점검 tab. Its reasons are `large`, `old` and `oldInstaller`. "Old" uses the later of the modification date and Spotlight `kMDItemLastUsedDate`; the `lastUsed` closure is injectable for tests and is only queried when the modification date is already old. By default it skips code projects (folders containing `.git`, and `node_modules`).
- **App bundles** are validated with `validateApplicationBundle`: only a `.app` directly inside `SystemPaths.applicationRoots`.
- **Rules with `requiresFullDiskAccess`** (the `trash` rule, `~/.Trash`) need that permission to read the folder. The UI checks access via `FullDiskAccess.isGranted` and offers a Finder AppleScript fallback.
- **`ToolCleanup`** (Docker, simulators) runs fixed binaries via `CommandRunner`, which uses no shell and supplies an explicit PATH. Simulator commands call the `simctl` inside Xcode directly, because `xcrun` pops an install dialog when Xcode is missing.

### System stats (Core)

- `MemoryStatus` uses the Activity Monitor "Memory Used" formula (app + wired + compressed). It also provides `footprint(of:)` per process and `pressure()` from `kern.memorystatus_level`.
- `CPUSampler` and `NetworkSampler` are stateful structs that compute deltas between calls; the first call has no rate.
- `BatteryInfo` reads IOKit and returns `nil` on Macs without a battery.

### App layer

- **`AppModel`** is one `@MainActor @Observable` object shared by three scenes in `FreeMacStorageApp`:
  - the single main `Window` (id `main`), with tabs Overview, Cleanup and Home usage
  - the `MenuBarExtra` (`.window` style)
  - `Settings`

  The app intentionally keeps running after the window closes (`AppDelegate`). The confirm and report sheets live on `ContentView`, so cleanup can be triggered from any tab or card (e.g. the junk card calls `confirmJunkCleanup()`).
- **Refresh loops**:
  - The Overview tab and the menu bar panel each run a `.task` loop calling `refreshSystem()` every 2s, only while visible.
  - `AppModel.restartMenuBarUpdates()` runs a background loop for the menu bar label. It reads only the metrics selected in settings, at the user interval if any "live" item (CPU, memory, battery, network) is selected, otherwise every 30s. Call it whenever menu bar settings change.
- **Menu bar label**: a status item only renders one image and one text reliably. With icons on, `MenuBarLabel.render` draws all "icon + value" segments into a single template `NSImage`. With icons off, it uses a single joined `Text`. `MenuBarSegmentsView` is shared by the label and the settings preview.
- **Settings**: stored in `UserDefaults`.
  - Keys live in `MenuBarSettings` (menu bar items, as a comma-separated string ordered by `MenuBarItem.allCases`) and in `AppSettings.swift` (`AlertSettings`, `UpdateSettings`, `DockSettings`).
  - The Settings window has two tabs: General and Menu Bar.
- **System integration** (`SystemIntegration.swift`, `Permissions.swift`):
  - Launch at login uses `SMAppService.mainApp`.
  - Notifications use `UNUserNotificationCenter` and must be guarded by `Bundle.main.isAppBundle`: they throw when the app runs via `swift run`.
  - `LowSpaceMonitor` (core) decides when to notify, with recovery hysteresis.
- **Updates**: `UpdateChecker` (core) reads GitHub `releases/latest`. `AppModel.installUpdate()` launches `install.sh` via `/bin/bash` detached, terminates the app, and the script reopens it by bundle ID. `install.sh` therefore only AppleScript-quits the app when `pgrep` finds it running.
- **Tab models**: the Large Files and App Uninstaller tabs have their own `@Observable` models (`LargeFilesModel`, `UninstallerModel`) owned by `AppModel`. Removals return a `CleanupReport` that the view assigns to `AppModel.lastReport` to show the shared report sheet.

### Identifiers that must stay in sync

The bundle ID `dev.freemacstorage.FreeMacStorage` appears in:
- `scripts/build-app.sh` (Info.plist)
- `install.sh`
- `scripts/install-local.sh`
- the `user-caches` rule's excluded names

The display name "Free Mac Storage" (bundle `Free Mac Storage.app`) differs from the executable/module name `FreeMacStorage`.
