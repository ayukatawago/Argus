import Foundation

/// The terminal role a pane serves within a worktree.
public enum PaneRole: Hashable, Sendable {
    case shell
    case agentPane(AgentSelection)

    public static let claude = PaneRole.agentPane(.claude)
    public static let codex = PaneRole.agentPane(.codex)

    /// The tmux session type used by `TmuxSessionName.make(type:path:)` — the one definition every
    /// session-naming call site should route through, instead of repeating literals. Claude and
    /// Codex keep their original "a"/"x" so existing sessions survive an upgrade; a custom agent is
    /// `c-<id>`, which can't collide with those or the nvim popup's "n".
    public var tmuxSessionType: String {
        switch self {
        case .shell: "s"

        case .agentPane(let agent):
            switch agent {
            case .claude: "a"
            case .codex: "x"
            default: "c-\(agent.rawValue)"
            }
        }
    }

    /// The agent this role hosts, or `nil` for `.shell`.
    public var agent: AgentSelection? {
        if case .agentPane(let agent) = self { return agent }
        return nil
    }
}

extension AgentSelection {
    /// The pane role this agent selection is rendered into.
    public var paneRole: PaneRole { .agentPane(self) }
}
