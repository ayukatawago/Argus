import Combine
import Foundation
import WebKit

/// Observable navigation state of one worktree's web view, mirrored via KVO so the header bar
/// (back/forward/reload, address field) stays in sync with the page.
@MainActor
final class WebPaneNavigator: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: ArgusWebView
    @Published private(set) var url: URL?
    @Published private(set) var title = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    let translator = WebPageTranslator()
    private var observations: [NSKeyValueObservation] = []

    override init() {
        let configuration = WKWebViewConfiguration()
        webView = ArgusWebView(frame: .zero, configuration: configuration)
        super.init()
        translator.install(on: configuration.userContentController)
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

    static let zoomSteps: [CGFloat] = [0.5, 0.67, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    /// Steps the page zoom one notch (`direction` > 0 in, < 0 out); 0 resets to 100%.
    func zoom(_ direction: Int) {
        let current = webView.pageZoom
        if direction == 0 {
            webView.pageZoom = 1
        } else if direction > 0 {
            webView.pageZoom = Self.zoomSteps.first { $0 > current + 0.001 } ?? current
        } else {
            webView.pageZoom = Self.zoomSteps.last { $0 < current - 0.001 } ?? current
        }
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

    func webView(_ webView: WKWebView, didFinish _: WKNavigation!) {
        if WebPaneMarkdownRenderer.isMarkdown(webView.url) { WebPaneMarkdownRenderer.render(in: webView) }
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

/// One tab of the shared web column; its navigator owns the tab's `WKWebView` and translator.
@MainActor
struct WebTab: Identifiable {
    let id = UUID()
    let navigator = WebPaneNavigator()
}

/// In-app browser state for the detail area's right column, shared by every worktree. In memory
/// only; each opened link is a tab, and tabs live until closed.
@MainActor
final class WebPaneStore: ObservableObject {
    static let shared = WebPaneStore()

    @Published private(set) var tabs: [WebTab] = []
    @Published private(set) var activeTabID: UUID?
    @Published private(set) var isVisible = false
    /// Width the user dragged the column to, kept across worktrees and open/close. Nil until they drag.
    @Published var widthOverride: CGFloat?

    var activeNavigator: WebPaneNavigator? {
        tabs.first { $0.id == activeTabID }?.navigator
    }

    /// Compares URLs ignoring a trailing slash, so `https://a.com` and `https://a.com/` match.
    static func sameURL(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let lhs, let rhs else { return false }
        func normalized(_ url: URL) -> String {
            var text = url.absoluteString
            while text.hasSuffix("/") { text.removeLast() }
            return text
        }
        return normalized(lhs) == normalized(rhs)
    }

    /// Shows `url` in a tab: an existing tab already on it is activated and reloaded, else a new one.
    func open(_ url: URL) {
        if let existing = tabs.first(where: { Self.sameURL($0.navigator.url, url) }) {
            activeTabID = existing.id
            existing.navigator.load(url)
        } else {
            let tab = WebTab()
            tab.navigator.load(url)
            tabs.append(tab)
            activeTabID = tab.id
        }
        isVisible = true
    }

    func newTab() {
        let tab = WebTab()
        tabs.append(tab)
        activeTabID = tab.id
        isVisible = true
    }

    func select(_ id: UUID) {
        if tabs.contains(where: { $0.id == id }) { activeTabID = id }
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: index)
        tab.navigator.webView.stopLoading()
        tab.navigator.translator.cancel()
        if activeTabID == id {
            activeTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
        if tabs.isEmpty { isVisible = false }
    }

    func toggle() {
        if isVisible {
            isVisible = false
        } else {
            if tabs.isEmpty { newTab() }
            isVisible = true
        }
    }

    func hide() { isVisible = false }
}
