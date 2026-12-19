/// Direction for moving through the circular Stage Manager sequence.
public enum StageDirection: Equatable, Sendable {
    case next
    case previous
}

/// Stable, testable ordering of Stage Manager groups.
///
/// Stage Manager omits the active group from its sidebar. This type preserves a
/// single circular order while the active group moves in and out of that list.
public struct StageOrder: Equatable, Sendable {
    public private(set) var keys: [String]

    public init(savedKeys: [String] = []) {
        keys = Self.unique(savedKeys)
    }

    /// Reconcile stored identities with the current sidebar and active group.
    /// Returns old-to-new keys for groups whose window membership changed.
    @discardableResult
    public mutating func reconcile(sidebarKeys: [String], currentKey: String) -> [String: String] {
        let discovered = Self.unique(sidebarKeys + [currentKey])
        var unmatched = Set(discovered)
        var remapped: [String: String] = [:]
        var nextOrder: [String] = []

        if keys.isEmpty {
            nextOrder = discovered
        } else {
            for oldKey in keys where unmatched.contains(oldKey) {
                remapped[oldKey] = oldKey
                unmatched.remove(oldKey)
            }

            for oldKey in keys where remapped[oldKey] == nil {
                guard let match = Self.bestOverlapMatch(for: oldKey, among: Array(unmatched)) else {
                    continue
                }
                unmatched.remove(match)
                remapped[oldKey] = match
            }

            nextOrder = keys.compactMap { remapped[$0] }
            for key in discovered where unmatched.remove(key) != nil {
                nextOrder.append(key)
            }
        }

        keys = Self.unique(nextOrder)
        return remapped
    }

    /// Return the adjacent key without changing the sequence itself.
    public func targetKey(from currentKey: String, direction: StageDirection) -> String? {
        guard let index = keys.firstIndex(of: currentKey) else { return nil }
        guard keys.count > 1 else { return currentKey }
        let targetIndex: Int
        switch direction {
        case .next:
            targetIndex = (index + 1) % keys.count
        case .previous:
            targetIndex = (index - 1 + keys.count) % keys.count
        }
        return keys[targetIndex]
    }

    /// Resolve an existing key to a live key, preferring exact identity.
    public func resolveKey(for key: String, among liveKeys: [String]) -> String {
        if liveKeys.contains(key) { return key }
        return Self.bestOverlapMatch(for: key, among: liveKeys) ?? key
    }

    public mutating func reset() {
        keys.removeAll(keepingCapacity: false)
    }

    /// Canonical identity used by the app and by tests.
    public static func key(forWindowIDs windowIDs: [UInt32]) -> String {
        Array(Set(windowIDs)).sorted().map(String.init).joined(separator: ",")
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func bestOverlapMatch(for oldKey: String, among candidateKeys: [String]) -> String? {
        let oldIDs = Set(oldKey.split(separator: ",").compactMap { UInt32($0) })
        guard !oldIDs.isEmpty else { return nil }

        let ranked = candidateKeys.compactMap { key -> (key: String, overlap: Int, similarity: Double)? in
            let newIDs = Set(key.split(separator: ",").compactMap { UInt32($0) })
            let overlap = oldIDs.intersection(newIDs).count
            guard overlap > 0 else { return nil }
            let union = oldIDs.union(newIDs).count
            let similarity = union == 0 ? 0 : Double(overlap) / Double(union)
            return (key, overlap, similarity)
        }.sorted {
            if $0.overlap != $1.overlap { return $0.overlap > $1.overlap }
            return $0.similarity > $1.similarity
        }

        guard let best = ranked.first else { return nil }
        if let second = ranked.dropFirst().first,
           best.overlap == second.overlap,
           abs(best.similarity - second.similarity) < 0.000_001 {
            // A tie is not a reliable identity. Leave the old stage unmatched
            // rather than letting dictionary/set iteration choose arbitrarily.
            return nil
        }
        return best.key
    }
}
