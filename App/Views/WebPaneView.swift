import SwiftUI
import WebKit

/// The detail area's right column: a slim toolbar (back/forward/reload, address field, open in
/// browser, close) above the worktree's `WKWebView`.
struct WebPaneView: View {
    @ObservedObject var navigator: WebPaneNavigator
    var onClose: () -> Void
    @State private var address = ""
    @FocusState private var addressFocused: Bool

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

    private func button(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless)
            .disabled(!enabled)
            .help(help)
    }
}

/// Hosts an existing, store-owned `WKWebView` — never creates one, so the page survives the
/// column being re-rendered or the worktree being switched away and back.
private struct WebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context _: Context) -> WKWebView { webView }
    func updateNSView(_: WKWebView, context _: Context) {}
}
