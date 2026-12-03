import AgentStateKit
import ArgusConfigKit
import SwiftUI

/// The agent view: a tab bar over the worktree's open agent tabs (Claude, Codex, and any custom
/// agents), above the active tab's pane — see `PaneLayoutResolver.activeAgentRole`.
struct AgentPaneView: View {
    @ObservedObject var agentTabs: AgentTabsStore
    @ObservedObject var agentBus: AgentStateBus
    var pool: PanePool
    var worktreePath: String
    /// Called after a tab action changes which agent is active, with the pane role that should
    /// receive focus.
    var onActivated: (PaneRole) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            AgentTabBarView(
                store: agentTabs, agentBus: agentBus, worktreePath: worktreePath, onActivate: onActivated)
            let role = PaneLayoutResolver.activeAgentRole(tabs: agentTabs.tabs)
            ActiveAgentHostView(
                host: pool.host(for: role),
                state: role.agent.map { agentBus.state(for: worktreePath, agent: $0.agentType) } ?? .idle
            )
            // `.id(role)` is required, not cosmetic: this is the only view in its slot, so without a
            // role-keyed identity switching tabs would leave `TerminalHostView` stuck on whichever
            // host was mounted first — see its doc comment.
            .id(role)
        }
    }
}

/// Observes the active agent's host (so its focus border updates) — split out because
/// `AgentPaneView` picks a different host per active tab, and `@ObservedObject` needs a stable
/// property to hang on.
private struct ActiveAgentHostView: View {
    @ObservedObject var host: TerminalHost
    var state: AgentState

    var body: some View {
        TerminalHostView(host: host)
            .focusBorder(isFocused: host.hasFocus)
            .agentStateBorder(state)
    }
}
