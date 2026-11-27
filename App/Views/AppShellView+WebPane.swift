import AppKit
import ArgusConfigKit
import ArgusSupport
import SwiftUI

/// Wiring between terminal link clicks (`TerminalLinkRouter`, in GhosttyBridge) and the in-app web
/// view. Lives outside `AppShellView` to keep that file under SwiftLint's length limit.
@MainActor
enum WebPaneLinkRouter {
    /// Routes `http(s)` link clicks to `selected`'s web view. `AppShellView` is a struct, so the
    /// selection and setting are captured by value and this is re-called whenever either changes.
    static func install(webPane: WebPaneStore, enabled: Bool) {
        TerminalLinkRouter.handler = { url, forceExternal in
            guard enabled, !forceExternal,
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
            else { return false }
            webPane.open(url)
            return true
        }
    }
}

extension View {
    /// Installs the link router for the selected worktree, handles leader `b` (toggle the column) and
    /// closes the web views of worktrees whose panes were released.
    func webPaneRouting() -> some View {
        modifier(WebPaneRouting())
    }
}

private struct WebPaneRouting: ViewModifier {
    @EnvironmentObject private var configStore: ArgusConfigStore

    func body(content: Content) -> some View {
        content
            .onAppear(perform: install)
            .onChange(of: configStore.config.openLinksInApp) { _, _ in install() }
            .onReceive(NotificationCenter.default.publisher(for: .openWebForPath)) { notification in
                guard let url = notification.userInfo?["url"] as? URL else { return }
                openFromCLI(url)
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleWebPane)) { _ in
                WebPaneStore.shared.toggle()
            }
    }

    /// `argus web`: opens `url` as a tab of the shared web column. The caller's workspace no longer
    /// matters, and the selection is deliberately left alone so a background agent can't yank the
    /// user away; the column just appears.
    private func openFromCLI(_ url: URL) {
        // `file:` URLs come from any local process: only a plain file that exists (symlinks followed,
        // directories refused) is shown, so this can't be aimed at a folder listing.
        var isDirectory: ObjCBool = false
        if url.isFileURL,
            !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) || isDirectory.boolValue
        {
            warn("\"\(url.path)\" isn't a file Argus can show.")
            return
        }
        WebPaneStore.shared.open(url)
    }

    private func warn(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Can't open the web view"
        alert.informativeText = message
        alert.runModal()
    }

    private func install() {
        WebPaneLinkRouter.install(webPane: .shared, enabled: configStore.config.openLinksInApp)
    }
}
