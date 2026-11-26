import Testing

@testable import HeadlessAgentKit

@Suite("AgentRunner command line")
struct CommandLineTests {
    private func line(_ agent: HeadlessAgent) -> String {
        let runner = AgentRunner(agent: agent, workingDirectory: "/tmp")
        return runner.commandLine(prompt: "hi", mode: .reply, resumingSessionID: nil)
    }

    @Test("Claude passes --model only when set")
    func claudeModel() {
        #expect(line(HeadlessAgent(kind: .claude, model: "claude-haiku-5-5")).contains("--model 'claude-haiku-5-5'"))
        #expect(!line(HeadlessAgent(kind: .claude)).contains("--model"))
    }

    @Test("Codex passes -m and --skip-git-repo-check only when set")
    func codexOptions() {
        let set = line(HeadlessAgent(kind: .codex, model: "gpt-6-luna", skipGitRepoCheck: true))
        #expect(set.contains("-m 'gpt-6-luna'"))
        #expect(set.contains("--skip-git-repo-check"))
        let plain = line(HeadlessAgent(kind: .codex))
        #expect(!plain.contains("-m "))
        #expect(!plain.contains("--skip-git-repo-check"))
    }
}
