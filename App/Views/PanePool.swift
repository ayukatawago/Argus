import AgentStateKit
import ArgusConfigKit
import ArgusSupport
import Combine
import SwiftUI

@MainActor
final class PanePool: ObservableObject {
    let shellHost = TerminalHost(frame: .zero)
    /// One host per agent, created the first time that agent's role is registered or looked up.
    /// Not `@Published`: hosts are only ever added, and views observe the host they render.
    private var agentHosts: [AgentSelection: TerminalHost] = [:]
    private var focusSubscriptions: [AgentSelection: AnyCancellable] = [:]
    private var panes: [String: WorktreePane] = [:]
    /// Bumped whenever a role is (re)registered, so an in-flight `closeRole` can tell that the tab
    /// was reopened while it was awaiting `kill-session` — see `closeRole`.
    private var roleGenerations = GenerationCounter<String>()
    @Published private(set) var activeIDs: Set<String> = []
    /// The agent whose terminal most recently took keyboard focus, so `focusedRole` can follow a
    /// click straight into an agent pane (see `onReceiveFocusSync`).
    @Published private(set) var focusedAgent: AgentSelection?

    func host(for role: PaneRole) -> TerminalHost {
        guard let agent = role.agent else { return shellHost }
        if let existing = agentHosts[agent] { return existing }
        let host = TerminalHost(frame: .zero)
        agentHosts[agent] = host
        focusSubscriptions[agent] = host.$hasFocus.sink { [weak self] focused in
            if focused { self?.focusedAgent = agent }
        }
        return host
    }

    /// Registers `roles` for `id`, building the worktree's pane (and its shell tmux session) on
    /// first use. `roles` is the caller's required-role set — see `PaneLayoutResolver.requiredRoles`
    /// and `AgentTabsStore` — so `PanePool` itself has no notion of layout or open agent tabs.
    func getOrCreate(id: String, workingDirectory: String, roles: [PaneRole]) {
        if panes[id] == nil {
            try? WorktreeHookManager.install(worktreePath: workingDirectory)
            let pane = WorktreePane(workingDirectory: workingDirectory)
            panes[id] = pane
            activeIDs.insert(id)
        }
        guard let pane = panes[id] else { return }
        for role in roles {
            roleGenerations.bump(Self.roleKey(id: id, role: role))
            host(for: role).register(id: id, terminal: pane.view(for: role))
        }
    }

    /// Registers a single additional role for an already-created worktree — the agent-tab
    /// analogue of opening a new tmux window. Idempotent.
    func openRole(id: String, workingDirectory: String, role: PaneRole) {
        getOrCreate(id: id, workingDirectory: workingDirectory, roles: [role])
    }

    private var allHosts: [TerminalHost] { [shellHost] + agentHosts.values }

    func activate(id: String?) {
        for host in allHosts { host.activate(id: id) }
    }

    func release(id: String) {
        guard panes[id] != nil else { return }
        panes.removeValue(forKey: id)
        for host in allHosts { host.unregister(id: id) }
        activeIDs.remove(id)
    }

    /// The agent-tab analogue of tmux `kill-window`: kills the role's tmux session, then unmounts
    /// the surface and drops the pane's cached view so a later reopen builds a fresh one against a
    /// fresh session rather than re-attaching to the old one. `role` must not be `.shell` — the
    /// shell pane is never closed this way.
    ///
    /// Killing the session before releasing the view (not after) matters: releasing the view's
    /// last strong reference synchronously tears down its native surface on the main thread, which
    /// blocks joining that surface's IO threads. If the tmux client is still alive in that surface's
    /// pty at that moment, that join can hang indefinitely (observed live as an 80s+ app freeze) —
    /// killing the session first lets the pty's child process exit and its IO threads unblock
    /// before teardown ever has to wait on them.
    func closeRole(id: String, workingDirectory: String, role: PaneRole) async {
        guard role != .shell else { return }
        let session = WorktreePane.sessionName(for: role, path: workingDirectory)
        let key = Self.roleKey(id: id, role: role)
        let token = roleGenerations.current(key)
        await Tmux.run(TmuxCommand.killSession(session))
        host(for: role).unregister(id: id)
        panes[id]?.discardView(for: role)
        // The tab was reopened while `kill-session` was in flight: that registration attached to the
        // session being killed and was just unregistered above. Re-register against a fresh view
        // (the old session is gone now, so this starts a new one) rather than leaving the reopened
        // tab blank.
        if !roleGenerations.isUnchanged(key, since: token), let pane = panes[id] {
            roleGenerations.bump(key)
            host(for: role).register(id: id, terminal: pane.view(for: role))
        }
    }

    private static func roleKey(id: String, role: PaneRole) -> String { "\(id)|\(role.tmuxSessionType)" }

    /// Kills every currently-open agent role's tmux session, then rebuilds the worktree's pane
    /// with `roles` registered again. The shell session is untouched. Answers "reload with both
    /// tabs open" uniformly: whatever is open is killed and comes back — the open/active tab
    /// state itself lives in `AgentTabsStore`, which `release`/`getOrCreate` never touch.
    func reloadAgentPanes(id: String, workingDirectory: String, roles: [PaneRole]) async {
        for role in roles where role != .shell {
            let session = WorktreePane.sessionName(for: role, path: workingDirectory)
            await Tmux.run(TmuxCommand.killSession(session))
        }
        release(id: id)
        getOrCreate(id: id, workingDirectory: workingDirectory, roles: roles)
        activate(id: id)
    }
}
