import Combine
import Foundation
import WebKit

/// Observable navigation state of one worktree's web view, mirrored via KVO so the header bar
/// (back/forward/reload, address field) stays in sync with the page.
@MainActor
final class WebPaneNavigator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    @Published private(set) var url: URL?
    @Published private(set) var title = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    let translator = WebPageTranslator()
    private var observations: [NSKeyValueObservation] = []

    override init() {
        webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        super.init()
        translator.webView = webView
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observations = [
            webView.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.url = view.url }
            },
            webView.observe(\.title, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.title = view.title ?? "" }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isLoading = view.isLoading }
            },
        ]
    }

    /// A local file is loaded with read access to its repo (see `readAccessRoot`), so the page's
    /// relative CSS, scripts and images resolve; WebKit refuses them otherwise.
    func load(_ url: URL) {
        if url.isFileURL {
            webView.loadFileURL(url, allowingReadAccessTo: Self.readAccessRoot(for: url))
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// Read scope for a local page: the enclosing git checkout, so a document can pull shared assets
    /// (`../../.assets/vendor/mermaid.min.js`) from elsewhere in its repo; the file's own directory
    /// when it isn't inside one.
    static func readAccessRoot(for fileURL: URL) -> URL {
        let directory = fileURL.deletingLastPathComponent()
        var candidate = directory
        while candidate.path != "/" {
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent(".git").path) {
                return candidate
            }
            candidate = candidate.deletingLastPathComponent()
        }
        return directory
    }

    /// Turns what a user typed into a URL: a bare host gets `https://`, anything with a scheme is
    /// kept. Returns nil for empty input.
    static func url(fromInput input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") { return URL(string: trimmed) }
        return URL(string: "https://" + trimmed)
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        translator.pageDidLoad()
    }

    // target=_blank / window.open: load in this same view rather than spawning a window.
    func webView(
        _ webView: WKWebView, createWebViewWith _: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures _: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

/// Per-worktree in-app browser state for the detail area's right column. In memory only; a
/// worktree's page (and back/forward history) lives as long as its column is open.
@MainActor
final class WebPaneStore: ObservableObject {
    static let shared = WebPaneStore()

    @Published private(set) var openWorktreeIDs: Set<String> = []
    private var navigators: [String: WebPaneNavigator] = [:]

    func isOpen(_ id: String) -> Bool { openWorktreeIDs.contains(id) }

    func navigator(for id: String) -> WebPaneNavigator {
        if let existing = navigators[id] { return existing }
        let created = WebPaneNavigator()
        navigators[id] = created
        return created
    }

    func open(_ url: URL, worktreeID: String) {
        navigator(for: worktreeID).load(url)
        openWorktreeIDs.insert(worktreeID)
    }

    func toggle(worktreeID: String) {
        if isOpen(worktreeID) {
            close(worktreeID: worktreeID)
        } else {
            _ = navigator(for: worktreeID)
            openWorktreeIDs.insert(worktreeID)
        }
    }

    func close(worktreeID: String) {
        openWorktreeIDs.remove(worktreeID)
        navigators[worktreeID]?.webView.stopLoading()
        navigators[worktreeID]?.translator.cancel()
        navigators[worktreeID] = nil
    }

    /// Drops every worktree whose panes were released (`PanePool.activeIDs` no longer has it).
    func prune(keeping activeIDs: Set<String>) {
        for id in navigators.keys where !activeIDs.contains(id) { close(worktreeID: id) }
    }
}
