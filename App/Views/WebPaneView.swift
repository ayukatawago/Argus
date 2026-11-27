import ArgusConfigKit
import SwiftUI
import WebKit

/// The detail area's right column: a slim toolbar (back/forward/reload, address field, open in
/// browser, close) above the worktree's `WKWebView`.
struct WebPaneView: View {
    @ObservedObject var navigator: WebPaneNavigator
    @ObservedObject private var translator: WebPageTranslator
    var translateAgent: AgentSelection
    var translation: ArgusConfig.WebTranslation
    var onClose: () -> Void
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    init(
        navigator: WebPaneNavigator, translateAgent: AgentSelection, translation: ArgusConfig.WebTranslation,
        onClose: @escaping () -> Void
    ) {
        self.navigator = navigator
        _translator = ObservedObject(wrappedValue: navigator.translator)
        self.translateAgent = translateAgent
        self.translation = translation
        self.onClose = onClose
    }

    private static var barHeight: CGFloat { 32 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                button("chevron.left", help: "Back", enabled: navigator.canGoBack) { navigator.webView.goBack() }
                button("chevron.right", help: "Forward", enabled: navigator.canGoForward) {
                    navigator.webView.goForward()
                }
                button(
                    navigator.isLoading ? "xmark" : "arrow.clockwise",
                    help: navigator.isLoading ? "Stop" : "Reload", enabled: true
                ) {
                    if navigator.isLoading { navigator.webView.stopLoading() } else { navigator.webView.reload() }
                }
                TextField("Enter URL", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .focused($addressFocused)
                    .onSubmit {
                        if let url = WebPaneNavigator.url(fromInput: address) { navigator.load(url) }
                    }
                translateButton
                button("safari", help: "Open in default browser", enabled: navigator.url != nil) {
                    if let url = navigator.url { NSWorkspace.shared.open(url) }
                }
                button("xmark.circle", help: "Close web view", enabled: true, action: onClose)
            }
            .padding(.horizontal, 6)
            .frame(height: Self.barHeight)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            WebViewRepresentable(webView: navigator.webView)
        }
        .onAppear { address = navigator.url?.absoluteString ?? "" }
        .onReceive(navigator.$url) { url in
            // Don't clobber what the user is typing.
            if !addressFocused { address = url?.absoluteString ?? "" }
        }
    }

    @ViewBuilder
    private var translateButton: some View {
        if case .translating(let done, let total) = translator.state {
            ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 16, height: 16)
                .help("Translating… \(done)/\(total)")
        }
        let failure: String? = if case .failed(let message) = translator.state { message } else { nil }
        Button {
            if translator.isActive {
                translator.stop()
            } else {
                translator.start(
                    .init(
                        agent: translateAgent, model: translation.model(for: translateAgent),
                        targetLanguage: translation.targetLanguage))
            }
        } label: {
            Image(systemName: "character.bubble")
                .foregroundStyle(failure != nil ? Color.red : translator.isActive ? Color.green : Color.primary)
        }
        .buttonStyle(.borderless)
        .disabled(navigator.url == nil)
        .help(failure ?? (translator.isActive ? "Show original" : "Translate page to \(translation.targetLanguage)"))
    }

    private func button(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .disabled(!enabled)
            .help(help)
    }
}

/// The shared column: tab bar above the active tab's toolbar + page.
struct WebColumnView: View {
    @ObservedObject var store: WebPaneStore
    var translateAgent: AgentSelection
    var translation: ArgusConfig.WebTranslation

    var body: some View {
        VStack(spacing: 0) {
            WebTabBarView(store: store)
            if let tabID = store.activeTabID, let navigator = store.activeNavigator {
                WebPaneView(
                    navigator: navigator, translateAgent: translateAgent, translation: translation,
                    onClose: store.hide
                )
                .id(tabID)
            } else {
                Spacer()
            }
        }
    }
}

/// The detail area: `content` (always the HStack's first child, so showing the column never changes
/// its identity and the terminals are only resized, not rebuilt) plus the shared web column.
struct DetailWithWebColumn<Content: View>: View {
    @ObservedObject var store: WebPaneStore
    var translateAgent: AgentSelection
    var translation: ArgusConfig.WebTranslation
    @ViewBuilder var content: Content

    private static var minWebWidth: CGFloat { 280 }
    /// What the shell + agent panes need (each has a 200pt minimum).
    private static var minLayoutWidth: CGFloat { 400 }

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                content
                if store.isVisible {
                    WebPaneDivider(
                        width: Binding(
                            get: { webWidth(in: geometry.size.width) }, set: { store.widthOverride = $0 }),
                        range: Self.minWebWidth...maxWebWidth(in: geometry.size.width)
                    )
                    WebColumnView(store: store, translateAgent: translateAgent, translation: translation)
                        .frame(width: webWidth(in: geometry.size.width))
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: store.isVisible)
        }
        .clipped()
    }

    private func webWidth(in total: CGFloat) -> CGFloat {
        let wanted = store.widthOverride ?? (total - WebPaneDivider.thickness) / 2
        return min(max(wanted, Self.minWebWidth), maxWebWidth(in: total))
    }

    private func maxWebWidth(in total: CGFloat) -> CGFloat {
        max(Self.minWebWidth, total - Self.minLayoutWidth)
    }
}

/// Hosts an existing, store-owned `WKWebView` — never creates one, so the page survives the
/// column being re-rendered or the worktree being switched away and back.
private struct WebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context _: Context) -> WKWebView { webView }
    func updateNSView(_: WKWebView, context _: Context) {}
}

/// The drag handle between the layout and the web view column. Dragging left widens the column.
///
/// A real AppKit view that owns its own 7pt of layout space, rather than a SwiftUI gesture on an
/// overlay: the terminals and the web view are `NSView`s, and AppKit hit-testing hands them every
/// point of an overlay that spills past the divider's frame, leaving a ~1pt grab area. Cursor rects
/// also replace `NSCursor.push`/`pop`, which stuck when the column closed under the pointer.
struct WebPaneDivider: View {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>
    @State private var widthAtDragStart: CGFloat = 0

    static var thickness: CGFloat { 7 }

    var body: some View {
        DividerHandle(
            onBegin: { widthAtDragStart = width },
            onDrag: { delta in
                width = min(max(widthAtDragStart - delta, range.lowerBound), range.upperBound)
            }
        )
        .frame(width: Self.thickness)
    }
}

private struct DividerHandle: NSViewRepresentable {
    var onBegin: () -> Void
    /// Horizontal distance dragged since the mouse went down (right is positive).
    var onDrag: (CGFloat) -> Void

    func makeNSView(context _: Context) -> HandleView { HandleView() }

    func updateNSView(_ view: HandleView, context _: Context) {
        view.onBegin = onBegin
        view.onDrag = onDrag
    }

    final class HandleView: NSView {
        var onBegin: () -> Void = {}
        var onDrag: (CGFloat) -> Void = { _ in }
        private var startX: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }

        override func draw(_: NSRect) {
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
        }

        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
            onBegin()
        }

        override func mouseDragged(with event: NSEvent) {
            onDrag(event.locationInWindow.x - startX)
        }
    }
}
