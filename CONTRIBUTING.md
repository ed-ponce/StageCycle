# Contributing

StageCycle is a research prototype looking for macOS/Swift developers who can validate, improve or replace its implementation. Large architectural changes are welcome; preserving the current code is not a goal in itself if a safer or more reliable approach exists.

## Before changing code

1. Read the README and [the testing notes](docs/TESTING.md).
2. Check existing issues and open a discussion for a substantial redesign.
3. State which macOS version, Mac architecture and display configuration you can test.

## Development setup

- macOS 14 or later.
- Xcode Command Line Tools with Swift Package Manager.
- Stage Manager enabled for runtime testing.

The GitHub Actions workflow runs `swift test` and assembles the app bundle on a macOS runner.

Run the pure-core tests locally:

```sh
swift test -Xswiftc -strict-concurrency=complete
```

This checks the framework-independent core with complete Swift concurrency diagnostics. The macOS app target still needs to be built on macOS.

Build the app bundle:

```sh
./build.sh
```

Run it:

```sh
open build/StageCycle.app
```

## Contribution priorities

- Public/documented alternatives to private Accessibility interfaces.
- Accurate macOS-version and multi-display testing.
- Deterministic stage identity and ordering.
- Correctness under rapid shortcut input, stale observations and failed activation recovery.
- Accessibility message timeout behavior with unresponsive applications.
- Better diagnostics that do not collect document names or window titles.
- Accessibility-permission and login-item lifecycle handling.

## Code guidelines

- Keep the stage-ordering core independent of AppKit and Accessibility.
- Keep slow Accessibility calls off the shortcut-state queue.
- Do not log window titles, document names, clipboard contents or other user content.
- Add or update tests for changes to `StageCycleCore`, especially request generations and failure recovery.
- Avoid treating a successful Accessibility return code as proof that a stage transition completed; confirmation must compare the observed active group.
- Explain any use of private APIs and document observed OS versions; do not present private behavior as a supported Apple contract.
- Prefer small, reviewable changes. Refactors that replace the implementation are welcome when accompanied by reproduction steps and test evidence.

## Pull requests

A useful pull request includes:

- the problem and intended behavior;
- macOS version and hardware architecture tested;
- Stage Manager configuration (including Recent Apps visibility and display count);
- steps to reproduce and expected/actual behavior;
- relevant sanitized diagnostic output;
- test results (`swift test`) where applicable.

Please do not attach an unredacted diagnostic log. Review exported reports before sharing them.

## Scope

StageCycle is not intended to become a general window manager. Its focus is native Stage Manager group navigation. An upstream implementation in an existing utility may be preferable to expanding this standalone project.
