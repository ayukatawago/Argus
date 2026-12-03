import Testing

@testable import ArgusConfigKit

@Suite("PaneLayoutResolver")
struct PaneLayoutResolverTests {
    // MARK: - requiredRoles

    @Test("only the default agent's tab requires a role beyond shell")
    func requiredRolesClaudeOnly() {
        let roles = PaneLayoutResolver.requiredRoles(tabs: AgentTabs(defaultAgent: .claude))
        #expect(Set(roles) == Set([.shell, .claude]))
        #expect(!roles.contains(.codex))
    }

    @Test("codex as the default agent requires shell and codex, never claude")
    func requiredRolesCodexOnly() {
        let roles = PaneLayoutResolver.requiredRoles(tabs: AgentTabs(defaultAgent: .codex))
        #expect(Set(roles) == Set([.shell, .codex]))
        #expect(!roles.contains(.claude))
    }

    @Test("both tabs open requires all three roles regardless of which is active")
    func requiredRolesBothOpen() {
        var tabs = AgentTabs(defaultAgent: .claude)
        tabs.open(.codex)
        let roles = PaneLayoutResolver.requiredRoles(tabs: tabs)
        #expect(Set(roles) == Set([.shell, .claude, .codex]))
    }

    // MARK: - activeAgentRole

    @Test("the visible agent pane is always the active tab")
    func activeAgentRoleFollowsActiveTab() {
        var tabs = AgentTabs(defaultAgent: .claude)
        tabs.open(.codex)
        tabs.activate(.claude)
        #expect(PaneLayoutResolver.activeAgentRole(tabs: tabs) == .claude)
        tabs.activate(.codex)
        #expect(PaneLayoutResolver.activeAgentRole(tabs: tabs) == .codex)
    }

    // MARK: - orderedRoles

    @Test("terminalAgent orders shell then the active agent")
    func orderedRolesTerminalAgent() {
        var both = AgentTabs(defaultAgent: .claude)
        both.open(.codex)
        #expect(PaneLayoutResolver.orderedRoles(layout: .terminalAgent, tabs: both) == [.shell, .codex])
        both.activate(.claude)
        #expect(PaneLayoutResolver.orderedRoles(layout: .terminalAgent, tabs: both) == [.shell, .claude])
    }

    @Test("agentsOverTerminal orders the active agent then shell")
    func orderedRolesAgentsOverTerminal() {
        let codexOnly = AgentTabs(defaultAgent: .codex)
        #expect(PaneLayoutResolver.orderedRoles(layout: .agentsOverTerminal, tabs: codexOnly) == [.codex, .shell])
    }

    // MARK: - Invariant

    @Test(
        "every ordered role is always a required (registered) role",
        arguments: [WindowLayout.terminalAgent, .agentsOverTerminal]
    )
    func orderedRolesAreAlwaysRequired(layout: WindowLayout) {
        for defaultAgent in AgentSelection.builtIns {
            for openBoth in [false, true] {
                var tabs = AgentTabs(defaultAgent: defaultAgent)
                if openBoth { tabs.open(defaultAgent == .claude ? .codex : .claude) }
                let required = Set(PaneLayoutResolver.requiredRoles(tabs: tabs))
                let ordered = Set(PaneLayoutResolver.orderedRoles(layout: layout, tabs: tabs))
                #expect(ordered.isSubset(of: required))
            }
        }
    }
}
