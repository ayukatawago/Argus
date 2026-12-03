import AppKit
import ArgusConfigKit
import SwiftUI

/// Settings → Agent → "Custom agents": CLIs other than Claude Code / Codex that get their own agent
/// tab. The id is fixed once created (it names the tmux session and is what `agent`/`projectAgents`
/// refer to), so it is shown but not editable — delete and re-add to change it.
struct CustomAgentsSettingsView: View {
    @Binding var config: ArgusConfig

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Custom agents")
                .font(.headline)
            Text(
                "Any terminal CLI can be an agent tab. It can be chosen as the default agent or a project's agent, "
                    + "and shows a state dot if you give it detection patterns. Diff review and page translation "
                    + "still use Claude Code or Codex."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach($config.customAgents) { $agent in
                CustomAgentEditor(agent: $agent, onRemove: { remove(agent.id) })
                Divider()
            }
            Button("Add Custom Agent", systemImage: "plus") { add() }
        }
    }

    private func add() {
        let id = Self.uniqueID(for: "New Agent", existing: Set(config.customAgents.map(\.id)))
        config.customAgents.append(.init(id: id, name: "New Agent", command: ""))
    }

    private func remove(_ id: String) {
        config.customAgents.removeAll { $0.id == id }
        // A removed agent must not stay the default; per-project choices resolve at read time.
        if config.agent.rawValue == id { config.agent = .claude }
    }

    /// A valid, unused id derived from `name`: lowercase letters/digits/dashes, ≤ 24 characters.
    static func uniqueID(for name: String, existing: Set<String>) -> String {
        var slug = name.lowercased().unicodeScalars
            .map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? String($0) : "-" }
            .joined()
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        slug = String(slug.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(20))
        if slug.isEmpty { slug = "agent" }
        var candidate = slug
        var suffix = 2
        while existing.contains(candidate) || !ArgusConfig.CustomAgent.isValidID(candidate) {
            candidate = "\(slug)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}

private typealias PatternKeyPath = WritableKeyPath<ArgusConfig.AgentDisplayPatternOverrides, [String]?>

private struct CustomAgentEditor: View {
    @Binding var agent: ArgusConfig.CustomAgent
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: $agent.name)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                Text("id: \(agent.id)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Remove", role: .destructive, action: onRemove)
            }
            TextField("Command, e.g. gemini", text: $agent.command)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            HStack {
                ColorPicker("Color", selection: colorBinding)
                    .fixedSize()
                if agent.color != nil {
                    Button("Use automatic color") { agent.color = nil }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            DisclosureGroup("State detection") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        "Regular expressions matched against the agent's visible terminal text, one per line. "
                            + "With no match the state is left as it was; an agent with no patterns stays idle. "
                            + "Idle is only inferred when none of the “agent UI” patterns are on screen any more."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    patternField("Running", caption: "e.g. a spinner or “esc to interrupt” line", \.running)
                    patternField("Finished", caption: "the turn ended and the agent awaits your reply", \.finished)
                    patternField("Waiting for approval", caption: "a permission prompt", \.awaitingApproval)
                    patternField("Ready", caption: "an empty prompt before any turn has run", \.ready)
                    patternField("Agent UI", caption: "on screen whenever the CLI runs (its footer)", \.agentUI)
                }
                .padding(.top, 4)
            }
        }
    }

    private func patternField(
        _ title: String, caption: String, _ keyPath: PatternKeyPath
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline)
            TextEditor(text: patternBinding(keyPath))
                .font(.system(.caption, design: .monospaced))
                .frame(height: 44)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            Text(caption).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func patternBinding(_ keyPath: PatternKeyPath) -> Binding<String> {
        Binding(
            get: { (agent.displayPatterns?[keyPath: keyPath] ?? []).joined(separator: "\n") },
            set: { text in
                let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                var patterns = agent.displayPatterns ?? .init()
                patterns[keyPath: keyPath] = lines.isEmpty ? nil : lines
                agent.displayPatterns = patterns
            }
        )
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { agent.color.flatMap(Color.init(hex:)) ?? .accentColor },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                agent.color = String(
                    format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                    Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
            }
        )
    }
}
