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
            .onReceive(NotificationCenter.default.publisher(for: .openWebForPath)) { notification in
                guard let url = notification.userInfo?["url"] as? URL,
                    let workspace = notification.userInfo?["workspace"] as? String
                else { return }
                openFromCLI(url, workspace: workspace)
            }
            .onReceive(NotificationCenter.default.publisher(for: .toggleWebPane)) { _ in
                guard let selectedWorktreeID else { return }
                WebPaneStore.shared.toggle(worktreeID: selectedWorktreeID)
            }
    }

    /// `argus web`: shows `url` in the web view of the worktree `workspace` sits in. Only worktrees
    /// Argus already has panes open for qualify — like `argus add`, a CLI request must not spawn a
    /// shell/agent for a worktree nobody opened — and it deliberately doesn't switch the selection,
    /// so an agent in a background worktree can't yank the user away; the column is there when they
    /// next visit it.
    private func openFromCLI(_ url: URL, workspace: String) {
        guard let worktreeID = WorktreePathMatcher.owner(of: workspace, among: activeIDs) else {
            warn("\"\(workspace)\" isn't in a worktree Argus has open. Open it in Argus first.")
            return
        }
        // `file:` URLs come from any local process: only a plain file that exists (symlinks followed,
        // directories refused) is shown, so this can't be aimed at a folder listing.
        var isDirectory: ObjCBool = false
        if url.isFileURL,
            !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) || isDirectory.boolValue
        {
            warn("\"\(url.path)\" isn't a file Argus can show.")
            return
        }
        WebPaneStore.shared.open(url, worktreeID: worktreeID)
    }

    private func warn(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Can't open the web view"
        alert.informativeText = message
        alert.runModal()
    }

    private func install() {
        WebPaneLinkRouter.install(
            webPane: .shared, selected: selectedWorktreeID, enabled: configStore.config.openLinksInApp)
    }
}
