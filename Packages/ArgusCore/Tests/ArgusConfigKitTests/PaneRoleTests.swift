import Testing

@testable import ArgusConfigKit

@Suite("PaneRole")
struct PaneRoleTests {
    @Test("tmux session type chars are 's'/'a'/'x' and distinct")
    func tmuxSessionTypeChars() {
        #expect(PaneRole.shell.tmuxSessionType == "s")
        #expect(PaneRole.claude.tmuxSessionType == "a")
        #expect(PaneRole.codex.tmuxSessionType == "x")
        let chars = Set([PaneRole.shell, .claude, .codex].map(\.tmuxSessionType))
        #expect(chars.count == 3)
    }

    @Test("AgentSelection.paneRole round-trips through PaneRole.agent")
    func paneRoleRoundTrips() {
        for selection in AgentSelection.builtIns {
            #expect(selection.paneRole.agent == selection)
        }
        #expect(PaneRole.shell.agent == nil)
    }

    @Test("a custom agent gets a c-<id> session type that can't collide with the built-ins or nvim's 'n'")
    func customAgentSessionType() {
        let role = AgentSelection(rawValue: "gemini").paneRole
        #expect(role.tmuxSessionType == "c-gemini")
        #expect(role.agent == AgentSelection(rawValue: "gemini"))
        #expect(!["s", "a", "x", "n"].contains(role.tmuxSessionType))
    }
}
