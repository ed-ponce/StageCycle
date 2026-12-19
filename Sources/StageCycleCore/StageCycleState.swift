/// A stage activation requested by the user.
public struct StageCycleIntent: Equatable, Sendable {
    public let targetKey: String
    public let generation: Int

    public init(targetKey: String, generation: Int) {
        self.targetKey = targetKey
        self.generation = generation
    }
}

/// Coordinates the logical cursor with asynchronous Stage Manager observations.
///
/// A requested stage remains the logical current stage while activation is
/// pending. Observations that began before or during that request must not move
/// the cursor backwards. Once activation is confirmed, or definitively fails,
/// the caller settles the generation against the stage actually observed.
public struct StageCycleState: Equatable, Sendable {
    public private(set) var order: StageOrder
    public private(set) var currentKey: String?
    public private(set) var generation: Int
    public private(set) var revision: Int
    public private(set) var pendingGeneration: Int?

    public init(savedKeys: [String] = [], currentKey: String? = nil) {
        order = StageOrder(savedKeys: savedKeys)
        self.currentKey = currentKey
        generation = 0
        revision = 0
        pendingGeneration = nil
    }

    public var hasPendingActivation: Bool {
        pendingGeneration == generation
    }

    /// Merge a current observation into the order. An observation that began
    /// before any intervening state change is discarded entirely: even though
    /// its cursor must not win, its sidebar membership could otherwise remove
    /// the stage that is currently active or pending.
    @discardableResult
    public mutating func reconcile(
        sidebarKeys: [String],
        actualCurrentKey: String,
        observationRevision: Int
    ) -> [String: String] {
        guard revision == observationRevision else { return [:] }

        let priorKeys = order.keys
        let priorCurrentKey = currentKey
        let remapped = order.reconcile(
            sidebarKeys: sidebarKeys,
            currentKey: actualCurrentKey
        )
        let actualKey = order.resolveKey(for: actualCurrentKey, among: order.keys)

        if pendingGeneration == generation {
            if let priorCurrentKey {
                let preservedKey = remapped[priorCurrentKey]
                    ?? order.resolveKey(for: priorCurrentKey, among: order.keys)
                currentKey = order.keys.contains(preservedKey) ? preservedKey : actualKey
            } else {
                currentKey = actualKey
            }
        } else {
            currentKey = actualKey
        }

        if priorKeys != order.keys || priorCurrentKey != currentKey {
            revision += 1
        }
        return remapped
    }

    /// Advance the logical cursor immediately and mark the activation pending.
    public mutating func request(_ direction: StageDirection) -> StageCycleIntent? {
        guard
            let currentKey,
            let targetKey = order.targetKey(from: currentKey, direction: direction),
            targetKey != currentKey
        else {
            return nil
        }

        generation += 1
        revision += 1
        pendingGeneration = generation
        self.currentKey = targetKey
        return StageCycleIntent(targetKey: targetKey, generation: generation)
    }

    /// Commit the observed stage only if no newer shortcut request has arrived.
    @discardableResult
    public mutating func confirm(
        actualCurrentKey: String,
        ifCurrentGeneration expectedGeneration: Int
    ) -> Bool {
        settle(actualCurrentKey: actualCurrentKey, expectedGeneration: expectedGeneration)
    }

    /// Roll back a failed activation to the stage macOS actually displays.
    @discardableResult
    public mutating func resynchronize(
        actualCurrentKey: String,
        ifCurrentGeneration expectedGeneration: Int
    ) -> Bool {
        settle(actualCurrentKey: actualCurrentKey, expectedGeneration: expectedGeneration)
    }

    /// Clear an unresolvable pending request. The next successful observation
    /// will establish the cursor from the actual active stage.
    @discardableResult
    public mutating func abandonPendingActivation(
        ifCurrentGeneration expectedGeneration: Int
    ) -> Bool {
        guard generation == expectedGeneration, pendingGeneration == expectedGeneration else { return false }
        pendingGeneration = nil
        currentKey = nil
        revision += 1
        return true
    }

    /// Invalidate in-flight callbacks and clear the stored ordering.
    public mutating func reset() {
        order.reset()
        currentKey = nil
        generation += 1
        revision += 1
        pendingGeneration = nil
    }

    private mutating func settle(
        actualCurrentKey: String,
        expectedGeneration: Int
    ) -> Bool {
        guard generation == expectedGeneration, pendingGeneration == expectedGeneration else { return false }

        let resolvedKey = order.resolveKey(for: actualCurrentKey, among: order.keys)
        guard order.keys.contains(resolvedKey) else { return false }

        currentKey = resolvedKey
        pendingGeneration = nil
        revision += 1
        return true
    }
}
