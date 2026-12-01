import Foundation

/// A small GitHub REST client for the PR monitor. The `URLSession` is injectable so every request
/// shape and response path is unit-testable with a stubbed `URLProtocol`, without the network.
public struct GitHubClient: Sendable {
    /// GitHub's search endpoint returns 30 results by default; 100 is its per-page maximum.
    public static let pageSize = 100

    /// Decodes each search hit on its own so one malformed PR (say a `null` author) is skipped
    /// rather than failing the whole refresh.
    private struct SearchResult: Decodable {
        let items: [GitHubPR]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: SearchKeys.self)
            items = try container.decode([LossyPR].self, forKey: .items).compactMap(\.value)
        }
    }

    private struct AuthUser: Decodable {
        let login: String
    }

    public let apiBaseURL: String
    public let token: String
    private let session: URLSession
    private let retryDelay: Duration

    /// GitHub API responses must never come from a local cache. A GHE standby's static
    /// "replication mode" page is a 200 with an old `Last-Modified` and no `Cache-Control`, which
    /// `URLCache` treats as fresh for 10% of its age (days) and replays for every identical request
    /// without touching the network. Keeping it off disk also keeps the bearer token and PR data
    /// out of `~/Library/Caches`.
    public static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    public init(
        apiBaseURL: String, token: String, session: URLSession = GitHubClient.defaultSession,
        retryDelay: Duration = .seconds(2)
    ) {
        self.apiBaseURL = apiBaseURL
        self.token = token
        self.session = session
        self.retryDelay = retryDelay
    }

    // MARK: - Endpoints

    /// The authenticated user's login.
    public func authenticatedUser() async throws -> String {
        let user: AuthUser = try await fetch(try endpoint("/user"))
        return user.login
    }

    /// Open PRs matching a GitHub search `query` (e.g. `is:pr is:open author:me`). Reserved
    /// characters in the query are percent-encoded; up to `pageSize` results are requested.
    public func searchPullRequests(query: String) async throws -> [GitHubPR] {
        let url = try endpoint("/search/issues", query: [("q", query), ("per_page", String(Self.pageSize))])
        let result: SearchResult = try await fetch(url)
        return result.items
    }

    /// Base branch and approving reviewers for `pullRequest`. Best-effort: a failure of either
    /// request yields the corresponding field empty rather than failing the whole refresh.
    public func enrichment(for pullRequest: GitHubPR) async -> PREnrichment {
        guard let repoPath = Self.repoPath(from: pullRequest.repositoryURL) else { return PREnrichment() }
        let base = "/repos/\(repoPath)/pulls/\(pullRequest.number)"
        let detail: PRDetail? = try? await fetch(try endpoint(base))
        let fetchedReviews: [Review]? = try? await fetch(try endpoint(base + "/reviews", query: [("per_page", "100")]))
        let reviews = fetchedReviews ?? []
        let signature: String? = {
            guard let detail, let head = detail.head, let fetchedReviews else { return nil }
            return PRActivitySignature.make(
                headSHA: head.sha, comments: detail.comments ?? 0,
                reviewComments: detail.reviewComments ?? 0, reviews: fetchedReviews.count)
        }()
        return PREnrichment(
            baseBranch: detail?.base.ref,
            approvedBy: Self.approvedLogins(from: reviews),
            activitySignature: signature
        )
    }

    // MARK: - Pure helpers

    /// `owner/name` from a search hit's `repository_url` (`…/repos/<owner>/<name>`).
    public static func repoPath(from repositoryURL: URL) -> String? {
        let components = repositoryURL.pathComponents
        guard let reposIndex = components.firstIndex(of: "repos"), reposIndex + 2 < components.count else {
            return nil
        }
        return "\(components[reposIndex + 1])/\(components[reposIndex + 2])"
    }

    private static func approvedLogins(from reviews: [Review]) -> [String] {
        PRApprovalDigest.approvedLogins(
            from: reviews.map { ReviewSubmission(login: $0.user.login, state: $0.state, submittedAt: $0.submittedAt) })
    }

    func endpoint(_ path: String, query: [(String, String)] = []) throws -> URL {
        guard var components = URLComponents(string: apiBaseURL) else { throw PRMonitorError.badURL }
        // `apiBaseURL` may carry a path (GitHub Enterprise: `https://host/api/v3`) and a trailing slash.
        components.path = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path += path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard components.scheme != nil, components.host != nil, let url = components.url else {
            throw PRMonitorError.badURL
        }
        return url
    }

    // MARK: - Transport

    /// A body that isn't JSON at all (typically GHE's "in replication mode" page from a standby
    /// node, which a load balancer may hand a request to now and then) is retried once after a
    /// short wait, since the next request usually reaches the primary.
    private func fetch<T: Decodable>(_ url: URL) async throws -> T {
        do {
            return try await fetch(url, isRetry: false)
        } catch Retry.nonJSON {
            try await Task.sleep(for: retryDelay)
            return try await fetch(url, isRetry: true)
        }
    }

    private enum Retry: Error { case nonJSON }

    private func fetch<T: Decodable>(_ url: URL, isRetry: Bool) async throws -> T {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        let metrics = RemoteAddressCapture()
        let (data, response) = try await session.data(for: request, delegate: metrics)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            // swiftlint:disable:next optional_data_string_conversion - lossy decode is intended
            throw PRMonitorError.httpError(statusCode, body: String(decoding: data, as: UTF8.self))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let error as DecodingError {
            if case .dataCorrupted = error {
                if !isRetry { throw Retry.nonJSON }
                if Self.snippet(of: data).localizedCaseInsensitiveContains("replication mode") {
                    throw PRMonitorError.standbyNode
                }
            }
            let path = "\(url.path) \(Self.describe(error))"
            let via = Self.via(
                response as? HTTPURLResponse, remoteAddress: metrics.address, fetchType: metrics.fetchType)
            throw PRMonitorError.decodingFailed(path: path, body: Self.snippet(of: data), via: via)
        }
    }

    /// `items[3].user.login`-style path plus the failure kind, since `DecodingError`'s own
    /// description ("isn't in the correct format") names neither.
    static func describe(_ error: DecodingError) -> String {
        let context: DecodingError.Context
        let kind: String
        switch error {
        case .typeMismatch(_, let ctx): (context, kind) = (ctx, "unexpected type")
        case .valueNotFound(_, let ctx): (context, kind) = (ctx, "null value")
        case .keyNotFound(let key, let ctx): (context, kind) = (ctx, "missing key '\(key.stringValue)'")
        case .dataCorrupted(let ctx): (context, kind) = (ctx, "not valid JSON")
        @unknown default: return "unknown decoding error"
        }
        let path = context.codingPath.reduce("") { partial, key in
            if let index = key.intValue { return "\(partial)[\(index)]" }
            return partial.isEmpty ? key.stringValue : "\(partial).\(key.stringValue)"
        }
        return path.isEmpty ? kind : "\(path): \(kind)"
    }

    /// Which node answered: status, the server address actually connected to, and the headers GHE
    /// support asks for (`Server`, `X-GitHub-Request-Id`).
    static func via(_ response: HTTPURLResponse?, remoteAddress: String?, fetchType: String? = nil) -> String {
        var parts: [String] = []
        if let response { parts.append("HTTP \(response.statusCode)") }
        if let fetchType { parts.append(fetchType) }
        if let remoteAddress { parts.append(remoteAddress) }
        for name in ["Server", "X-GitHub-Request-Id"] {
            if let value = response?.value(forHTTPHeaderField: name) { parts.append("\(name): \(value)") }
        }
        return parts.joined(separator: ", ")
    }

    private static func snippet(of data: Data) -> String {
        // swiftlint:disable:next optional_data_string_conversion - lossy decode is intended
        let text = String(decoding: data.prefix(4000), as: UTF8.self)
        // An HTML page (SSO/proxy/error) is identified by its title far better than by its first bytes.
        if let open = text.range(of: "<title>", options: .caseInsensitive),
            let close = text.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<text.endIndex)
        {
            return "<title>" + String(text[open.upperBound..<close.lowerBound]).prefix(100)
        }
        return String(text.prefix(120))
    }
}

