import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import StageCycleCore

final class StageManagerController {
    private let defaults = UserDefaults.standard
    private let queue = DispatchQueue(label: "info.ed.stagecycle.controller", qos: .userInitiated)
    private let observationQueue = DispatchQueue(label: "info.ed.stagecycle.observation", qos: .utility)
    private let activationQueue = DispatchQueue(label: "info.ed.stagecycle.activation", qos: .userInitiated)
    private let refreshInterval: TimeInterval = 2.0

    // Controller state is accessed only on `queue`.
    private var cachedSnapshot: StageSnapshot?
    private var state = StageCycleState(
        savedKeys: UserDefaults.standard.stringArray(forKey: DefaultsKey.order)
            ?? UserDefaults.standard.stringArray(forKey: DefaultsKey.legacyOrder)
            ?? []
    )
    private var lastRefresh = Date.distantPast
    private var lastSnapshotResult = "not yet observed"
    private var lastActivationResult = "no activation requested"
    private var refreshInProgress = false
    private var refreshRequestedAgain = false
    private var verificationWorkItem: DispatchWorkItem?
    private let verificationDelay: TimeInterval = 0.45
    private let maximumVerificationAttempts = 3
    private let snapshotTimeBudget: TimeInterval = 5.0
    private let activationTimeBudget: TimeInterval = 2.0

    // Shared with activationQueue so obsolete queued activations can be skipped.
    private let activationGenerationLock = NSLock()
    private var latestActivationGeneration = 0

    func prepare() {
        queue.async { [weak self] in
            self?.requestSnapshotRefresh(force: true)
        }
    }

    func cycleNext(completion: @escaping (Result<String, Error>) -> Void) {
        cycle(.next, completion: completion)
    }

    func cyclePrevious(completion: @escaping (Result<String, Error>) -> Void) {
        cycle(.previous, completion: completion)
    }

