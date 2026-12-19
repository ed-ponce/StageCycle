# Before publishing this repository

1. Create a public GitHub repository named `StageCycle` (or choose another name).
2. Replace the placeholder clone URL in `README.md` with the actual owner/repository URL.
3. Confirm the repository owner/contact method and update `SECURITY.md` and `CODE_OF_CONDUCT.md` accordingly.
4. Review the MIT license attribution and decide whether to add a named copyright holder.
5. Enable GitHub Issues and Discussions if desired. Enable private vulnerability reporting if available.
6. Update `VERSION` once; `build.sh` reads it for both `CFBundleShortVersionString` and `CFBundleVersion`. Keep the README and changelog version headings in sync.
7. Before pushing, run `swift test -Xswiftc -strict-concurrency=complete`, `bash -n build.sh`, and a native macOS build via `./build.sh`.
8. Push the source tree; do not commit `.build/`, `build/`, derived data or local diagnostic logs.
9. Invite macOS/Swift developers to reproduce the manual test matrix, audit the private API boundary and propose a maintainable implementation.

This repository is source-first. It intentionally does not contain release binaries, a DMG, a Homebrew cask or an automatic updater.
