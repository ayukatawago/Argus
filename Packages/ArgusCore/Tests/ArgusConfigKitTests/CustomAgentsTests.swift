import Foundation
import Testing

@testable import ArgusConfigKit

@Suite("Custom agents")
struct CustomAgentsTests {
    private static let gemini = AgentSelection(rawValue: "gemini")

    private func decode(_ json: String) throws -> ArgusConfig {
        try JSONDecoder().decode(ArgusConfig.self, from: Data(json.utf8))
    }

    private func config(
        withCustom agents: [ArgusConfig.CustomAgent] = [
            .init(id: "gemini", name: "Gemini CLI", command: "gemini")
        ]
    ) -> ArgusConfig {
        var config = ArgusConfig()
        config.customAgents = agents
        return config
    }

    @Test("AgentSelection encodes as a bare string and decodes any string")
    func selectionIsBareString() throws {
        let data = try JSONEncoder().encode(["agent": AgentSelection.codex])
        #expect(String(bytes: data, encoding: .utf8) == #"{"agent":"codex"}"#)
        let decoded = try JSONDecoder().decode([String: AgentSelection].self, from: Data(#"{"a":"gemini"}"#.utf8))
        #expect(decoded["a"] == Self.gemini)
    }

    @Test("a custom agent round-trips through the config JSON")
    func customAgentRoundTrips() throws {
        var config = config()
        config.customAgents[0].color = "#112233"
        config.customAgents[0].displayPatterns = .init(running: ["Working"])
        let decoded = try JSONDecoder().decode(ArgusConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded == config)
    }

    @Test("malformed, invalid, reserved and duplicate custom agents are dropped individually")
    func lossyDecodeDropsBadEntries() throws {
        let decoded = try decode(
            """
            {"customAgents": [
              {"id": "gemini", "name": "Gemini", "command": "gemini"},
              {"id": "gemini", "name": "Dupe", "command": "other"},
              {"id": "codex", "name": "Reserved", "command": "x"},
              {"id": "Bad Id", "name": "Invalid", "command": "x"},
              {"id": "no-command", "name": "Missing"},
              {"id": "aider", "name": "Aider", "command": "aider"}
            ]}
            """)
        #expect(decoded.customAgents.map(\.id) == ["gemini", "aider"])
        #expect(decoded.customAgents[0].name == "Gemini")
    }

    @Test("id validation")
    func idValidation() {
        for valid in ["gemini", "a", "open-code", "x1", String(repeating: "a", count: 24)] {
            #expect(ArgusConfig.CustomAgent.isValidID(valid), "\(valid)")
        }
        let tooLong = String(repeating: "a", count: 25)
        for invalid in ["", "-a", "A", "has space", "a/b", "claude", "codex", "shell", tooLong] {
            #expect(!ArgusConfig.CustomAgent.isValidID(invalid), "\(invalid)")
        }
    }

    @Test("availableAgents lists built-ins first, then custom agents in config order")
    func availableAgentsOrder() {
        let config = config(withCustom: [
            .init(id: "b", name: "B", command: "b"), .init(id: "a", name: "A", command: "a"),
        ])
        #expect(config.availableAgents.map(\.rawValue) == ["claude", "codex", "b", "a"])
    }

    @Test("displayName uses the custom name, falling back to the id when blank")
    func displayNames() {
        let config = config(withCustom: [
            .init(id: "gemini", name: "Gemini CLI", command: "g"), .init(id: "blank", name: "  ", command: "b"),
        ])
        #expect(config.displayName(for: .claude) == "Claude Code")
        #expect(config.displayName(for: Self.gemini) == "Gemini CLI")
        #expect(config.displayName(for: AgentSelection(rawValue: "blank")) == "blank")
    }

    @Test("a removed custom agent resolves to Claude for the default and for project overrides")
    func removedAgentFallsBack() {
        var config = config()
        config.agent = Self.gemini
        config.setAgent(Self.gemini, forProjectPath: "/repo")
        #expect(config.resolved(config.agent) == Self.gemini)
        #expect(config.agent(forProjectPath: "/repo") == Self.gemini)

        config.customAgents = []
        #expect(config.resolved(config.agent) == .claude)
        #expect(config.agent(forProjectPath: "/repo") == .claude)
        #expect(config.agent(forProjectPath: nil) == .claude)
    }

    @Test("projectAgents keeps ids it doesn't know, so re-adding the agent restores them")
    func projectAgentsKeepsUnknownIDs() throws {
        let decoded = try decode(#"{"projectAgents": {"/repo": "gemini"}}"#)
        #expect(decoded.projectAgents["/repo"] == Self.gemini)
        #expect(decoded.agent(forProjectPath: "/repo") == .claude)

        var restored = decoded
        restored.customAgents = [.init(id: "gemini", name: "Gemini", command: "gemini")]
        #expect(restored.agent(forProjectPath: "/repo") == Self.gemini)
    }

    @Test("launchCommand covers built-ins, custom agents and unknown ids")
    func launchCommands() {
        let config = config(withCustom: [.init(id: "gemini", name: "Gemini", command: "gemini --yolo")])
        #expect(config.launchCommand(for: .claude) == "claude --continue")
        #expect(config.launchCommand(for: .codex) == "codex resume")
        #expect(config.launchCommand(for: Self.gemini) == "gemini --yolo")
        #expect(config.launchCommand(for: AgentSelection(rawValue: "ghost")) == nil)
    }

    @Test("headless features fall back to a built-in agent")
    func headlessFallback() {
        var config = config()
        #expect(config.headlessAgent(for: .codex) == .codex)
        #expect(config.headlessAgent(for: Self.gemini) == .claude)
        config.agent = .codex
        #expect(config.headlessAgent(for: Self.gemini) == .codex)
        config.agent = Self.gemini
        #expect(config.headlessAgent(for: Self.gemini) == .claude)
    }

    @Test("hasDisplayPatterns is false until a non-empty pattern exists")
    func hasDisplayPatterns() {
        var agent = ArgusConfig.CustomAgent(id: "a", name: "A", command: "a")
        #expect(!agent.hasDisplayPatterns)
        agent.displayPatterns = .init(running: [])
        #expect(!agent.hasDisplayPatterns)
        agent.displayPatterns = .init(finished: ["done"])
        #expect(agent.hasDisplayPatterns)
    }
}
