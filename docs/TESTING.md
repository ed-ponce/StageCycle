# Testing notes

## Automated tests

Run:

```sh
swift test
```

These tests cover only the framework-independent `StageCycleCore` module: circular next/previous navigation, wraparound, identity reconciliation, append behavior, ambiguous overlap, canonical keys, pending activation generations, stale observations, confirmation, rollback/resynchronization, unknown outcomes and reset invalidation.

## Manual macOS test matrix

The app cannot be meaningfully validated on Linux or in a generic CI environment. Runtime testing requires a Mac with Stage Manager enabled and Accessibility permission granted to the built app.

Record the exact macOS build, Mac architecture, number of displays and Stage Manager settings for each run.

| Area | Manual test |
| --- | --- |
| Discovery | Enable Stage Manager and show Recent Apps; confirm the log discovers groups. |
| Basic navigation | Cycle next and previous across at least three groups. |
| Circular boundaries | Test next from the final group and previous from the first. |
| Alternating input | Press next then previous, and previous then next, including during animations. |
| Rapid input | Send repeated presses quickly; confirm the final visible group corresponds to the logical cursor. |
| Window changes | Add/remove windows in a group and confirm order remains stable. |
| Group changes | Create and close groups; confirm new groups append and closed groups disappear. |
| Permission lifecycle | Launch without Accessibility permission, request it from the menu, grant it, return to StageCycle, and confirm discovery starts without relaunching. |
| Login item | Enable, approve if required, log out/in, then disable. |
| Reset order | Reset and confirm the order is reseeded from the current sidebar. |
| Diagnostics | Force log rotation, copy diagnostics and export a report; inspect for private data before sharing. |
| Unresponsive target | Use an app with a stalled Accessibility server if available; confirm an individual AX request times out and later shortcuts remain processable. |
| Failed activation recovery | Make a target window unavailable or minimize it; after verification settles, confirm the next shortcut starts from the stage macOS actually displays. |
| Stale verification | Trigger a switch, immediately trigger another, and confirm the first verification cannot undo the newest cursor. |
| Verification ordering | Confirm verification begins only after the corresponding activation attempt returns; a slow AX target must not cause premature cursor rollback. |
| Translocated bundle | Launch a quarantined/translocated copy where possible and confirm the diagnostic report identifies App Translocation. |
| Multi-display | Repeat navigation with Stage Manager windows on one and multiple displays. |
| Full screen/minimized | Record behavior with full-screen and minimized app windows. |

## Test results for 0.4.1

The framework-independent suite currently contains 25 tests and passes on Swift 6.2.1 under Linux, including a complete-concurrency-checking build of the core target. This validates the pure state and ordering logic only; it does not compile or exercise the AppKit application target.

## Known test gaps

The original author has reported successful interactive switching on macOS 27 with the 0.3.3/0.3.4 activation approach. This is not equivalent to a compatibility claim. Other macOS releases, Intel hardware, multiple displays and third-party AX implementations still need independent validation.
