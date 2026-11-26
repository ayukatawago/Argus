import Testing

@testable import ArgusSupport

@Suite("PageTranslation")
struct PageTranslationTests {
    private func seg(_ id: Int, _ length: Int = 5) -> TranslationSegment {
        TranslationSegment(id: id, text: String(repeating: "a", count: length))
    }

    @Test("batches respect the segment limit and keep order")
    func segmentLimit() {
        let batches = PageTranslation.batches((0..<5).map { seg($0) }, maxSegments: 2, maxCharacters: 1000)
        #expect(batches.map { $0.map(\.id) } == [[0, 1], [2, 3], [4]])
    }

    @Test("batches respect the character limit; an oversized segment stands alone")
    func characterLimit() {
        let input = [seg(0, 6), seg(1, 6), seg(2, 50), seg(3, 1)]
        let batches = PageTranslation.batches(input, maxSegments: 10, maxCharacters: 10)
        #expect(batches.map { $0.map(\.id) } == [[0], [1], [2], [3]])
    }

    @Test("empty input gives no batches")
    func empty() {
        #expect(PageTranslation.batches([]).isEmpty)
    }

    @Test("prompt names the target language and embeds the items")
    func prompt() {
        let text = PageTranslation.prompt(for: [TranslationSegment(id: 3, text: "Hello")], targetLanguage: "Japanese")
        #expect(text.contains("Japanese"))
        #expect(text.contains("\"id\":3"))
        #expect(text.contains("Hello"))
    }

    @Test("parses a fenced response with chatter")
    func fenced() {
        let reply = "Sure!\n```json\n[{\"id\":1,\"t\":\"こんにちは\"},{\"id\":2,\"t\":\"\"},{\"id\":3,\"t\":\" 世界 \"}]\n```"
        #expect(PageTranslation.parseResponse(reply) == [1: "こんにちは", 3: "世界"])
    }

    @Test("malformed output yields an empty result")
    func malformed() {
        #expect(PageTranslation.parseResponse("not json").isEmpty)
        #expect(PageTranslation.parseResponse("[{\"id\":").isEmpty)
        #expect(PageTranslation.parseResponse("[1,2]").isEmpty)
    }
}
