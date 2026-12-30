<div align="center">

<img src="docs/images/icon.png" width="128" alt="Twinly icon">

# Twinly

**Run a second, fully separate copy of a Mac app: two Claude accounts, a work and a personal Cursor, two WeChat logins. Lives in the menu bar.**

![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-MenuBarExtra%20%7C%20Observation-0A84FF?logo=swift&logoColor=white)
![AppKit](https://img.shields.io/badge/AppKit-NSWorkspace-555555?logo=apple&logoColor=white)
![Security](https://img.shields.io/badge/Security.framework-codesign-555555?logo=apple&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)
![Xcode](https://img.shields.io/badge/Xcode-27-1575F9?logo=xcode&logoColor=white)
![XcodeGen](https://img.shields.io/badge/XcodeGen-project.yml-6E5494)
![Swift Testing](https://img.shields.io/badge/Swift%20Testing-62%20tests-34C759)
![Version](https://img.shields.io/badge/version-0.1.3-0A84FF)
[![License](https://img.shields.io/badge/license-All%20rights%20reserved-lightgrey)](LICENSE)
[![Tests](https://github.com/AndyUneducated/Twinly/actions/workflows/ci.yml/badge.svg)](https://github.com/AndyUneducated/Twinly/actions/workflows/ci.yml)

<img src="docs/images/menu.png" width="320" alt="Twinly menu">&nbsp;&nbsp;&nbsp;<img src="docs/images/add.png" width="300" alt="Add a twin">

</div>

---

## ✨ Features

- 👯 **Twins, not hacks**: each twin has its own accounts, settings, cookies and history. The original app is never modified.
- 🧠 **Picks the method for you**: Twinly looks inside the app and chooses how to isolate it (see [How it works](#-how-it-works)).
- 🚀 **Launch from anywhere**: every twin is a real app in `~/Applications/Twinly`, so it works from the menu bar, Spotlight, Launchpad and the Dock.
- 🏷️ **Easy to tell apart**: twins get the original icon with a badge, each in its own colour: the number the name ends in (`Claude 2`, `claude2@example.com` → `2`) or its first letter (`W` for "Work").
- 🟢 **Live status**: see which twins are running; click a running twin to bring it forward.
- 🔄 **Update aware**: when a copied app (such as WeChat) updates, Twinly offers a one-click rebuild that keeps your data.
- 🧹 **Clean removal**: deleting a twin removes its launcher and, if you want, moves its data to the Bin. Data you kept is listed in the menu, so it is not forgotten.
- 🛟 **Hard to lose**: every twin app carries its own entry of the twin list. If the list file is damaged, Twinly rebuilds it from the apps; work cut short by a quit or crash is tidied up at the next start.

## ✅ Tested apps

| App | Method | Result |
|---|---|---|
| Claude (desktop) | Separate data folder | ✅ Runs next to the original, separate login |
| Cursor | Separate data folder + extensions folder | ✅ Runs next to the original, separate settings and extensions |
| Google Chrome | Separate data folder | ✅ Runs next to the original, separate profile set |
| WeChat 4.2 | Sandboxed copy | ✅ Runs next to the original, separate sandbox container |

Most Electron apps (Slack, Discord, Notion, VS Code…) and Chromium browsers (Edge, Brave, Arc…) use the same method as Claude and Chrome and should work the same way.

## 🧭 How it works

Twinly classifies each app by what is inside its bundle, then uses the matching isolation method:

```mermaid
flowchart TD
    A[Pick an app] --> E{App Sandbox<br/>entitlement?}
    E -- yes --> F[Sandboxed copy]
    E -- no --> B{Electron Framework<br/>inside?}
    B -- yes --> D[Separate data folder]
    B -- no --> C{Chromium framework<br/>with helper apps?}
    C -- yes --> D
    C -- no --> G[Not supported]

    D --> D1["Launcher app runs the original with<br/>--user-data-dir=…/Profiles/id"]
    F --> F1["Re-signed copy with a new bundle ID<br/>gets its own ~/Library/Containers/bundle-id"]
    G --> G1[Use a separate macOS user]
```

The sandbox check comes first: a sandboxed Electron app (a Mac App Store build) can't write to a data folder outside its own container, so it is copied instead.

### 📁 Separate data folder (Electron and Chromium apps)

Chromium and Electron keep every piece of state (logins, cookies, settings, caches) in one *user data directory* and accept `--user-data-dir` to move it. A second process pointed at a different folder is a completely separate app instance. The app on disk is untouched, so updates keep working.

VS Code forks such as Cursor also get `--extensions-dir`, so extensions are separate too.

### 📦 Sandboxed copy (App Store style apps such as WeChat)

Sandboxed apps refuse a second instance, and macOS stores their data in a container named after the bundle identifier. So Twinly builds a copy with a new identity:

```mermaid
flowchart LR
    A[ditto copy<br/>of the app] --> B["New bundle ID<br/>….twinly.id"]
    B --> C[Remove PlugIns,<br/>store receipt,<br/>provisioning profile]
    C --> D[Keep sandbox and app group,<br/>drop team-bound entitlements]
    D --> E[Write badged icon]
    E --> F[Ad hoc codesign<br/>outer bundle]
    F --> G[Register with<br/>Launch Services]
```

Things that turned out to matter, found while testing WeChat 4.2:

- **Team-bound entitlements must go.** `com.apple.developer.*`, the application identifier and keychain groups need the vendor's provisioning profile; macOS won't launch an ad hoc app that claims them.
- **The app group must stay unchanged.** WeChat derives its internal IPC channel names from it and crashes at launch if it is renamed. Each copy still gets its own sandbox container, which is where WeChat keeps its data.
- **Only the outer bundle is re-signed.** Nested frameworks keep the vendor's signatures; the ad hoc signature has no hardened-runtime library validation, so they still load.

## 🏗️ Architecture

```mermaid
flowchart TB
    subgraph App["Twinly.app (SwiftUI, menu bar)"]
        MV[MenuView<br/>TwinRow]
        AV[AddTwinView]
        MV --> M
        AV --> M
    end

    subgraph Core["TwinlyCore (Swift package)"]
        M[TwinlyModel<br/>@Observable]
        AI[AppInspector<br/>classify bundle]
        AC[AppCatalog<br/>installed apps]
        LP[LaunchPlanner<br/>what to start]
        BB[BundleBuilder<br/>launcher or clone]
        RT[TwinRuntime<br/>open / find / quit]
        ST[TwinStore<br/>twins.json]
    end

    subgraph OS["macOS"]
        LS[Launch Services<br/>NSWorkspace]
        CS[codesign / ditto]
        FS["~/Applications/Twinly<br/>~/Library/Application Support/Twinly<br/>~/Library/Containers"]
    end

    M --> AC & LP & BB & RT & ST
    AC --> AI
    BB --> LP
    RT --> LS
    BB --> CS
    BB --> FS
    ST --> FS
```

`TwinlyCore` holds all the logic, including the observable model, and has no UI, so it is tested on its own: the model's actions (add, rename, delete, repair) run in tests against real files with a stand-in for running apps. The app layer is only views.

### Telling a twin apart from the original

A data-folder twin runs the *same executable* as the original app, so Twinly reads each process's command line (`sysctl(KERN_PROCARGS2)`) and looks for its own `--user-data-dir`. A copied twin is found by its executable path.

### Where things live

| What | Where |
|---|---|
| Twin list | `~/Library/Application Support/Twinly/twins.json` |
| Data of a data-folder twin | `~/Library/Application Support/Twinly/Profiles/<id>` |
| Data of a copied twin | `~/Library/Containers/<bundle id>.twinly.<id>` |
| Launchable twin apps | `~/Applications/Twinly/<name>.app` |

## ⚠️ Known limitations

- **Start order for data-folder twins.** The twin and the original share one bundle ID, so while only the twin runs, clicking the original's Dock icon brings the *twin* forward. Open the original first, or use **⋯ → Open Original** in Twinly.
- **Copied apps don't self-update.** When the original updates, the twin shows **Update**; click it to rebuild. Your data is kept. The rebuilt copy has a new ad hoc signature, so macOS may ask again for permissions you had granted it (camera, microphone, screen recording).
- **Copies are modified apps.** Some vendors may not allow modified copies. Use the sandboxed-copy method at your own risk.
- **Browser sign-in can land in the wrong copy.** Apps that sign in through the browser (`claude://`, `cursor://`) hand the result to whichever copy macOS picks. Quit the original while signing in to the twin; after that both keep their own sessions.
- **Sandbox containers are protected by macOS.** Twinly can't delete a copied twin's container itself; it selects it in Finder so you can drag it to the Bin.
- **A copy registers the same link types as the original.** Links such as `weixin://` may open in either one; macOS decides.
- **Sandboxed Electron apps are copied, not relaunched.** That path follows the same steps as WeChat but has not been tried on a real Mac App Store Electron app.
- **Native, non-sandboxed apps** have no generic isolation hook. A separate macOS user account is the reliable option there.

## 📥 Install

1. Download `Twinly-x.y.z.zip` from the [latest release](https://github.com/AndyUneducated/Twinly/releases/latest) and unzip it. It runs on Apple silicon and Intel Macs with macOS 15 or later.
2. Move `Twinly.app` to `/Applications`.
3. Twinly is signed ad hoc, not notarized, so macOS blocks the first launch ("Apple could not verify…"). Since macOS 15, right-click → Open no longer gets past this. Either run:

```bash
xattr -dr com.apple.quarantine /Applications/Twinly.app
```

or open it once, then click **Open Anyway** in **System Settings › Privacy & Security**.

Twinly appears as a two-squares icon in the menu bar. Tick **Open at login** in its menu to keep it there.

## 🛠️ Build

Requirements: macOS 15+, Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
scripts/build.sh --install
```

This generates the Xcode project, builds a universal (Apple silicon + Intel) Release copy, and installs it to `/Applications`, quitting the running copy first. Twinly is signed ad hoc ("Sign to Run Locally"), so no Apple developer account is needed.

For development:

```bash
xcodegen generate && open Twinly.xcodeproj
```

To build the archive attached to each release:

```bash
scripts/release.sh
```

This writes `build/Twinly-<version>.zip` and its SHA-256 file. The version is `MARKETING_VERSION` in `project.yml`.

## 🧪 Tests

```bash
cd Packages/TwinlyCore && swift test
```

60 unit and integration tests cover app classification, launch plans, entitlement and Info.plist rewriting, launcher scripts, the process-argument parser, storage (a damaged list file, a list from a newer version), badge text and colours, twin name clashes, leftover data, building real signed launcher and clone bundles, and the model's actions: add, rename (with roll-back), delete, rebuilding a damaged list from the twin apps, and tidying up after an interrupted build or rename. Tests for specific installed apps skip themselves when the app is missing.

2 end-to-end tests launch real twins of Claude, Cursor, Chrome and WeChat next to the originals, check that each is detected and isolated, then quit only the twins. They open windows, so they only run on request:

```bash
cd Packages/TwinlyCore && TWINLY_E2E=1 swift test --filter EndToEnd
```

A UI smoke test drives the installed app through the real menu bar: it opens the panel and the Add window, checks the window comes to the front and takes typing, and that Escape closes it and Twinly returns to menu-bar-only. It never adds or deletes twins. The terminal needs Accessibility and Screen Recording permission:

```bash
scripts/ui-smoke.sh
```

```text
Packages/TwinlyCore/
├── Sources/TwinlyCore/   TwinlyModel, AppInspector, AppCatalog, LaunchPlanner, BundleBuilder,
│                         TwinRuntime, TwinStore, BadgeIcon, Leftovers, ProcessArguments
└── Tests/TwinlyCoreTests/ CoreTests, ModelTests, LeftoverTests, IntegrationTests, EndToEndTests
Twinly/                   SwiftUI app: menu, Add window, dialogs
scripts/                  build.sh, ui-smoke.sh, make-icon.swift, window-shot.swift
```

`Twinly --preview` opens the menu and the Add window as normal windows; `scripts/window-shot.swift` captures them (that is how the screenshots above were made).

## 📄 License

Copyright © 2026 AndyUneducated. All rights reserved.

The source is public to read, not open source. You may download the official builds from [Releases](https://github.com/AndyUneducated/Twinly/releases) and use them on your own Macs. Modifying, redistributing or selling the code or builds is not allowed without written permission. See [LICENSE](LICENSE).
