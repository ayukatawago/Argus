import Foundation

/// Which CLI agent to invoke for a headless run (diff review, page translation), and how to invoke it.
public struct HeadlessAgent: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case claude
        case codex

        public var displayName: String {
            switch self {
            case .claude: "Claude Code"
            case .codex: "Codex"
            }
        }
    }

    public let kind: Kind
    /// Path to the CLI executable. When `nil`, the bare command name is used and resolved via the
    /// login shell's `PATH` (matches how popup terminals resolve user-installed tools elsewhere).
    public var executablePath: String?
    /// Extra environment variables merged over the current process environment.
    public var environmentOverrides: [String: String]
    /// Model to run (`--model` for Claude, `-m` for Codex). `nil` leaves the CLI's own default.
    public var model: String?
    /// Lets Codex run outside a git repository (`--skip-git-repo-check`). Ignored for Claude.
    public var skipGitRepoCheck: Bool

    public init(
        kind: Kind, executablePath: String? = nil, environmentOverrides: [String: String] = [:],
        model: String? = nil, skipGitRepoCheck: Bool = false
    ) {
        self.kind = kind
        self.executablePath = executablePath
        self.environmentOverrides = environmentOverrides
        self.model = model
        self.skipGitRepoCheck = skipGitRepoCheck
    }
}

/// Whether a headless agent run may modify files.
public enum AgentRunMode: Sendable {
    /// The agent should answer without touching the working tree.
    case reply
    /// The agent should make the requested change; edits are auto-accepted in the worktree.
    case apply
}