    private func cycle(
        _ direction: StageDirection,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            let requestStarted = Date()

            do {
                guard let snapshot = self.cachedSnapshot else {
                    self.requestSnapshotRefresh(force: true)
                    throw StageCycleError.discoveryInProgress
                }

                // Refresh discovery away from the shortcut's critical path. The
                // previous complete snapshot remains usable while this runs.
                self.requestSnapshotRefreshIfStale()

                if self.state.currentKey == nil {
                    _ = self.state.reconcile(
                        sidebarKeys: snapshot.sidebarGroups.map(\.key),
                        actualCurrentKey: snapshot.currentGroup.key,
                        observationRevision: self.state.revision
                    )
                }

                guard !self.state.order.keys.isEmpty else {
                    throw StageCycleError.noStageButtons
                }

                guard let intent = self.state.request(direction) else {
                    DispatchQueue.main.async {
                        completion(.success("Only one stage is currently available."))
                    }
                    return
                }

                self.setLatestActivationGeneration(intent.generation)

                guard let target = snapshot.allGroups.first(where: { $0.key == intent.targetKey }) else {
                    _ = self.state.abandonPendingActivation(ifCurrentGeneration: intent.generation)
                    self.lastActivationResult = "target unavailable in cached snapshot: \(intent.targetKey), generation=\(intent.generation)"
                    self.requestSnapshotRefresh(force: true)
                    throw StageCycleError.noTargetWindow
                }

                self.defaults.set(self.state.order.keys, forKey: DefaultsKey.order)

                let snapshotAge = Date().timeIntervalSince(self.lastRefresh)
                StageCycleLog.write(
                    "queued action=\(direction.actionName), target=\(target.key), generation=\(intent.generation), snapshotAgeMs=\(Int(snapshotAge * 1000)), queueMs=\(Int(Date().timeIntervalSince(requestStarted) * 1000))"
                )

                // AX calls can take time. Keep them off the state queue so new
                // presses can update the logical cursor without waiting. Pending
                // activations that have not started are coalesced to the newest.
                self.activationQueue.async { [weak self] in
                    guard let self else { return }
                    guard self.isLatestActivationGeneration(intent.generation) else {
                        StageCycleLog.write("activation skipped: superseded before execution; generation=\(intent.generation)")
                        return
                    }

                    let activationStarted = Date()
                    do {
                        try self.activate(target, using: snapshot.windowsByID)
                        StageCycleLog.write(
                            "activation request issued: action=\(direction.actionName), stage=\(target.key), generation=\(intent.generation), durationMs=\(Int(Date().timeIntervalSince(activationStarted) * 1000))"
                        )
                        self.queue.async {
                            guard self.isLatestActivationGeneration(intent.generation) else { return }
                            self.lastActivationResult = "request issued: action=\(direction.actionName), stage=\(target.key), generation=\(intent.generation)"
                            self.scheduleVerification(for: target, generation: intent.generation)
                        }
                        DispatchQueue.main.async {
                            guard self.isLatestActivationGeneration(intent.generation) else { return }
                            completion(.success("Requested \(direction.actionName) stage."))
                        }
                    } catch {
                        StageCycleLog.write(
                            "activation request failed: action=\(direction.actionName), stage=\(target.key), generation=\(intent.generation), error=\(error.localizedDescription)"
                        )
                        self.queue.async {
                            guard self.isLatestActivationGeneration(intent.generation) else { return }
                            self.lastActivationResult = "request failed: action=\(direction.actionName), stage=\(target.key), generation=\(intent.generation), error=\(error.localizedDescription)"
                            self.scheduleVerification(for: target, generation: intent.generation)
                        }
                        DispatchQueue.main.async {
                            guard self.isLatestActivationGeneration(intent.generation) else { return }
                            completion(.failure(error))
                        }
                    }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private func requestSnapshotRefreshIfStale() {
        guard Date().timeIntervalSince(lastRefresh) >= refreshInterval else { return }
        requestSnapshotRefresh()
    }

    private func requestSnapshotRefresh(force: Bool = false) {
        if refreshInProgress {
            if force { refreshRequestedAgain = true }
            return
        }
        guard force || Date().timeIntervalSince(lastRefresh) >= refreshInterval else { return }

        refreshInProgress = true
        lastSnapshotResult = "refresh in progress"
        let started = Date()
        let revisionAtStart = state.revision
        observationQueue.async { [weak self] in
            guard let self else { return }
            let result: Result<StageSnapshot, Error>
            do {
                result = .success(try self.readSnapshot())
            } catch {
                result = .failure(error)
            }

            self.queue.async {
                self.finishSnapshotRefresh(
                    result,
                    started: started,
                    observationRevision: revisionAtStart
                )
            }
        }
    }

    private func finishSnapshotRefresh(
        _ result: Result<StageSnapshot, Error>,
        started: Date,
        observationRevision: Int
    ) {
        refreshInProgress = false
        lastRefresh = Date()

        switch result {
        case .success(let snapshot):
            lastSnapshotResult = "success: sidebar groups=\(snapshot.sidebarGroups.count), durationMs=\(Int(Date().timeIntervalSince(started) * 1000))"
            _ = state.reconcile(
                sidebarKeys: snapshot.sidebarGroups.map(\.key),
                actualCurrentKey: snapshot.currentGroup.key,
                observationRevision: observationRevision
            )
            defaults.set(state.order.keys, forKey: DefaultsKey.order)
            cachedSnapshot = snapshot

            StageCycleLog.write(
                "snapshot cached: sidebar groups=\(snapshot.sidebarGroups.count), current windows=\(snapshot.currentGroup.windowIDs.count), stages=\(state.order.keys.count), pendingActivation=\(state.hasPendingActivation), durationMs=\(Int(Date().timeIntervalSince(started) * 1000))"
            )

        case .failure(let error):
            lastSnapshotResult = "failed: \(error.localizedDescription)"
            StageCycleLog.write("snapshot refresh failed: durationMs=\(Int(Date().timeIntervalSince(started) * 1000)), error=\(error.localizedDescription)")
        }

        if refreshRequestedAgain {
            refreshRequestedAgain = false
            requestSnapshotRefresh(force: true)
        }
    }

    private func setLatestActivationGeneration(_ generation: Int) {
        activationGenerationLock.lock()
        defer { activationGenerationLock.unlock() }
        latestActivationGeneration = generation
    }

    private func isLatestActivationGeneration(_ generation: Int) -> Bool {
        activationGenerationLock.lock()
        defer { activationGenerationLock.unlock() }
        return generation == latestActivationGeneration
    }

    private func scheduleVerification(
        for stage: StageGroup,
        generation: Int,
        attempt: Int = 1
    ) {
        verificationWorkItem?.cancel()
        let targetIDs = Set(stage.windowIDs)
        let stageKey = stage.key
        let stateRevision = state.revision
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isLatestActivationGeneration(generation) else { return }

            do {
                let snapshot = try self.readSnapshot(log: false)
                self.queue.async {
                    guard self.isLatestActivationGeneration(generation) else { return }

                    _ = self.state.reconcile(
                        sidebarKeys: snapshot.sidebarGroups.map(\.key),
                        actualCurrentKey: snapshot.currentGroup.key,
                        observationRevision: stateRevision
                    )
                    self.cachedSnapshot = snapshot
                    let currentIDs = Set(snapshot.currentGroup.windowIDs)
                    let targetIsCurrent = !currentIDs.isDisjoint(with: targetIDs)

                    if targetIsCurrent {
                        _ = self.state.confirm(
                            actualCurrentKey: snapshot.currentGroup.key,
                            ifCurrentGeneration: generation
                        )
                        self.persistOrder()
                        self.lastActivationResult = "confirmed: stage=\(stageKey), generation=\(generation), attempt=\(attempt)"
                        StageCycleLog.write(
                            "activation verified: stage=\(stageKey), generation=\(generation), attempt=\(attempt)"
                        )
                    } else if attempt < self.maximumVerificationAttempts {
                        StageCycleLog.write(
                            "activation not yet visible: target=\(stageKey), observed=\(snapshot.currentGroup.key), generation=\(generation), attempt=\(attempt)"
                        )
                        self.scheduleVerification(
                            for: stage,
                            generation: generation,
                            attempt: attempt + 1
                        )
                    } else {
                        let resynchronized = self.state.resynchronize(
                            actualCurrentKey: snapshot.currentGroup.key,
                            ifCurrentGeneration: generation
                        )
                        self.persistOrder()
                        self.lastActivationResult = "not confirmed: requested=\(stageKey), observed=\(snapshot.currentGroup.key), cursor resynchronized=\(resynchronized), generation=\(generation)"
                        StageCycleLog.write(
                            "activation not confirmed; cursor resynchronized=\(resynchronized), observed stage=\(snapshot.currentGroup.key), requested=\(stageKey), generation=\(generation), attempts=\(attempt)"
                        )
                        if resynchronized {
                            self.reportActivationIssue("Stage switch did not complete. StageCycle resynchronized its position.")
                        }
                    }
                }
            } catch {
                self.queue.async {
                    guard self.isLatestActivationGeneration(generation) else { return }
                    if attempt < self.maximumVerificationAttempts {
                        StageCycleLog.write(
                            "activation verification unavailable: stage=\(stageKey), generation=\(generation), attempt=\(attempt), error=\(error.localizedDescription)"
                        )
                        self.scheduleVerification(
                            for: stage,
                            generation: generation,
                            attempt: attempt + 1
                        )
                    } else {
                        let abandoned = self.state.abandonPendingActivation(
                            ifCurrentGeneration: generation
                        )
                        self.lastActivationResult = "outcome unknown: pending cursor cleared=\(abandoned), generation=\(generation), error=\(error.localizedDescription)"
                        StageCycleLog.write(
                            "activation outcome unknown; pending cursor cleared=\(abandoned), generation=\(generation), error=\(error.localizedDescription)"
                        )
                        self.reportActivationIssue("Stage switch outcome is unknown. StageCycle will rediscover the active stage.")
                        self.requestSnapshotRefresh(force: true)
                    }
                }
            }
        }
        verificationWorkItem = workItem
        observationQueue.asyncAfter(deadline: .now() + verificationDelay, execute: workItem)
    }

    private func reportActivationIssue(_ message: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .stageCycleActivationIssue,
                object: nil,
                userInfo: ["message": message]
            )
        }
    }

