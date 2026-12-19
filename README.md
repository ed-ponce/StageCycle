# StageCycle 0.4.1

**A small macOS research prototype for cycling through native Stage Manager groups with global keyboard shortcuts.**

StageCycle exists to explore a missing macOS interaction: moving to the previous or next native Stage Manager group without opening Mission Control or clicking the Recent Apps strip.

This repository is intentionally published as a **source-first collaboration project**, not as a polished end-user product. It distributes source code and build instructions only: there are no prebuilt application downloads, DMG installers, Homebrew casks or automatic updates. Contributors are expected to build and test it themselves on macOS. The aim is to make the current experiment understandable, reproducible and easy for a macOS/Swift developer to inspect, test, replace or take further. A stronger implementation—or an equivalent feature upstreamed into an established macOS utility—would be a successful outcome.

> **Status: experimental / seeking a maintainer.** The current implementation has been tested interactively by its original author on macOS 27, but has not been independently validated across macOS releases, display configurations or hardware. It depends on undocumented macOS interfaces and can break without notice.

## What it does

- Registers customizable global shortcuts for the next and previous Stage Manager groups.
- Maintains one circular stage order so switching direction does not redefine the current stage's position.
- Activates a real window belonging to the destination group. On macOS 27 this has been more reliable than pressing Stage Manager's thumbnail controls.
- Keeps Accessibility discovery and window activation off the shortcut's critical path, with rapid requests coalesced to the latest pending activation.
- Runs as a menu-bar-only app with no Dock icon or regular preferences window.
- Can register itself as a login item.
- Writes a bounded diagnostic log and can export or copy a redacted diagnostic report.
- Bounds individual Accessibility messages to reduce stalls caused by unresponsive target applications.
- Reconciles its logical stage cursor after confirmed or failed activation, without allowing stale observations or callbacks to overwrite newer shortcut requests.
- Starts verification only after a corresponding activation attempt returns, so a slow earlier Accessibility request cannot consume the newer request's verification window.

Default shortcuts:

| Action | Shortcut |
| --- | --- |
| Next stage | `⌃⌥⌘→` |
| Previous stage | `⌃⌥⌘←` |

Both shortcuts can be changed from the menu-bar menu.

## Why this repository exists

Apple does not provide a documented public API for enumerating or activating native Stage Manager groups. The current prototype therefore relies on reverse-engineered Accessibility behavior and a private symbol lookup. That makes this code useful as a working experiment and a record of observed behavior, but a poor foundation for promising long-term compatibility.

The project is looking for help from people who know macOS internals, AppKit, Accessibility, Swift concurrency and application distribution. In particular, contributors are invited to:

- audit and explain the undocumented interfaces;
- reproduce the behavior on different macOS versions and display configurations;
- improve or replace the stage-discovery and window-activation code;
- review the circular ordering and concurrency model;
- turn the prototype into a maintainable app, library or feature;
- decide whether this idea belongs in a broader utility instead of remaining standalone.

**The original author is not positioning this as a finished competing window manager.** The goal is to share the work and make it easier for a more experienced Swift/macOS developer to take ownership.

## Possible upstream destination: Vorssaint

