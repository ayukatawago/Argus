import Foundation

/// The agent tabs open for one worktree: which agents have a tab, and which one is active. Never
/// empty — closing the last tab is refused, mirroring `TerminalTabsStore.close`'s
/// `windows.count > 1` guard (agent tabs aren't a tmux mirror, but the same "there must always be
/// something to show" rule applies). `open` is kept in the caller-supplied `order` (normally
/// `ArgusConfig.availableAgents`), not insertion order, so chip order stays put across a
/// close/reopen. An agent missing from `order` sorts after every listed one.
public struct AgentTabs: Equatable, Sendable {
    public private(set) var open: [AgentSelection]
    public private(set) var active: AgentSelection

    public init(defaultAgent: AgentSelection) {
        open = [defaultAgent]
        active = defaultAgent
    }

    /// The agents without a tab, in `order` — what the `+` button would offer.
    public func closed(in order: [AgentSelection] = AgentSelection.builtIns) -> [AgentSelection] {
        order.filter { !open.contains($0) }
    }

    /// Opens (and activates) `agent`. Returns `false` when it was already open (still activates).
    @discardableResult
    public mutating func open(_ agent: AgentSelection, order: [AgentSelection] = AgentSelection.builtIns) -> Bool {
        let wasOpen = open.contains(agent)
        if !wasOpen {
            let rank = { (item: AgentSelection) in order.firstIndex(of: item) ?? Int.max }
            let combined = open + [agent]
            open = combined.enumerated()
                .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
                .map(\.element)
        }
        active = agent
        return !wasOpen
    }

    /// Closes `agent`, moving `active` to the survivor. Returns `nil` (and changes nothing) when
    /// `agent` is the last open tab.
    @discardableResult
    public mutating func close(_ agent: AgentSelection) -> AgentSelection? {
        guard open.count > 1, let index = open.firstIndex(of: agent) else { return nil }
        open.remove(at: index)
        guard let survivor = open.first else { return nil }
        if active == agent { active = survivor }
        return survivor
    }

    /// Drops every tab whose agent isn't in `available` (a custom agent that was deleted). If that
    /// would leave no tab, `fallback` is opened instead so the set is never empty. Returns the agents
    /// that were removed so the caller can kill their sessions.
    @discardableResult
    public mutating func prune(keeping available: [AgentSelection], fallback: AgentSelection) -> [AgentSelection] {
        let removed = open.filter { !available.contains($0) }
        guard !removed.isEmpty else { return [] }
        open.removeAll { removed.contains($0) }
        if open.isEmpty { open = [fallback] }
        if !open.contains(active) { active = open[0] }
        return removed
    }

    /// Returns `false` when `agent` isn't open or is already active.
    @discardableResult
    public mutating func activate(_ agent: AgentSelection) -> Bool {
        guard open.contains(agent), active != agent else { return false }
        active = agent
        return true
    }

    /// Wrapping relative activation, for leader `]` / `[` on the agent pane.
    @discardableResult
    public mutating func activateRelative(_ delta: Int) -> Bool {
        guard open.count > 1, let currentIndex = open.firstIndex(of: active) else { return false }
        let count = open.count
        let nextIndex = ((currentIndex + delta) % count + count) % count
        return activate(open[nextIndex])
    }
}
