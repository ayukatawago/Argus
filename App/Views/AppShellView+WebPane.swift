import ArgusConfigKit
import SwiftUI

/// Wiring between terminal link clicks (`TerminalLinkRouter`, in GhosttyBridge) and the in-app web
/// view. Lives outside `AppShellView` to keep that file under SwiftLint's length limit.
@MainActor
enum WebPaneLinkRouter {
    /// Routes `http(s)` link clicks to `selected`'s web view. `AppShellView` is a struct, so the
    /// selection and setting are captured by value and this is re-called whenever either changes.
    static func install(webPane: WebPaneStore, selected: String?, enabled: Bool) {
        TerminalLinkRouter.handler = { url, forceExternal in
            guard enabled, !forceExternal, let selected,
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
            else { return false }
            webPane.open(url, worktreeID: selected)
            return true
        }
    }
}

extension View {
    /// Installs the link router for the selected worktree, handles leader `b` (toggle the column) and
    /// closes the web views of worktrees whose panes were released.
    func webPaneRouting(selectedWorktreeID: String?, activeIDs: Set<String>) -> some View {
        modifier(WebPaneRouting(selectedWorktreeID: selectedWorktreeID, activeIDs: activeIDs))
    }
}

private struct WebPaneRouting: ViewModifier {
    @EnvironmentObject private var configStore: ArgusConfigStore
    let selectedWorktreeID: String?
    let activeIDs: Set<String>

    func body(content: Content) -> some View {
        content
            .onAppear(perform: install)
            .onChange(of: selectedWorktreeID) { _, _ in install() }
            .onChange(of: configStore.config.openLinksInApp) { _, _ in install() }
            .onChange(of: activeIDs) { _, ids in WebPaneStore.shared.prune(keeping: ids) }
            .onReceive(NotificationCenter.default.publisher(for: .toggleWebPane)) { _ in
                guard let selectedWorktreeID else { return }
                WebPaneStore.shared.toggle(worktreeID: selectedWorktreeID)
            }
    }

    private func install() {
        WebPaneLinkRouter.install(
            webPane: .shared, selected: selectedWorktreeID, enabled: configStore.config.openLinksInApp)
    }
}
