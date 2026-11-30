import AppKit
import WebKit

/// A browser-style shortcut the web view claims while it (or one of its subviews) has focus.
enum WebShortcut {
    case back, forward, hardReload, find, zoomIn, zoomOut, zoomReset, closeTab, newTab
}

/// `WKWebView` that intercepts browser shortcuts before the main menu sees them. Scoped to the web view
/// having focus, so e.g. Cmd+W still closes the window from a terminal pane. Returning false from
/// `onShortcut` lets the event fall through.
final class ArgusWebView: WKWebView {
    var onShortcut: ((WebShortcut) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let shortcut = Self.shortcut(for: event), onShortcut?(shortcut) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    private static let commandKeys: [String: WebShortcut] = [
        "[": .back, "]": .forward, "f": .find, "=": .zoomIn, "+": .zoomIn, "-": .zoomOut, "0": .zoomReset,
        "w": .closeTab, "t": .newTab,
    ]

    static func shortcut(for event: NSEvent) -> WebShortcut? {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        if flags == [.command] { return commandKeys[key] }
        if flags == [.command, .shift] { return key == "r" ? .hardReload : (key == "=" || key == "+" ? .zoomIn : nil) }
        return nil
    }
}