One possible home for this functionality is [Vorssaint](https://github.com/vorssaint/vorssaint-utils), an open-source macOS menu-bar toolkit that already includes window-management features. A native Stage Manager group switcher could be a useful addition to that project, but this repository is independent and is not affiliated with or endorsed by Vorssaint. Integration would be a conversation with its maintainers, not an assumption. They may prefer to reuse the findings, redesign the implementation or decline the feature. StageCycle is currently MIT-licensed, while the Vorssaint repository currently identifies its source as GPL-3.0-or-later; any direct code reuse should be reviewed with the maintainers and preserve the applicable license notices.

## Project layout

```text
StageCycle/
├── Sources/
│   ├── StageCycleCore/          # Framework-independent ordering and activation state
│   └── StageCycle/              # macOS menu-bar application
│       ├── Accessibility/       # Timed Accessibility helpers and private window-ID bridge
│       ├── App/                 # App entry point and menu-bar delegate
│       ├── Diagnostics/         # Asynchronous, rotating diagnostics
│       ├── Models/              # App-specific data models and shortcuts
│       ├── StageManager/        # Discovery, ordering integration and activation
│       └── UI/                  # Small shortcut-capture panel
├── Tests/
│   └── StageCycleCoreTests/     # Tests for ordering, pending requests and recovery
├── docs/                        # Architecture and manual test notes
├── .github/                     # Issue and pull-request templates
├── Package.swift
├── VERSION                      # Single source for app bundle version metadata
└── build.sh
```

The stage-ordering and activation-state core has no AppKit or Accessibility dependency and is testable independently. `VERSION` is the source for the app bundle's short version and build version. The app target remains macOS-specific. The GitHub Actions workflow runs the test suite and assembles the app bundle on a macOS runner.

## Requirements

- macOS 14 or later (the current runtime behavior has only been confirmed by the original author on macOS 27).
- Xcode Command Line Tools, including Swift and `swift package`.
- Stage Manager enabled, with its Recent Apps strip visible for group discovery.
- Accessibility permission for StageCycle.

No third-party package dependencies are required.

## Build from source

Clone the repository:

```sh
git clone https://github.com/REPLACE_WITH_OWNER/StageCycle.git
cd StageCycle
```

Build the app bundle:

```sh
./build.sh
open build/StageCycle.app
```

Or build, copy to `~/Applications`, and launch:

```sh
./build.sh --install
```

The script uses ad-hoc signing by default. This is intended for local development only; it is not Developer ID signed or notarized. Ad-hoc rebuilding may require you to remove and re-grant StageCycle's Accessibility permission because the code signature changes. A stable local identity can be supplied with `STAGECYCLE_SIGN_IDENTITY`.

Run the framework-independent tests:

```sh
swift test
```

Build the executable directly with SwiftPM (without creating the `.app` wrapper):

```sh
swift build -c release --product StageCycle
```

The `.app` wrapper matters for menu-bar behavior and `SMAppService.mainApp` login-item registration. Use `build.sh` when testing those features.

## First launch and permissions

1. Launch `build/StageCycle.app`.
2. Open its menu-bar item and choose **Accessibility Access…**.
3. Enable StageCycle in System Settings → Privacy & Security → Accessibility (the exact label may vary by macOS release).
4. Confirm Stage Manager is enabled and its Recent Apps strip is visible.
5. Use the default shortcuts or change them from the menu.

The app requests Accessibility access because it needs to inspect the WindowManager accessibility hierarchy and identify windows belonging to other applications. It does not need root privileges or a privileged daemon.

**Launch at Login** is optional. It uses `SMAppService.mainApp`; keep the built app at a stable path after enabling it.

## Diagnostics

The menu offers:

- **Copy Diagnostics** — copies system/build details, cached runtime state, capability checks and the log to the clipboard.
- **Export Diagnostic Report…** — saves the same report as a text file.
- **Open Diagnostic Log…** — opens `~/Library/Logs/StageCycle.log`.

Reports include the WindowManager process check, private window-ID bridge availability, hotkey registration status, Accessibility authorization, App Translocation detection, cached stage counts, activation generation, snapshot age, and the last snapshot/activation outcomes. The current user's home-directory path is replaced with `~`. Window titles and document names are not intentionally recorded; inspect reports before sharing them.

The active log rotates at approximately 1 MB and keeps three previous files (`StageCycle.log.1` through `.3`). Window titles and document names are not intentionally recorded. Review a report before posting it publicly.

## Known limitations and risks

- `AXWindowsIDs` is an undocumented Accessibility attribute used to discover the groups represented by Stage Manager.
- `_AXUIElementGetWindow` is a private macOS symbol resolved dynamically to map an Accessibility window to a Core Graphics window ID. It is not an API Apple promises to preserve.
- Raising a real window belonging to a destination group is the current activation mechanism. Its observed behavior may differ across macOS versions and applications.
- The active stage is absent from the visible sidebar. The initial circular origin is therefore arbitrary; the order is seeded from visible groups and then preserved.
- Window IDs are session-scoped. A new login or restart may cause the order to be initialized again.
- When group membership changes, StageCycle uses window-ID overlap to reconcile identity. Tied overlap matches are deliberately treated as ambiguous rather than selected arbitrarily.
- Accessibility messages use a per-element 0.5-second timeout. Discovery also has a five-second traversal budget, and a single activation has a two-second candidate-resolution budget. These are best-effort bounds; a currently executing system call can overrun a deadline by up to its own messaging timeout.
- Activation verification is scheduled after the activation attempt returns and retries up to three observations. If it confirms a different active stage, the logical cursor is resynchronized to that observed stage. If all observations fail, the pending cursor is cleared until the next successful snapshot.
- Multiple displays, full-screen windows, minimized windows and unusual Accessibility implementations need more independent testing.
- This project has not been security-audited, notarized or validated as a general-purpose release.

Do not rely on StageCycle for critical workflows. macOS updates may break it.

## Contributing

Contributions are welcome, especially reproducible test results from macOS versions and display configurations the original author cannot test.

Start with [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/TESTING.md](docs/TESTING.md). Please open an issue before undertaking a large rewrite; the project is deliberately open to replacing substantial parts of the implementation.

Useful contributions include documentation of Accessibility-tree changes, tests, alternative discovery/activation strategies, performance profiling, macOS compatibility reports and a maintainable architectural rewrite.

## License

MIT. See [LICENSE](LICENSE).

StageCycle is an independent community experiment. It is not affiliated with Apple, and it is not affiliated with Vorssaint.
