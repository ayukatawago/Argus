import Foundation
import Testing

@testable import ArgusConfigKit

@Suite("ArgusConfig.WebTranslation")
struct WebTranslationConfigTests {
    private func decode(_ json: String) throws -> ArgusConfig {
        try JSONDecoder().decode(ArgusConfig.self, from: Data(json.utf8))
    }

    @Test("defaults are Japanese with lightweight models")
    func defaults() {
        let value = ArgusConfig().webTranslation
        #expect(value.targetLanguage == "Japanese")
        #expect(value.model(for: .claude) == "claude-haiku-5-5")
        #expect(value.model(for: .codex) == "gpt-6-luna")
    }

    @Test("a custom block round-trips")
    func roundTrip() throws {
        var config = ArgusConfig()
        config.webTranslation.targetLanguage = "English"
        let decoded = try JSONDecoder().decode(ArgusConfig.self, from: JSONEncoder().encode(config))
        #expect(decoded.webTranslation.targetLanguage == "English")
    }

    @Test("blank or wrong-typed values fall back per key")
    func lenient() throws {
        let decoded = try decode(#"{"webTranslation":{"targetLanguage":"  ","claudeModel":5,"codexModel":"x"}}"#)
        #expect(decoded.webTranslation.targetLanguage == "Japanese")
        #expect(decoded.webTranslation.claudeModel == "claude-haiku-5-5")
        #expect(decoded.webTranslation.codexModel == "x")
    }

    @Test("a malformed block falls back to defaults without touching siblings")
    func malformedBlock() throws {
        let decoded = try decode(#"{"agent":"codex","webTranslation":"oops"}"#)
        #expect(decoded.agent == .codex)
        #expect(decoded.webTranslation == ArgusConfig.WebTranslation())
    }
}
