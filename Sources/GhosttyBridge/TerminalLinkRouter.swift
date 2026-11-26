import AppKit

/// Where a terminal link click goes. GhosttyBridge can't import `App/`, so the app installs a
/// `handler` that may claim the URL (show it in the in-app web view); otherwise — no handler, the
/// handler declines, or Shift is held — it goes to the default browser as before.
@MainActor
public enum TerminalLinkRouter {
    /// Installed by `App/`. Arguments: the URL and whether the user asked for the external browser
    /// (Shift held). Return true if the URL was handled.
    public static var handler: ((URL, _ forceExternal: Bool) -> Bool)?

    static func open(_ url: URL, modifiers: NSEvent.ModifierFlags) {
        if handler?(url, modifiers.contains(.shift)) == true { return }
        NSWorkspace.shared.open(url)
    }
}
