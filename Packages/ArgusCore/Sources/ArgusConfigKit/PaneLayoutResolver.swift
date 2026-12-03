import Foundation

/// Pure layout-selection rules: which pane roles a worktree's open agent tabs need registered,
/// which one is visible right now, and their left-to-right/top-to-bottom order. Moved out of
/// PanePool so it can be tested without spinning up terminal panes.
///
/// `requiredRoles` no longer takes a `WindowLayout`: both remaining layouts
/// show the shell pane plus one agent view, so which roles exist is purely a function of the
/// worktree's open agent tabs, not of which layout is selected.
public enum PaneLayoutResolver {
    /// Every role that must stay registered for a worktree — every *open* agent tab, visible or
    /// not (a hidden tab keeps its agent running, like a background tmux window), plus the shell.
    public static func requiredRoles(tabs: AgentTabs) -> [PaneRole] {
        [.shell] + tabs.open.map(\.paneRole)
    }

    /// The agent pane the agent view renders right now: always just the active tab.
    public static func activeAgentRole(tabs: AgentTabs) -> PaneRole {
        tabs.active.paneRole
    }

    /// Left-to-right (then top-to-bottom) pane order used for directional focus. Only the *visible*
    /// agent pane participates — a hidden tab is reached with the tab bindings, not directional focus.
    public static func orderedRoles(layout: WindowLayout, tabs: AgentTabs) -> [PaneRole] {
        let agents = [activeAgentRole(tabs: tabs)]
        switch layout {
        case .terminalAgent: return [.shell] + agents
        case .agentsOverTerminal: return agents + [.shell]
        }
    }
}