/// Records where a response came from (`URLSessionTaskMetrics`), which `URLResponse` doesn't
/// expose: the server address connected to, and whether it was a network load or the local cache.
private final class RemoteAddressCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var capturedAddress: String?
    private var capturedFetchType: String?

    var address: String? {
        lock.lock()
        defer { lock.unlock() }
        return capturedAddress
    }

    var fetchType: String? {
        lock.lock()
        defer { lock.unlock() }
        return capturedFetchType
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let last = metrics.transactionMetrics.last
        lock.lock()
        capturedAddress = last?.remoteAddress
        capturedFetchType = last.flatMap { Self.name(of: $0.resourceFetchType) }
        lock.unlock()
    }
}

extension RemoteAddressCapture {
    fileprivate static func name(of type: URLSessionTaskMetrics.ResourceFetchType) -> String? {
        switch type {
        case .networkLoad: return "network"
        case .localCache: return "LOCAL CACHE"
        case .serverPush: return "server push"
        default: return nil
        }
    }
}

private enum SearchKeys: String, CodingKey { case items }

private struct LossyPR: Decodable {
    let value: GitHubPR?
    init(from decoder: Decoder) throws { value = try? GitHubPR(from: decoder) }
}

private struct Reviewer: Decodable {
    let login: String
}

private struct PRBase: Decodable {
    let ref: String
}

private struct PRHead: Decodable {
    let sha: String
}

private struct PRDetail: Decodable {
    let base: PRBase
    let head: PRHead?
    let comments: Int?
    let reviewComments: Int?

    enum CodingKeys: String, CodingKey {
        case base, head, comments
        case reviewComments = "review_comments"
    }
}

private struct Review: Decodable {
    enum CodingKeys: String, CodingKey {
        case user, state
        case submittedAt = "submitted_at"
    }

    let user: Reviewer
    let state: String
    let submittedAt: String
}
