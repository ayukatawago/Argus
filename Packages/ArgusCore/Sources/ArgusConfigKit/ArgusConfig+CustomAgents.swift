import Foundation

extension ArgusConfig {
    /// A user-defined agent: any CLI that runs in a terminal. It gets an agent tab like Claude Code
    /// and Codex, and — if it has `displayPatterns` — a sidebar state indicator scraped from what the
    /// pane shows. It has no transcript inference and no headless (diff review / translation) support.
    public struct CustomAgent: Codable, Equatable, Identifiable, Sendable {
        /// Stable identifier used in `agent`/`projectAgents` and, verbatim, in the tmux session name —
        /// see `isValidID`.
        public var id: String
        public var name: String
        /// Run via the login shell, like `claudeCommand`/`codexCommand`.
        public var command: String
        /// Optional `#RRGGBB` accent for this agent's state dot.
        public var color: String?
        /// Regex overrides, same vocabulary as the built-in agents (an absent agent has none, so it
        /// stays idle until patterns are supplied).
        public var displayPatterns: AgentDisplayPatternOverrides?

        public init(
            id: String, name: String, command: String, color: String? = nil,
            displayPatterns: AgentDisplayPatternOverrides? = nil
        ) {
            self.id = id
            self.name = name
            self.command = command
            self.color = color
            self.displayPatterns = displayPatterns
        }

        public static let reservedIDs: Set<String> = ["claude", "codex", "shell"]

        /// Lowercase letters, digits and dashes, 1–24 characters, not starting with a dash, and not a
        /// built-in/reserved name. Conservative because the id ends up inside a tmux session name.
        public static func isValidID(_ id: String) -> Bool {
            guard !reservedIDs.contains(id), (1...24).contains(id.utf8.count) else { return false }
            guard let first = id.unicodeScalars.first, first != "-" else { return false }
            return id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
        }

        public var selection: AgentSelection { AgentSelection(rawValue: id) }

        /// The name shown in tabs/menus; falls back to the id for a blank name.
        public var displayName: String {
            name.trimmingCharacters(in: .whitespaces).isEmpty ? id : name
        }

        /// Whether the agent has any state-detection pattern at all — without one the display
        /// watcher has nothing to match, so it doesn't capture the pane.
        public var hasDisplayPatterns: Bool {
            guard let patterns = displayPatterns else { return false }
            return [patterns.running, patterns.finished, patterns.ready, patterns.awaitingApproval, patterns.agentUI]
                .contains { !($0 ?? []).isEmpty }
        }
    }

    /// Drops entries with an invalid or duplicate id (first one wins).
    static func sanitized(_ agents: [CustomAgent]) -> [CustomAgent] {
        var seen: Set<String> = []
        return agents.filter { CustomAgent.isValidID($0.id) && seen.insert($0.id).inserted }
    }

    /// Built-ins first, then custom agents in config order — the order tabs/menus list them in.
    public var availableAgents: [AgentSelection] {
        AgentSelection.builtIns + customAgents.map(\.selection)
    }

    public func isAvailable(_ selection: AgentSelection) -> Bool {
        selection.isBuiltIn || customAgents.contains { $0.id == selection.rawValue }
    }

    public func customAgent(for selection: AgentSelection) -> CustomAgent? {
        customAgents.first { $0.id == selection.rawValue }
    }

    public func displayName(for selection: AgentSelection) -> String {
        customAgent(for: selection)?.displayName ?? selection.displayName
    }

    /// `selection` if it still exists, otherwise Claude Code — so deleting a custom agent can never
    /// leave a dangling default.
    public func resolved(_ selection: AgentSelection) -> AgentSelection {
        isAvailable(selection) ? selection : .claude
    }

    /// The command a pane for `selection` starts, or `nil` for an unknown id (the pane then just
    /// runs the login shell).
    public func launchCommand(for selection: AgentSelection) -> String? {
        switch selection {
        case .claude: claudeCommand
        case .codex: codexCommand
        default: customAgent(for: selection)?.command
        }
    }

    /// The built-in agent to use where only Claude/Codex can run headless (diff review, page
    /// translation): `selection` itself when built-in, else the global default when that is, else Claude.
    public func headlessAgent(for selection: AgentSelection) -> AgentSelection {
        if selection.isBuiltIn { return selection }
        return agent.isBuiltIn ? agent : .claude
    }
}
