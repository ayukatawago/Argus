import AgentStateKit
import ArgusConfigKit
import Foundation

/// Per-worktree agent tab state. Unlike
/// `TerminalTabsStore`, this is *not* a mirror over tmux — tmux has no notion of "which agent tabs
/// are open"; this store is the source of truth, and `PanePool` role registration is its
/// projection. Nothing here is persisted: every launch starts each worktree with
/// only its default agent's tab open (seeded from `config.agent`, or the worktree's repo's
/// `projectAgents` override if it has one, at the moment a worktree is first selected).
@MainActor
final class AgentTabsStore: ObservableObject {
    @Published private(set) var byWorktree: [String: AgentTabs] = [:]
    // Published (not just stored) so switching to an already-seeded worktree — which leaves
    // `byWorktree` untouched — still republishes; views key their agent-state lookups on this path.
    @Published private(set) var worktreeID: String?
    @Published private(set) var worktreePath: String?
    private weak var pool: PanePool?
    private weak var agentBus: AgentStateBus?

    /// `PanePool` and `AgentStateBus` are both `AppShellView` `@StateObject`s constructed
    /// independently of this store; wired together once, in `onAppear`.
    func attach(pool: PanePool, agentBus: AgentStateBus) {
        self.pool = pool
        self.agentBus = agentBus
    }

    /// The selected worktree's tabs, or a claude-only default when nothing is selected yet.
    var tabs: AgentTabs {
        guard let worktreeID else { return AgentTabs(defaultAgent: .claude) }
        return tabs(for: worktreeID)
    }

    func tabs(for id: String) -> AgentTabs {
        byWorktree[id] ?? AgentTabs(defaultAgent: .claude)
    }

    /// Switches to a different worktree (or none), seeding its tab set from `defaultAgent` the
    /// first time it's seen. An already-seeded worktree keeps whatever tabs it has — switching
    /// `config.agent` in Settings, or a project's `projectAgents` override, has no retroactive
    /// effect on worktrees already open.
    func setWorktree(id: String?, path: String?, defaultAgent: AgentSelection) {
        worktreeID = id
        worktreePath = path
        guard let id else { return }
        seed(id: id, defaultAgent: defaultAgent)
    }

    /// Seeds `id`'s tab set from `defaultAgent` if it hasn't been seen yet, without touching which
    /// worktree is currently selected. Used to restore background (non-selected) worktrees that
    /// were open when the app last quit.
    func seed(id: String, defaultAgent: AgentSelection) {
        guard byWorktree[id] == nil else { return }
        byWorktree[id] = AgentTabs(defaultAgent: defaultAgent)
    }

    /// Forgets a released worktree's open tabs — release means "forget", so reselecting it later
    /// re-seeds from the current default agent rather than silently respawning whatever was open.
    func release(id: String) {
        byWorktree.removeValue(forKey: id)
    }

    // MARK: - Actions

    @discardableResult
    func select(_ agent: AgentSelection) -> Bool {
        guard let id = worktreeID else { return false }
        var current = tabs(for: id)
        guard current.activate(agent) else { return false }
        byWorktree[id] = current
        return true
    }

    @discardableResult
    func selectRelative(_ delta: Int) -> Bool {
        guard let id = worktreeID else { return false }
        var current = tabs(for: id)
        guard current.activateRelative(delta) else { return false }
        byWorktree[id] = current
        return true
    }

    @discardableResult
    func openTab(_ agent: AgentSelection) -> Bool {
        guard let id = worktreeID, let path = worktreePath else { return false }
        var current = tabs(for: id)
        let opened = current.open(agent, order: ArgusConfigStore.shared.config.availableAgents)
        byWorktree[id] = current
        if opened { pool?.openRole(id: id, workingDirectory: path, role: agent.paneRole) }
        return opened
    }

    /// The agents the selected worktree has no tab for, in config order — what the `+` chip offers.
    var closedAgents: [AgentSelection] {
        tabs.closed(in: ArgusConfigStore.shared.config.availableAgents)
    }

    /// Opens the first agent that doesn't have a tab yet — leader `t` on the agent pane. No-op when
    /// every available agent already has one; the tab bar's `+` menu is how to pick a specific one.
    @discardableResult
    func openClosedTab() -> Bool {
        guard let closed = closedAgents.first else { return false }
        return openTab(closed)
    }

    /// Drops tabs for agents that no longer exist (a custom agent deleted in Settings) in every
    /// worktree: kills their tmux sessions and state, and opens `fallback` in a worktree that would
    /// otherwise be left with no tab. `pathForID` maps a worktree id to its path (needed for the
    /// tmux session name and the state bus), `nil` for a worktree that has gone away.
    func pruneUnavailableAgents(
        available: [AgentSelection], fallback: AgentSelection, pathForID: (String) -> String?
    ) {
        for (id, var current) in byWorktree {
            let before = current.open
            let removed = current.prune(keeping: available, fallback: fallback)
            guard !removed.isEmpty else { continue }
            byWorktree[id] = current
            guard let path = pathForID(id) else { continue }
            for agent in removed {
                agentBus?.reset(for: path, agent: agent.agentType)
                Task { [pool] in
                    await pool?.closeRole(id: id, workingDirectory: path, role: agent.paneRole)
                }
            }
            for agent in current.open where !before.contains(agent) {
                pool?.openRole(id: id, workingDirectory: path, role: agent.paneRole)
            }
        }
    }

    /// Closes `agent`'s tab: kills its tmux session and unregisters its role. Refused (a no-op
    /// `Task`) when `agent` is the last open tab.
    @discardableResult
    func closeTab(_ agent: AgentSelection) -> Task<Void, Never> {
        guard let id = worktreeID, let path = worktreePath else { return Task {} }
        var current = tabs(for: id)
        guard current.close(agent) != nil else { return Task {} }
        byWorktree[id] = current
        agentBus?.reset(for: path, agent: agent.agentType)
        return Task { [pool] in
            await pool?.closeRole(id: id, workingDirectory: path, role: agent.paneRole)
        }
    }
}