    private func persistOrder() {
        defaults.set(state.order.keys, forKey: DefaultsKey.order)
    }

    func resetOrder(completion: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.state.reset()
            self.setLatestActivationGeneration(self.state.generation)
            self.verificationWorkItem?.cancel()
            self.defaults.removeObject(forKey: DefaultsKey.order)
            self.defaults.removeObject(forKey: DefaultsKey.legacyOrder)

            if let snapshot = self.cachedSnapshot {
                _ = self.state.reconcile(
                    sidebarKeys: snapshot.sidebarGroups.map(\.key),
                    actualCurrentKey: snapshot.currentGroup.key,
                    observationRevision: self.state.revision
                )
                self.persistOrder()
            }

            StageCycleLog.write("stage order reset; stages=\(self.state.order.keys.count)")
            DispatchQueue.main.async(execute: completion)
        }
    }

    func diagnosticSummary(completion: @escaping (String) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.cachedSnapshot
            let snapshotAge = self.lastRefresh == .distantPast
                ? "never"
                : "\(Int(Date().timeIntervalSince(self.lastRefresh) * 1000))"
            let summary = """
            Cached sidebar groups: \(snapshot?.sidebarGroups.count ?? 0)
            Cached current-stage windows: \(snapshot?.currentGroup.windowIDs.count ?? 0)
            Cached total stages: \(snapshot?.allGroups.count ?? 0)
            Ordered stages: \(self.state.order.keys.count)
            Current logical stage: \(self.state.currentKey ?? "unknown")
            Pending activation: \(self.state.hasPendingActivation)
            Activation generation: \(self.state.generation)
            Snapshot age (ms): \(snapshotAge)
            Last snapshot result: \(self.lastSnapshotResult)
            Last activation result: \(self.lastActivationResult)
            """
            DispatchQueue.main.async { completion(summary) }
        }
    }

    private func readSnapshot(log: Bool = true) throws -> StageSnapshot {
        guard AXIsProcessTrusted() else {
            throw StageCycleError.accessibilityPermission
        }

        guard let windowManager = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == "com.apple.WindowManager"
                || $0.localizedName?.caseInsensitiveCompare("WindowManager") == .orderedSame
        }) else {
            throw StageCycleError.noWindowManager
        }

        let appElement = AXUIElementCreateApplication(windowManager.processIdentifier)
        let timeoutStatus = configureAXMessagingTimeout(appElement)
        guard timeoutStatus == .success else {
            StageCycleLog.write("could not set WindowManager AX timeout: \(timeoutStatus.rawValue)")
            throw StageCycleError.accessibilityTimeout("WindowManager")
        }
        var roots = copyAXValue(appElement, kAXWindowsAttribute as String) as? [AXUIElement] ?? []
        roots.append(contentsOf: axChildren(appElement))

        var sidebarGroups: [StageGroup] = []
        var visited = 0
        let discoveryDeadline = Date().addingTimeInterval(snapshotTimeBudget)
        var stack = roots.map { ($0, 0) }

        while let (element, depth) = stack.popLast(), visited < 2500 {
            guard Date() < discoveryDeadline else {
                StageCycleLog.write("snapshot discovery timed out after visiting \(visited) AX elements")
                throw StageCycleError.discoveryTimedOut(visited)
            }
            visited += 1
            let role = axString(element, kAXRoleAttribute as String) ?? ""

            if role == kAXButtonRole as String {
                for name in axAttributeNames(element) {
                    let attribute = name.lowercased()
                    guard attribute.contains("window"), attribute.contains("id") else { continue }
                    let ids = numericWindowIDs(copyAXValue(element, name))
                    guard !ids.isEmpty else { continue }
                    sidebarGroups.append(StageGroup(
                        windowIDs: ids,
                        sidebarFrame: axRect(element)
                    ))
                    break
                }
            }

            guard depth < 12 else { continue }
            stack.append(contentsOf: axChildren(element).map { ($0, depth + 1) })
        }

        var uniqueGroups: [String: StageGroup] = [:]
        for group in sidebarGroups {
            uniqueGroups[group.key] = group
        }

        let sidebar = uniqueGroups.values.sorted { lhs, rhs in
            let leftY = lhs.sidebarFrame?.minY ?? .greatestFiniteMagnitude
            let rightY = rhs.sidebarFrame?.minY ?? .greatestFiniteMagnitude
            if leftY != rightY { return leftY < rightY }
            return (lhs.sidebarFrame?.minX ?? 0) < (rhs.sidebarFrame?.minX ?? 0)
        }

        guard !sidebar.isEmpty else {
            if log {
                StageCycleLog.write("snapshot failed: no Stage Manager buttons found; AX nodes visited=\(visited)")
            }
            throw StageCycleError.noStageButtons
        }

        let allWindowRecords = readWindowRecords(onScreenOnly: false)
        let onScreenRecords = readWindowRecords(onScreenOnly: true)
        let sidebarIDs = Set(sidebar.flatMap(\.windowIDs))

        let currentIDs = onScreenRecords.values
            .filter { record in
                record.layer == 0
                    && !sidebarIDs.contains(record.id)
                    && isRegularApplication(record.pid)
            }
            .map(\.id)
            .sorted()

        guard !currentIDs.isEmpty else {
            if log {
                StageCycleLog.write("snapshot failed: no current-stage windows; sidebar groups=\(sidebar.count), sidebar window IDs=\(sidebarIDs.count)")
            }
            throw StageCycleError.noCurrentStage
        }

        if log {
            StageCycleLog.write("snapshot: sidebar groups=\(sidebar.count), current-stage windows=\(currentIDs.count), all windows=\(allWindowRecords.count)")
        }
        let current = StageGroup(windowIDs: currentIDs, sidebarFrame: nil)
        let allGroups = sidebar + [current]

        return StageSnapshot(
            sidebarGroups: sidebar,
            currentGroup: current,
            allGroups: allGroups,
            windowsByID: allWindowRecords
        )
    }

    private func isRegularApplication(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.activationPolicy == .regular
    }

    private func readWindowRecords(onScreenOnly: Bool) -> [CGWindowID: WindowRecord] {
        var options: CGWindowListOption = .excludeDesktopElements
        options.insert(onScreenOnly ? .optionOnScreenOnly : .optionAll)

        let rawWindows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        var result: [CGWindowID: WindowRecord] = [:]

        for item in rawWindows {
            guard
                let number = item[kCGWindowNumber as String] as? NSNumber,
                let pidNumber = item[kCGWindowOwnerPID as String] as? NSNumber
            else { continue }

            let id = number.uint32Value
            let pid = pidNumber.int32Value
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let title = item[kCGWindowName as String] as? String ?? ""
            let bounds = item[kCGWindowBounds as String] as? NSDictionary
            let frame = bounds.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) } ?? .zero

            result[id] = WindowRecord(id: id, pid: pid, title: title, frame: frame, layer: layer)
        }

        return result
    }

    private func activate(_ stage: StageGroup, using windows: [CGWindowID: WindowRecord]) throws {
        let activationDeadline = Date().addingTimeInterval(activationTimeBudget)
        let candidates = stage.windowIDs.compactMap { windows[$0] }
            .filter { $0.layer == 0 && isRegularApplication($0.pid) }
            .sorted {
                let leftArea = $0.frame.width * $0.frame.height
                let rightArea = $1.frame.width * $1.frame.height
                return leftArea > rightArea
            }

        var attempts: [String] = []

        for candidate in candidates {
            guard Date() < activationDeadline else {
                attempts.append("activation time budget exceeded after \(activationTimeBudget)s")
                break
            }

            guard let application = NSRunningApplication(processIdentifier: candidate.pid) else {
                attempts.append("window=\(candidate.id):application-not-running")
                continue
            }

            let appElement = AXUIElementCreateApplication(candidate.pid)
            let appTimeoutStatus = configureAXMessagingTimeout(appElement)
            guard appTimeoutStatus == .success else {
                attempts.append("window=\(candidate.id):could-not-set-application-AX-timeout-\(appTimeoutStatus.rawValue)")
                continue
            }
            let appWindows = copyAXValue(appElement, kAXWindowsAttribute as String) as? [AXUIElement] ?? []

            guard let targetWindow = accessibilityWindow(
                matching: candidate,
                in: appWindows,
                before: activationDeadline
            ) else {
                attempts.append("window=\(candidate.id):no-exact-AX-window-match")
                continue
            }

            let matchMethod = cgWindowID(for: targetWindow) == candidate.id
                ? "window-id"
                : "title-and-frame-fallback"

            // Bound requests to both remote Accessibility objects so an
            // unresponsive application cannot hold the activation queue for
            // the system default messaging timeout.
            let targetTimeoutStatus = configureAXMessagingTimeout(targetWindow)
            guard targetTimeoutStatus == .success else {
                attempts.append("window=\(candidate.id):could-not-set-window-AX-timeout-\(targetTimeoutStatus.rawValue)")
                continue
            }

            // This is the working macOS 27 activation path: raise a real window
            // belonging to the destination stage. Do not wait for the animation
            // or repeatedly rescan the WindowManager tree on the hotkey path.
            let appActivated = application.activate(options: [])
            let mainStatus = AXUIElementSetAttributeValue(
                appElement,
                kAXMainWindowAttribute as CFString,
                targetWindow
            )
            let focusedStatus = AXUIElementSetAttributeValue(
                appElement,
                kAXFocusedWindowAttribute as CFString,
                targetWindow
            )
            let raiseStatus = AXUIElementPerformAction(
                targetWindow,
                kAXRaiseAction as CFString
            )

            let detail = "window=\(candidate.id),pid=\(candidate.pid),match=\(matchMethod),activate=\(appActivated),appTimeout=\(appTimeoutStatus.rawValue),windowTimeout=\(targetTimeoutStatus.rawValue),main=\(mainStatus.rawValue),focused=\(focusedStatus.rawValue),raise=\(raiseStatus.rawValue)"
            StageCycleLog.write("activation attempt: \(detail)")

            if mainStatus == .success || focusedStatus == .success || raiseStatus == .success {
                return
            }

            attempts.append(detail)
        }

        let details = attempts.isEmpty
            ? "No accessible application window was found in the target group."
            : attempts.joined(separator: "; ")
        throw StageCycleError.activationUnconfirmed(details)
    }

    private func accessibilityWindow(
        matching candidate: WindowRecord,
        in windows: [AXUIElement],
        before deadline: Date
    ) -> AXUIElement? {
        // Prefer exact identity. AXWindowsIDs contains CGWindowIDs, and this
        // private bridge maps each app's AX window to the matching ID.
        for window in windows {
            guard Date() < deadline else { return nil }
            if cgWindowID(for: window) == candidate.id {
                return window
            }
        }

        // Compatibility fallback for systems where the private bridge is absent.
        // Require a plausible geometry match and, when available, an exact title.
        var matches: [(element: AXUIElement, distance: CGFloat)] = []
        for window in windows {
            guard Date() < deadline else { return nil }
            let title = axString(window, kAXTitleAttribute as String) ?? ""
            if !candidate.title.isEmpty && title != candidate.title {
                continue
            }
            guard let frame = axRect(window) else { continue }
            let distance = abs(frame.minX - candidate.frame.minX)
                + abs(frame.minY - candidate.frame.minY)
                + abs(frame.width - candidate.frame.width)
                + abs(frame.height - candidate.frame.height)
            matches.append((window, distance))
        }

        matches.sort { $0.distance < $1.distance }
        guard let best = matches.first, best.distance < 160 else { return nil }
        if matches.count > 1, abs(matches[1].distance - best.distance) < 1 {
            StageCycleLog.write("ambiguous title/frame match for window=\(candidate.id); refusing to guess")
            return nil
        }
        return best.element
    }

}
