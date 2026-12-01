import Foundation
import Testing

@testable import Monitors

/// Serves canned responses to a `URLSession` and records what it was asked for.
private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let (status, body) = Self.handler?(request) ?? (500, "")
        guard let url = request.url,
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("GitHubClient", .serialized)
struct GitHubClientTests {
    private static let searchBody = """
        {"items":[{"id":1,"number":7,"title":"Add thing","html_url":"https://ghe.example/o/r/pull/7",\
        "repository_url":"https://ghe.example/api/v3/repos/o/r","draft":false,"user":{"login":"me"},\
        "labels":[{"name":"x"}],"updated_at":"2026-01-02T03:04:05Z"}]}
        """

    private func client(
        base: String = "https://api.example.com", handler: @escaping @Sendable (URLRequest) -> (Int, String)
    ) -> GitHubClient {
        StubURLProtocol.handler = handler
        StubURLProtocol.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return GitHubClient(
            apiBaseURL: base, token: "tok", session: URLSession(configuration: configuration), retryDelay: .zero)
    }

    @Test("a search requests the maximum page size, encodes the query and sends the bearer token")
    func searchRequestShape() async throws {
        let client = client { _ in (200, Self.searchBody) }
        let prs = try await client.searchPullRequests(query: "is:pr is:open author:me")
        #expect(prs.count == 1)
        #expect(prs[0].number == 7)
        #expect(prs[0].authorLogin == "me")
        #expect(prs[0].labelNames == ["x"])
        #expect(prs[0].repoName == "r")
        #expect(prs[0].updatedAt == "2026-01-02T03:04:05Z")

        let request = try #require(StubURLProtocol.requests.first)
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.path == "/search/issues")
        #expect(components.queryItems?.first { $0.name == "q" }?.value == "is:pr is:open author:me")
        #expect(components.queryItems?.first { $0.name == "per_page" }?.value == "100")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github.v3+json")
    }

    @Test("an enterprise base URL with a path and trailing slash is joined correctly")
    func enterpriseBase() async throws {
        let client = client(base: "https://ghe.example/api/v3/") { _ in (200, #"{"login":"octo"}"#) }
        #expect(try await client.authenticatedUser() == "octo")
        #expect(StubURLProtocol.requests.first?.url?.path == "/api/v3/user")
    }

    @Test("a non-2xx response throws an HTTP error carrying the status and body")
    func httpError() async {
        let client = client { _ in (401, #"{"message":"Bad credentials"}"#) }
        await #expect(throws: PRMonitorError.httpError(401, body: #"{"message":"Bad credentials"}"#)) {
            _ = try await client.authenticatedUser()
        }
    }

    @Test("a malformed body throws an error naming the failure and quoting the response")
    func malformedBody() async {
        let client = client { _ in (200, "<html>SSO</html>") }
        await #expect(throws: PRMonitorError.decodingFailed(path: "/search/issues not valid JSON", body: "<html>SSO</html>", via: "HTTP 200")) {
            _ = try await client.searchPullRequests(query: "x")
        }
    }

    @Test("a non-JSON page is retried once and the retry's result is used")
    func retriesNonJSON() async throws {
        let replica = "<title>GitHub Enterprise is in replication mode."
        let client = client { _ in
            StubURLProtocol.requests.count == 1 ? (200, replica) : (200, #"{"login":"octo"}"#)
        }
        #expect(try await client.authenticatedUser() == "octo")
        #expect(StubURLProtocol.requests.count == 2)
    }

    @Test("a page that is still not JSON after the retry reports the error, after exactly two requests")
    func retryGivesUp() async {
        let client = client { _ in (200, "<title>replica") }
        await #expect(throws: PRMonitorError.decodingFailed(path: "/user not valid JSON", body: "<title>replica", via: "HTTP 200")) {
            _ = try await client.authenticatedUser()
        }
        #expect(StubURLProtocol.requests.count == 2)
    }

    @Test("a replica's replication-mode page that persists is reported as a standby node, after two requests")
    func standbyNode() async {
        let client = client { _ in (200, "<title>GitHub Enterprise is in replication mode.</title>") }
        await #expect(throws: PRMonitorError.standbyNode) { _ = try await client.authenticatedUser() }
        #expect(StubURLProtocol.requests.count == 2)
        #expect(PRMonitorError.standbyNode.errorDescription?.contains("standby node") == true)
    }

    @Test("responses are never served from or stored in a cache, and every request bypasses it")
    func noCaching() async throws {
        let configuration = GitHubClient.defaultSession.configuration
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
        let client = client { _ in (200, #"{"login":"octo"}"#) }
        _ = try await client.authenticatedUser()
        #expect(StubURLProtocol.requests.first?.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test("a JSON body of the wrong shape is not retried")
    func wrongShapeNotRetried() async {
        let client = client { _ in (200, #"{"items":5}"#) }
        _ = try? await client.searchPullRequests(query: "x")
        #expect(StubURLProtocol.requests.count == 1)
    }

    @Test("the failing node is identified by status, address and GHE's request headers")
    func viaDescribesNode() throws {
        let url = try #require(URL(string: "https://ghe.example/api/v3/user"))
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Server": "GitHub.com", "X-GitHub-Request-Id": "ABC:123"])
        let via = GitHubClient.via(response, remoteAddress: "10.0.0.1")
        #expect(via == "HTTP 200, 10.0.0.1, Server: GitHub.com, X-GitHub-Request-Id: ABC:123")
        #expect(GitHubClient.via(nil, remoteAddress: nil) == "")
        let error = PRMonitorError.decodingFailed(path: "/user not valid JSON", body: "<title>x", via: via)
        #expect(error.errorDescription?.contains("[\(via)]") == true)
    }

    @Test("an HTML page is summarized by its title")
    func htmlTitle() async {
        let html = "<html><head><title>Sign in · SSO</title></head><body>x</body></html>"
        let client = client { _ in (200, html) }
        await #expect(throws: PRMonitorError.decodingFailed(path: "/user not valid JSON", body: "<title>Sign in · SSO", via: "HTTP 200")) {
            _ = try await client.authenticatedUser()
        }
    }

    @Test("a search hit that can't be decoded is skipped, not fatal")
    func lossySearch() async throws {
        let body = #"{"items":[{"id":2,"number":8,"title":"t","user":null},"#
            + String(Self.searchBody.dropFirst(10))
        let client = client { _ in (200, body) }
        let prs = try await client.searchPullRequests(query: "x")
        #expect(prs.map(\.number) == [7])
    }

    @Test("a body whose shape is wrong reports the JSON path")
    func wrongShapePath() async {
        let client = client { _ in (200, #"{"items":5}"#) }
        await #expect(throws: PRMonitorError.decodingFailed(path: "/search/issues items: unexpected type", body: #"{"items":5}"#, via: "HTTP 200")) {
            _ = try await client.searchPullRequests(query: "x")
        }
    }

    @Test(
        "an unusable base URL is reported as badURL before any request is made",
        arguments: ["", "no scheme here", "/just/a/path"])
    func badBaseURL(base: String) async {
        let client = client(base: base) { _ in (200, "{}") }
        await #expect(throws: PRMonitorError.badURL) { _ = try await client.authenticatedUser() }
        #expect(StubURLProtocol.requests.isEmpty)
    }

    private static let detailBody = #"{"base":{"ref":"main"},"head":{"sha":"abc"},"comments":2,"review_comments":3}"#

    @Test("enrichment reads the base branch and the approving reviewers")
    func enrichment() async throws {
        let reviews = """
            [{"user":{"login":"alice"},"state":"APPROVED","submitted_at":"2026-01-01T00:00:00Z"},\
            {"user":{"login":"bob"},"state":"COMMENTED","submitted_at":"2026-01-01T00:00:00Z"}]
            """
        let client = client { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/reviews") { return (200, reviews) }
            if path.hasSuffix("/pulls/7") { return (200, Self.detailBody) }
            if path.hasSuffix("/search/issues") { return (200, Self.searchBody) }
            return (404, "")
        }
        let pullRequest = try #require(try await client.searchPullRequests(query: "x").first)
        let result = await client.enrichment(for: pullRequest)
        #expect(result == PREnrichment(baseBranch: "main", approvedBy: ["alice"], activitySignature: "v1:abc|2|3|2"))
        #expect(StubURLProtocol.requests.contains { $0.url?.path == "/repos/o/r/pulls/7/reviews" })
    }

    @Test("enrichment degrades to empty when both detail requests fail")
    func enrichmentFailure() async throws {
        let client = client { request in
            request.url?.path.hasSuffix("/search/issues") == true ? (200, Self.searchBody) : (500, "boom")
        }
        let pullRequest = try #require(try await client.searchPullRequests(query: "x").first)
        #expect(await client.enrichment(for: pullRequest) == PREnrichment())
    }

    private func repoURL(_ string: String) -> URL { URL(string: string) ?? URL(fileURLWithPath: "/") }

    @Test("repoPath extracts owner/name and rejects URLs without a repos segment")
    func repoPath() {
        #expect(GitHubClient.repoPath(from: repoURL("https://api.github.com/repos/o/r")) == "o/r")
        #expect(GitHubClient.repoPath(from: repoURL("https://ghe.example/api/v3/repos/team/app")) == "team/app")
        #expect(GitHubClient.repoPath(from: repoURL("https://api.github.com/repos/o")) == nil)
        #expect(GitHubClient.repoPath(from: repoURL("https://api.github.com/users/o/r")) == nil)
    }

    @Test("error descriptions are readable and truncate long bodies")
    func errorDescriptions() {
        #expect(PRMonitorError.badURL.errorDescription == "Invalid API base URL.")
        #expect(PRMonitorError.missingCredentials.errorDescription == "Token is required.")
        #expect(PRMonitorError.httpError(403, body: "").errorDescription == "GitHub API error (HTTP 403)")
        let long = String(repeating: "x", count: 500)
        #expect((PRMonitorError.httpError(500, body: long).errorDescription ?? "").count < 200)
    }
}
