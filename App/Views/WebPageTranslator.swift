import ArgusConfigKit
import ArgusSupport
import Foundation
import HeadlessAgentKit
import WebKit

/// AI page translation for one web view: the page script collects text blocks, the worktree's
/// default agent (a lightweight model, run headless) translates them in batches, and each result is
/// inserted under its original block in a light-green box.
@MainActor
final class WebPageTranslator: ObservableObject {
    enum State: Equatable {
        case off
        case translating(done: Int, total: Int)
        case translated
        case failed(String)
    }

    struct Settings: Sendable {
        var agent: AgentSelection
        var model: String
        var targetLanguage: String
    }

    @Published private(set) var state: State = .off
    weak var webView: WKWebView?
    private var settings: Settings?
    private var task: Task<Void, Never>?
    /// The page's DOM changed (popup, lazy content, SPA route) while a run was in flight.
    private var rescanPending = false
    private static let concurrency = 3
    static let messageName = "argusTranslate"

    /// Translation stays on across navigations until the user turns it off.
    var isActive: Bool { state != .off }

    /// Registers the page's DOM-change notifications on a web view's content controller.
    func install(on controller: WKUserContentController) {
        controller.add(DOMChangeHandler(translator: self), name: Self.messageName)
        // Child frames (iframes) can't be reached from the main frame's script, so each announces
        // itself and gets its own script run, addressed through its `WKFrameInfo`.
        let announce = """
            if (window !== window.top) {
              window.__argusFrameToken = window.__argusFrameToken || String(Math.random()).slice(2);
              window.webkit.messageHandlers.\(Self.messageName).postMessage(window.__argusFrameToken);
            }
            """
        controller.addUserScript(
            WKUserScript(source: announce, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
    }

    /// A child frame that announced itself: `index` namespaces its segment ids (the main frame is 0).
    private struct ChildFrame {
        let index: Int
        var info: WKFrameInfo
    }
    private var frames: [String: ChildFrame] = [:]
    private var nextFrameIndex = 1
    private static let idStride = 1_000_000

    fileprivate func frameAnnounced(token: String, info: WKFrameInfo) {
        if let existing = frames[token] {
            frames[token] = ChildFrame(index: existing.index, info: info)
        } else {
            frames[token] = ChildFrame(index: nextFrameIndex, info: info)
            nextFrameIndex += 1
        }
        domDidChange()
    }

    func start(_ settings: Settings) {
        self.settings = settings
        task?.cancel()
        rescanPending = false
        state = .translating(done: 0, total: 0)
        task = Task { await runLoop(settings) }
    }

    /// The page script saw new or changed content: translate just that, once any current run ends.
    fileprivate func domDidChange() {
        guard isActive, let settings else { return }
        if task != nil {
            rescanPending = true
            return
        }
        task = Task { await runLoop(settings) }
    }

    private func runLoop(_ settings: Settings) async {
        repeat {
            rescanPending = false
            await run(settings)
        } while rescanPending && !Task.isCancelled
        if !Task.isCancelled { task = nil }
    }

    /// Back to the original text: cancels running agents and removes the inserted translations.
    func stop() {
        cancel()
        state = .off
        settings = nil
        rescanPending = false
        let infos = frames.values.map(\.info)
        Task {
            _ = try? await webView?.evaluateJavaScript(Self.script + ";__argusTranslate.clear()")
            for info in infos {
                _ = try? await webView?.evaluateJavaScript(
                    Self.script + ";__argusTranslate.clear()", in: info, contentWorld: .page)
            }
        }
    }

    /// Cancels in-flight runs without touching the page (the web view is going away).
    func cancel() {
        task?.cancel()
        task = nil
    }

    /// A new page finished loading while translation is on.
    func pageDidLoad() {
        guard isActive, let settings else { return }
        start(settings)
    }

    private final class DOMChangeHandler: NSObject, WKScriptMessageHandler {
        weak var translator: WebPageTranslator?
        init(translator: WebPageTranslator) { self.translator = translator }
        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated {
                if let token = message.body as? String, !message.frameInfo.isMainFrame {
                    translator?.frameAnnounced(token: token, info: message.frameInfo)
                } else {
                    translator?.domDidChange()
                }
            }
        }
    }

    // MARK: - Run

    private func run(_ settings: Settings) async {
        guard let webView else { return }
        let segments = await collect(from: webView)
        if Task.isCancelled { return }
        guard !segments.isEmpty else {
            state = .translated
            return
        }
        let batches = PageTranslation.batches(segments)
        var done = 0
        var firstError: String?
        var inserted = 0
        state = .translating(done: 0, total: segments.count)

        await withTaskGroup(of: BatchResult.self) { group in
            var iterator = batches.makeIterator()
            func addNext() {
                guard let batch = iterator.next() else { return }
                group.addTask { await Self.translate(batch, settings: settings) }
            }
            for _ in 0..<Self.concurrency { addNext() }
            for await result in group {
                if Task.isCancelled { group.cancelAll(); break }
                done += result.count
                inserted += result.translations.count
                if firstError == nil { firstError = result.error }
                await insert(result.translations, into: webView)
                state = .translating(done: done, total: segments.count)
                addNext()
            }
        }
        if Task.isCancelled { return }
        if inserted == 0, let firstError {
            state = .failed(firstError)
        } else {
            state = .translated
        }
    }

    private struct BatchResult: Sendable {
        let count: Int
        let translations: [Int: String]
        let error: String?
    }

    private static func translate(_ batch: [TranslationSegment], settings: Settings) async -> BatchResult {
        let agent = HeadlessAgent(
            kind: settings.agent == .codex ? .codex : .claude,
            model: settings.model, skipGitRepoCheck: true)
        let runner = AgentRunner(agent: agent, workingDirectory: workingDirectory())
        let prompt = PageTranslation.prompt(for: batch, targetLanguage: settings.targetLanguage)
        var text = ""
        var failure: String?
        for await event in runner.run(prompt: prompt, mode: .reply, resumingSessionID: nil) {
            switch event {
            case .text(let chunk): text += chunk + "\n"
            case .failed(let message): failure = message
            case .sessionID, .finished: break
            }
        }
        let parsed = PageTranslation.parseResponse(text)
        let wanted = Set(batch.map(\.id))
        let translations = parsed.filter { wanted.contains($0.key) }
        let error = translations.isEmpty ? (failure ?? "The agent returned no translation.") : nil
        return BatchResult(count: batch.count, translations: translations, error: error)
    }

    /// An empty folder of our own, so no project instructions (CLAUDE.md/AGENTS.md) are loaded and
    /// there's no repo for page text to act on.
    private static func workingDirectory() -> String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let directory = (base ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("argus/translate", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.path
    }

    // MARK: - Page bridge

    private func collect(from webView: WKWebView) async -> [TranslationSegment] {
        let call = ";__argusTranslate.observe();__argusTranslate.collect()"
        var all = await collectFrame(webView, frame: nil, index: 0, call: call)
        for (token, child) in frames {
            let info = child.info
            guard
                let segments = await collectFrame(webView, frame: info, index: child.index, call: call, optional: true)
            else {
                frames[token] = nil  // the frame is gone
                continue
            }
            all += segments
        }
        return all
    }

    private func collectFrame(
        _ webView: WKWebView, frame: WKFrameInfo?, index: Int, call: String
    ) async -> [TranslationSegment] {
        await collectFrame(webView, frame: frame, index: index, call: call, optional: false) ?? []
    }

    /// `nil` only when `optional` and the frame can no longer run script.
    private func collectFrame(
        _ webView: WKWebView, frame: WKFrameInfo?, index: Int, call: String, optional: Bool
    ) async -> [TranslationSegment]? {
        let result: Any?
        do {
            result = try await evaluate(Self.script + call, in: frame, of: webView)
        } catch {
            return optional ? nil : []
        }
        guard let json = result as? String, let data = json.data(using: .utf8),
            let decoded = try? JSONDecoder().decode([TranslationSegment].self, from: data)
        else { return [] }
        return decoded.map { TranslationSegment(id: $0.id + index * Self.idStride, text: $0.text) }
    }

    private func evaluate(_ source: String, in frame: WKFrameInfo?, of webView: WKWebView) async throws -> Any? {
        if let frame {
            return try await webView.evaluateJavaScript(source, in: frame, contentWorld: .page)
        }
        return try await webView.evaluateJavaScript(source)
    }

    private func insert(_ translations: [Int: String], into webView: WKWebView) async {
        guard !translations.isEmpty else { return }
        var byFrame: [Int: [String: String]] = [:]
        for (id, text) in translations {
            byFrame[id / Self.idStride, default: [:]][String(id % Self.idStride)] = text
        }
        for (index, object) in byFrame {
            guard let data = try? JSONSerialization.data(withJSONObject: object),
                let json = String(data: data, encoding: .utf8)
            else { continue }
            let source = "\(Self.script);__argusTranslate.insertAll(\(json))"
            let frame = index == 0 ? nil : frames.values.first { $0.index == index }?.info
            if index != 0 && frame == nil { continue }
            _ = try? await evaluate(source, in: frame, of: webView)
        }
    }

}

extension WebPageTranslator {
    /// Idempotent: safe to evaluate before every call.
    static let script = """
        (function () {
          if (window.__argusTranslate) return;
          var BLOCKS = 'p,li,h1,h2,h3,h4,h5,h6,td,th,dt,dd,blockquote,figcaption,summary,div';
          var SKIP = 'script,style,noscript,pre,code,textarea,input,select,svg,' +
            '[contenteditable="true"],.argus-translation';
          var nextId = 1;
          var byId = {};
          var texts = {};   // id -> text last sent for translation
          var counts = {};  // id -> times (re)collected, caps live-updating text
          var observer = null;
          var style = document.createElement('style');
          style.textContent = '.argus-translation{display:block;margin:2px 0;padding:2px 6px;border-radius:4px;' +
            'background:#e3f5e1;color:inherit;font-size:inherit;}' +
            '@media (prefers-color-scheme: dark){.argus-translation{background:#1f3a24;}}';
          document.documentElement.appendChild(style);

          function ownText(el) {
            var clone = el.cloneNode(true);
            clone.querySelectorAll('.argus-translation').forEach(function (n) { n.remove(); });
            return (clone.textContent || '').replace(/\\s+/g, ' ').trim();
          }
          function eligible(el) {
            if (el.closest(SKIP)) return false;
            if (el.querySelector(BLOCKS)) return false; // only leaf blocks
            var rect = el.getBoundingClientRect();
            return rect.width > 0 && rect.height > 0 && getComputedStyle(el).visibility !== 'hidden';
          }
          window.__argusTranslate = {
            collect: function () {
              var vh = window.innerHeight;
              var near = [], far = [];
              document.querySelectorAll(BLOCKS).forEach(function (el) {
                if (!eligible(el)) return;
                var text = ownText(el);
                if (text.length < 2 || !/\\p{L}/u.test(text)) return;
                var id = el.getAttribute('data-argus-tr-id');
                if (id && texts[id] === text) return; // unchanged since last pass
                if (id) {
                  if ((counts[id] || 0) >= 3) return; // live-updating text: stop re-translating
                  el.querySelectorAll(':scope > .argus-translation').forEach(function (n) { n.remove(); });
                } else {
                  id = String(nextId++);
                  el.setAttribute('data-argus-tr-id', id);
                }
                texts[id] = text;
                counts[id] = (counts[id] || 0) + 1;
                byId[id] = el;
                var top = el.getBoundingClientRect().top;
                var item = { id: Number(id), text: text.slice(0, 2000) };
                (top > -vh && top < vh * 2 ? near : far).push(item);
              });
              return JSON.stringify(near.concat(far));
            },
            observe: function () {
              if (observer || !document.body) return;
              function ours(node) {
                var el = node.nodeType === 1 ? node : node.parentElement;
                return !!(el && el.closest && el.closest('.argus-translation'));
              }
              var timer = null, last = 0;
              function notify() {
                timer = null;
                last = Date.now();
                window.webkit.messageHandlers.argusTranslate.postMessage(1);
              }
              observer = new MutationObserver(function (muts) {
                var relevant = muts.some(function (m) {
                  if (ours(m.target)) return false;
                  if (m.type !== 'childList') return true;
                  var nodes = Array.from(m.addedNodes).concat(Array.from(m.removedNodes));
                  return nodes.length === 0 || nodes.some(function (n) { return !ours(n); });
                });
                if (!relevant || timer) return;
                timer = setTimeout(notify, Math.max(500, 1500 - (Date.now() - last)));
              });
              observer.observe(document.body, {
                childList: true, subtree: true, characterData: true,
                attributes: true,
                attributeFilter: ['class', 'style', 'hidden', 'open', 'aria-hidden', 'aria-expanded']
              });
            },
            insertAll: function (map) {
              Object.keys(map).forEach(function (id) {
                var el = byId[id];
                if (!el || !el.isConnected || el.querySelector(':scope > .argus-translation')) return;
                var box = document.createElement('span');
                box.className = 'argus-translation';
                box.textContent = map[id];
                el.appendChild(box);
              });
            },
            clear: function () {
              document.querySelectorAll('.argus-translation').forEach(function (n) { n.remove(); });
              document.querySelectorAll('[data-argus-tr-id]').forEach(function (n) {
                n.removeAttribute('data-argus-tr-id');
              });
              byId = {};
              texts = {};
              counts = {};
              if (observer) { observer.disconnect(); observer = null; }
            }
          };
        })()
        """
}
