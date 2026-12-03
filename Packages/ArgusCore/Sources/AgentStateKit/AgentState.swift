import Foundation

public enum AgentState: Equatable, Sendable {
    case idle
    case running
    case waitingForApproval
    case done

    /// Higher wins when one worktree-level indicator has to stand in for several agents — see
    /// `WorktreeAgentState.aggregate`. waitingForApproval is blocking the user, done is awaiting a
    /// reply, running is merely informational.
    public var displayPriority: Int {
        switch self {
        case .idle: 0
        case .running: 1
        case .done: 2
        case .waitingForApproval: 3
        }
    }

    /// Maps a `HookPayload.state` string. Any unrecognized value (including the literal "idle")
    /// maps to `.idle`.
    public init(hookState raw: String) {
        switch raw {
        case "running": self = .running
        case "waitingForApproval": self = .waitingForApproval
        case "done": self = .done
        default: self = .idle
        }
    }
}

/// Identifies an agent whose state is tracked: Claude Code, Codex, or a user-defined custom agent
/// (by its config id — the same string `ArgusConfigKit.AgentSelection` carries; the two modules
/// can't import each other, so `App/` maps between them).
public struct AgentType: Equatable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let claude = AgentType(rawValue: "claude")
    public static let codex = AgentType(rawValue: "codex")
    /// `WorktreeAgentState.aggregate`'s tie-break order for the built-ins (custom agents follow,
    /// by id) — do not reorder.
    public static let builtIns: [AgentType] = [.claude, .codex]

    public var isBuiltIn: Bool { Self.builtIns.contains(self) }

    /// Maps a `HookPayload.agent` string. `nil` for a producer that isn't an agent pane (the fish
    /// shell hooks tag their events `"shell"`) or an identifier that isn't shaped like an agent id —
    /// callers should drop the payload rather than attribute it to a guessed agent. A missing field
    /// maps to `.claude`: the only producer that ever omitted it was Argus's own hook script before
    /// the `agent` field existed. Any other well-formed id is a custom agent (the display watcher
    /// tags its payloads with the agent's config id).
    public init?(hookAgent raw: String?) {
        guard let raw else {
            self = .claude
            return
        }
        guard raw != "shell", Self.isWellFormed(raw) else { return nil }
        self.init(rawValue: raw)
    }

    private static func isWellFormed(_ raw: String) -> Bool {
        guard (1...24).contains(raw.utf8.count), raw.unicodeScalars.first != "-" else { return false }
        return raw.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }
}

/// Identifies one agent's state within one worktree.
public struct AgentKey: Hashable, Sendable {
    public let worktreePath: String
    public let agent: AgentType

    public init(worktreePath: String, agent: AgentType) {
        self.worktreePath = worktreePath
        self.agent = agent
    }
}

public struct HookPayload: Decodable, Sendable {
    public let worktreePath: String
    public let state: String
    public let agent: String?

    public init(worktreePath: String, state: String, agent: String?) {
        self.worktreePath = worktreePath
        self.state = state
        self.agent = agent
    }
}
