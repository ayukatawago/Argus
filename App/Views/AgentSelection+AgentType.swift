import AgentStateKit
import ArgusConfigKit

/// The one place `AgentSelection` (config) and `AgentType` (agent state) are mapped onto each
/// other — `AgentStateKit` cannot import `ArgusConfigKit` (see CONVENTIONS.md's module table), so
/// this lives in the App target instead of being duplicated at each call site. Both are a bare
/// agent id (`claude`, `codex`, or a custom agent's config id), so the mapping is a pass-through.
extension AgentSelection {
    var agentType: AgentType { AgentType(rawValue: rawValue) }
}

extension AgentType {
    var agentSelection: AgentSelection { AgentSelection(rawValue: rawValue) }
}
