import Foundation

private enum WebTranslationCodingKeys: String, CodingKey {
    case targetLanguage, claudeModel, codexModel
}

extension ArgusConfig {
    /// Settings for the web view's AI page translation. The agent itself is the worktree's default
    /// agent; these pick the language and the lightweight model each CLI runs it with.
    public struct WebTranslation: Codable, Equatable, Sendable {
        public var targetLanguage = "Japanese"
        public var claudeModel = "claude-haiku-5-5"
        public var codexModel = "gpt-6-luna"

        public init() {}

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: WebTranslationCodingKeys.self)
            let defaults = WebTranslation()
            func read(_ key: WebTranslationCodingKeys, _ fallback: String) -> String {
                let value = (try? container.decodeIfPresent(String.self, forKey: key)) ?? fallback
                return value.trimmingCharacters(in: .whitespaces).isEmpty ? fallback : value
            }
            targetLanguage = read(.targetLanguage, defaults.targetLanguage)
            claudeModel = read(.claudeModel, defaults.claudeModel)
            codexModel = read(.codexModel, defaults.codexModel)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: WebTranslationCodingKeys.self)
            try container.encode(targetLanguage, forKey: .targetLanguage)
            try container.encode(claudeModel, forKey: .claudeModel)
            try container.encode(codexModel, forKey: .codexModel)
        }

        /// Model to run for `agent`.
        public func model(for agent: AgentSelection) -> String {
            agent == .codex ? codexModel : claudeModel
        }
    }
}
