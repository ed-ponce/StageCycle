# Architecture notes

## Runtime flow

1. `AppDelegate` registers Carbon global hotkeys and creates the menu-bar UI.
2. `StageManagerController` serializes shortcut-state changes on its controller queue.
3. A cached `StageSnapshot` represents the latest complete observation of WindowManager's Accessibility tree and Core Graphics window list.
4. `StageCycleState` owns the stable circular order, current logical cursor, pending activation and monotonically increasing generation. It has no AppKit or Accessibility dependency.
5. The activation queue resolves a real application AX window for a selected Core Graphics window ID, activates the owning app and raises that window.
6. Only after that activation attempt returns does the controller schedule verification on the observation queue. Verification can confirm a request or resynchronize the logical cursor after a stable mismatch.

## Important queues

- **Controller queue:** owns `StageCycleState`, cached snapshot references, refresh state and generation-aware reconciliation.
- **Observation queue:** reads the WindowManager Accessibility hierarchy and performs delayed verification.
- **Activation queue:** serializes app activation and AX window raising; queued obsolete generations are skipped.
- **Diagnostics queue:** appends and rotates the log without blocking shortcut processing.

Do not move blocking Accessibility calls onto the controller queue. Do not run competing WindowManager tree scans concurrently without profiling the effect.

## Private macOS interfaces

The current implementation uses:

- `AXWindowsIDs`, an undocumented Accessibility attribute observed on WindowManager group elements;
- `_AXUIElementGetWindow`, a private symbol resolved dynamically to map an AX window element to its Core Graphics window ID.

The code deliberately keeps the private symbol lookup in `AccessibilitySupport.swift`. A replacement should preserve a narrow boundary around private implementation details and provide an explicit failure path when a capability is unavailable.

The current activation strategy raises a real application window from the target group. It does not depend on `AXPress` on Stage Manager's thumbnails, which was observed to acknowledge the request without switching on the author's macOS 27 setup.

Every remote Accessibility element used for attribute reads, child traversal or activation receives a 0.5-second per-element messaging timeout through `AXUIElementSetMessagingTimeout`. The timeout is applied to the specific element; StageCycle does not change the process-wide Accessibility timeout. Discovery has an additional five-second traversal budget, and each activation has a two-second candidate-resolution budget. These are cooperative deadlines checked between remote calls, not hard real-time guarantees.

## Stage identity and order

A group's current identity is the sorted list of its window IDs. `StageOrder` stores those keys in a circular sequence, remaps changed groups by overlap, and appends newly discovered groups. Equal top overlap scores are treated as ambiguous rather than arbitrarily selected.

Window IDs are session-scoped. The persisted order is a best-effort preference, not a durable identity across logout/restart. The active group is generally absent from the sidebar, so the initial ring origin is arbitrary.

## Threading and rapid input

Each key press advances the logical cursor immediately. Activation is performed separately. Pending activations are coalesced to the newest generation, while the controller retains the logical result of all shortcut presses. Diagnostic verification is asynchronous and must not gate later shortcuts.

`StageCycleState` protects pending requests from stale observations. Each snapshot records the cursor-state revision at which its read began. If the state changes before that observation returns, the observation is discarded before it can mutate either the order or cursor; this prevents a stale sidebar from removing the stage that has just been restored. A pending request is settled only by a current-generation verification: a matching observation confirms it; a stable mismatch resynchronizes the cursor to the stage macOS actually displays. If all verification reads fail, the pending cursor is abandoned so the next successful snapshot can reinitialize it.

Verification is scheduled after the corresponding activation attempt returns. This avoids starting its retry budget while the serial activation queue is still blocked on an earlier request. It currently performs up to three observations separated by a short delay. This is a bounded best-effort confirmation, not a guarantee that Stage Manager has completed every animation before the cursor is settled.
