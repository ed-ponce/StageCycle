# Changelog

## 0.4.1 — activation recovery and bounded Accessibility calls

- Added `StageCycleState` to coordinate the circular order, logical cursor, pending activation and request generations independently of AppKit.
- Discarded stale observations before they can mutate the circular order or cursor, preventing outdated sidebar membership from removing the newly active stage.
- Prevented stale callbacks from rolling the logical cursor backwards over newer requests or settled state.
- Added generation-aware activation confirmation and rollback to the stage actually observed by macOS.
- Schedule activation verification only after the corresponding window-activation attempt returns. This prevents verification from timing out while an older activation is still blocking the serial activation queue.
- Added up to three asynchronous verification attempts; a confirmed mismatch resynchronizes the cursor, while an unknown outcome clears the pending cursor for the next successful discovery.
- Added per-element 0.5-second Accessibility messaging timeouts for WindowManager discovery and target-application activation, alongside cooperative discovery and activation budgets.
- Added regression tests for stale observations, stale callbacks, failed activation recovery, cursor re-use after rollback, pending cursor preservation, and reset invalidation.
- Expanded Copy Diagnostics with the last snapshot and activation outcomes, the private window-ID bridge capability, WindowManager availability, hotkey registration results and App Translocation detection.
- Rechecks Accessibility authorization when the app becomes active, allowing discovery to start after permission is granted without relaunching.
- Refreshes discovery when a cached stage cannot be resolved, rather than leaving the cursor pending against stale data.
- Removed the unused Stage Manager thumbnail reference from `StageGroup`.
- Centralized bundle version metadata in `VERSION` and added copyright metadata to the generated app bundle.
- Reused the ISO-8601 log timestamp formatter on the diagnostics queue.


## 0.4.0 — collaboration and reliability groundwork

- Reorganized the monolithic Swift source into focused app files and a framework-independent `StageCycleCore` module.
- Extracted circular order and window-ID overlap reconciliation into a testable core type.
- Added unit tests for bidirectional cycling, wraparound, identity changes, appended groups, ambiguous matches, duplicate keys and reset behavior.
- Preserved and migrated the existing `StageCycle.order.v2` preference to `StageCycle.order.v3`.
- Added a confirmed **Reset Stage Order…** menu command.
- Added an **Accessibility Access…** menu action that invokes Apple's Accessibility permission prompt.
- Moved diagnostic writes to a dedicated serial queue and added 1 MB log rotation with three retained backups.
- Added **Export Diagnostic Report…** with OS/build information and home-directory path redaction.
- Added Swift Package Manager structure, a source build script, contributor documentation, testing notes, issue templates and security guidance.
- Clarified that the project is an experimental source-first collaboration effort, not a packaged end-user release.
- Preserved the 0.3.4 window activation, shortcut handling, rapid-switching and login-item implementation.

## 0.3.4

- Removes the fixed 0.7-second transition gate. Every shortcut press advances the shared circular cursor immediately.
- Moves Stage Manager snapshot discovery off the shortcut-processing queue and warms the snapshot when the app launches.
- Uses the most recent complete snapshot while a refresh happens in the background.
- Moves window activation to a dedicated serial queue so Accessibility calls do not block shortcut-state updates.
- Coalesces queued activations to the newest requested target while preserving every press in the logical cursor.
- Removes the blocking three-attempt activation and repeated 0.45-second snapshot verification loop.
- Performs one debounced, asynchronous verification after the latest activation, only for diagnostics.
- Shares one serial observation queue for refreshes and verification to avoid concurrent full Accessibility-tree scans.
- Resolves `_AXUIElementGetWindow` once instead of performing `dlsym` for every window.
- Adds queue, snapshot-age, refresh, and activation timing to the diagnostic log.

## 0.3.3

- Uses real application windows to activate destination stages on macOS 27.
- Preserves customizable next/previous shortcuts, circular ordering, Launch at Login, and diagnostic logging.
