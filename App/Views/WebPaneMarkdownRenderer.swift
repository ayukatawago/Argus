import Foundation
import WebKit

/// Renders a local Markdown file the web view loaded as plain text. WebKit shows `.md` as a
/// monospace text page; after it finishes loading, the raw text is swapped for `marked.js` output so
/// the tab keeps its `file:` URL (reload, tab de-duplication, relative images and links all still work).
@MainActor
enum WebPaneMarkdownRenderer {
    static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd"]

    static func isMarkdown(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        return extensions.contains(url.pathExtension.lowercased())
    }

    private static let markedJS: String? = {
        guard let url = Bundle.main.url(forResource: "marked.min", withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    static func render(in webView: WKWebView) {
        guard let markedJS else { return }
        webView.evaluateJavaScript(markedJS + "\n" + script, completionHandler: nil)
    }

    private static let script = #"""
        (function () {
          var root = document.documentElement;
          if (root.dataset.argusMarkdown) return;
          var pre = document.body && document.body.querySelector('pre');
          if (!pre || typeof marked === 'undefined') return;
          root.dataset.argusMarkdown = '1';
          var source = pre.textContent;
          var style = document.createElement('style');
          style.textContent = `
            :root { color-scheme: light dark; }
            body { margin: 0; background: #fff; color: #1f2328;
              font: 15px/1.6 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }
            #argus-md { max-width: 860px; margin: 0 auto; padding: 24px 28px 64px; word-wrap: break-word; }
            #argus-md h1, #argus-md h2 { padding-bottom: .3em; border-bottom: 1px solid #d1d9e0; }
            #argus-md h1, #argus-md h2, #argus-md h3, #argus-md h4 { margin: 1.4em 0 .6em; line-height: 1.25; }
            #argus-md a { color: #0969da; }
            #argus-md img { max-width: 100%; }
            #argus-md code { font: 85% ui-monospace, SFMono-Regular, Menlo, monospace;
              background: rgba(129,139,152,.15); padding: .2em .4em; border-radius: 6px; }
            #argus-md pre { background: #f6f8fa; padding: 14px 16px; border-radius: 6px; overflow: auto; }
            #argus-md pre code { background: none; padding: 0; font-size: 85%; }
            #argus-md blockquote { margin: 0; padding: 0 1em; color: #59636e; border-left: .25em solid #d1d9e0; }
            #argus-md table { border-collapse: collapse; display: block; overflow: auto; }
            #argus-md th, #argus-md td { border: 1px solid #d1d9e0; padding: 6px 13px; }
            #argus-md tr:nth-child(even) { background: rgba(129,139,152,.08); }
            #argus-md hr { border: 0; border-top: 1px solid #d1d9e0; }
            @media (prefers-color-scheme: dark) {
              body { background: #0d1117; color: #e6edf3; }
              #argus-md h1, #argus-md h2, #argus-md th, #argus-md td, #argus-md hr { border-color: #3d444d; }
              #argus-md a { color: #4493f8; }
              #argus-md pre { background: #151b23; }
              #argus-md blockquote { color: #9198a1; border-color: #3d444d; }
            }`;
          document.head.appendChild(style);
          var article = document.createElement('article');
          article.id = 'argus-md';
          article.innerHTML = marked.parse(source);
          document.body.replaceChildren(article);
        })();
        """#
}
