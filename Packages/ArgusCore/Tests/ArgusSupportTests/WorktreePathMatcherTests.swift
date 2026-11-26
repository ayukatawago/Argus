import Testing

@testable import ArgusSupport

@Suite("WorktreePathMatcher")
struct WorktreePathMatcherTests {
    @Test("a subdirectory resolves to its worktree")
    func subdirectory() {
        #expect(WorktreePathMatcher.owner(of: "/w/app/Sources", among: ["/w/app", "/w/other"]) == "/w/app")
        #expect(WorktreePathMatcher.owner(of: "/w/app", among: ["/w/app"]) == "/w/app")
    }

    @Test("the longest matching worktree wins, and a sibling prefix does not match")
    func longestWins() {
        #expect(WorktreePathMatcher.owner(of: "/w/app/wt/x", among: ["/w/app", "/w/app/wt"]) == "/w/app/wt")
        #expect(WorktreePathMatcher.owner(of: "/w/application", among: ["/w/app"]) == nil)
    }

    @Test("no worktree owns an unrelated path")
    func none() {
        #expect(WorktreePathMatcher.owner(of: "/elsewhere", among: ["/w/app"]) == nil)
        #expect(WorktreePathMatcher.owner(of: "/w/app", among: [String]()) == nil)
    }
}
