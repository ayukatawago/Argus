import Foundation

/// The PRs the user has snoozed from the sidebar's PR monitor. Hiding is a UI preference, not an
/// approval/categorization concern, so it's kept separate from `PRCategorizer`'s buckets and
/// applied on top of them via `split`. A hidden PR remembers its activity signature at hide time and
/// reappears once `reconcile` sees its activity signature change (new commits, comments, reviews).
public struct PRHiddenList: Equatable, Sendable {
    /// PR id → activity signature when hidden; `nil` or a legacy `updated_at` value means no
    /// baseline is known yet and is filled in by the next `reconcile`.
    public private(set) var entries: [Int: String?]

    public var ids: Set<Int> { Set(entries.keys) }

    public init(entries: [Int: String?] = [:]) {
        self.entries = entries
    }

    /// Hides `id`, remembering `updatedAt`. Returns whether it was newly hidden, so callers only
    /// persist/republish on an actual change.
    @discardableResult
    public mutating func hide(_ id: Int, updatedAt: String?) -> Bool {
        guard !entries.keys.contains(id) else { return false }
        entries[id] = .some(updatedAt)
        return true
    }

    /// Reveals every id in `revealed`. Returns whether anything was actually hidden beforehand.
    @discardableResult
    public mutating func reveal(_ revealed: Set<Int>) -> Bool {
        let before = entries.count
        for id in revealed { entries.removeValue(forKey: id) }
        return entries.count != before
    }

    /// Reconciles against a successful fetch's `current` id → activity signature. Drops any hidden
    /// id no longer present (merged/closed, or the user was unassigned) so the set can't grow
    /// forever, and any whose signature changed since it was hidden (new commits/comments/reviews,
    /// so it should reappear). A missing baseline, or a legacy non-signature one (`updated_at`),
    /// adopts the current signature instead; a `nil` current (detail requests failed) changes
    /// nothing. Returns whether anything changed.
    @discardableResult
    public mutating func reconcile(current: [Int: String?]) -> Bool {
        let before = entries
        for (id, snapshot) in before {
            guard let currentValue = current[id] else {
                entries.removeValue(forKey: id)
                continue
            }
            guard let new = currentValue, PRActivitySignature.isSignature(new) else { continue }
            if let old = snapshot, PRActivitySignature.isSignature(old) {
                if old != new { entries.removeValue(forKey: id) }
            } else {
                entries[id] = .some(new)
            }
        }
        return entries != before
    }

    /// Order-preserving partition of `prs` into those not in `ids` and those in `ids`.
    public func split<PR: Identifiable>(_ prs: [PR]) -> (visible: [PR], hidden: [PR]) where PR.ID == Int {
        var visible: [PR] = []
        var hidden: [PR] = []
        for pullRequest in prs {
            if ids.contains(pullRequest.id) {
                hidden.append(pullRequest)
            } else {
                visible.append(pullRequest)
            }
        }
        return (visible, hidden)
    }
}
