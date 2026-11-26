import AppKit
import ArgusConfigKit
import ArgusSupport
import SwiftUI

/// A parsed `argus://diff?workspace=...&from=...&to=...` request — see `AppDelegate.handleDiffRequest`.
/// Field names match `DiffReviewWindow.open(worktreePath:base:head:agent:)`; `from`/`to` are only
/// the URL's (and the CLI's) external vocabulary.
private struct DiffReviewRequest {
    let workspace: String
    let base: String
    let head: String
}

/// A CLI request that needs `AppShellView`'s subscriptions and so may have to wait for it.
private enum PendingShellRequest {
    case diff(DiffReviewRequest)
    case addRepo(String)
    case web(url: URL, workspace: String)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set in `init()` — SwiftUI constructs the `@NSApplicationDelegateAdaptor`-owned delegate
    /// before evaluating any Scene/View, so this is reliably non-nil by the time `AppShellView`
    /// appears. Lets it signal readiness via a direct call (see `markAppShellReady`) instead of a
    /// `NotificationCenter` round trip, which would race `AppShellView.onAppear` against this
    /// class's own observer registration with no guaranteed ordering between them.
    static private(set) weak var current: AppDelegate?

    private var keyEventMonitor: Any?
    private var mouseEventMonitor: Any?
    private var awaitingLeader = false
    private var leaderTimer: Timer?

    override init() {
        super.init()
        AppDelegate.current = self
    }

    // MARK: - CLI-originated diff review (`argus diff` → `argus://diff`)

    /// Whether `AppShellView` has appeared (and so has its `.openDiffReviewForPath` subscription
    /// live) yet. A URL can arrive before that, in which case posting the notification would be
    /// silently dropped — so a request that arrives too early is buffered here and flushed by
    /// `markAppShellReady`.
    private var isAppShellReady = false
    private var pendingShellRequests: [PendingShellRequest] = []

    /// Handles `argus://<subcommand>` URLs from `script/argus` (or any other `open`-based
    /// caller). `diff`, `capture` and `add` are implemented today; unrecognized hosts are ignored so
    /// future subcommands can be added without breaking older callers.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "argus" {
            // Parsing/validation is `ArgusURLRequest.parse` (unit-tested); a rejected request —
            // unknown host, or a capture whose output path fails its checks — is dropped.
            guard case .success(let request) = ArgusURLRequest.parse(url) else { continue }
            switch request {
            case .diff(let workspace, let base, let head):
                handleDiffRequest(workspace: workspace, base: base, head: head)

            case .capture(let capture):
                handleCaptureRequest(capture)

            case .addRepo(let path):
                handleAddRepoRequest(path: path)

            case .web(let url, let workspace):
                deliver(.web(url: url, workspace: workspace))
            }
        }
    }

    private func handleDiffRequest(workspace: String, base: String, head: String) {
        guard workspace.hasPrefix("/"), FileManager.default.fileExists(atPath: workspace) else {
            showInvalidWorkspaceAlert(path: workspace)
            return
        }

        deliver(.diff(DiffReviewRequest(workspace: workspace, base: base, head: head)))
    }

    /// The scheme can be invoked by any local process, so `script/argus`'s own check isn't enough:
    /// `RepoScanner` only recognizes a repo whose `.git` is a directory (not a linked worktree's or
    /// submodule's `.git` file).
    private func handleAddRepoRequest(path: String) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path + "/.git", isDirectory: &isDir), isDir.boolValue else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Can't add repository"
            alert.informativeText = "\"\(path)\" isn't the root of a git repository."
            alert.runModal()
            return
        }
        deliver(.addRepo(path))
    }

    private func deliver(_ request: PendingShellRequest) {
        if isAppShellReady {
            post(request)
        } else {
            pendingShellRequests.append(request)
        }
    }

    private func post(_ request: PendingShellRequest) {
        switch request {
        case .diff(let diff):
            postDiffReviewRequest(diff)

        case .addRepo(let path):
            NotificationCenter.default.post(name: .addRepoForPath, object: nil, userInfo: ["path": path])

        case .web(let url, let workspace):
            NotificationCenter.default.post(
                name: .openWebForPath, object: nil, userInfo: ["url": url, "workspace": workspace])
        }
    }

    /// Called by `AppShellView.onAppear` — flushes any `argus://diff`/`argus://add` request that arrived before
    /// its `.openDiffReviewForPath` subscription existed to receive it.
    func markAppShellReady() {
        isAppShellReady = true
        let pending = pendingShellRequests
        pendingShellRequests = []
        pending.forEach(post)
    }

    private func postDiffReviewRequest(_ request: DiffReviewRequest) {
        NotificationCenter.default.post(
            name: .openDiffReviewForPath,
            object: nil,
            userInfo: ["workspace": request.workspace, "base": request.base, "head": request.head]
        )
    }

    /// A path that doesn't exist can't be diffed at all — surfaced here rather than left to the
    /// diff window, since there'd be nothing sensible to open it onto. A path that exists but
    /// isn't a git repo still opens the window and reports through its existing `loadError` UI.
    private func showInvalidWorkspaceAlert(path: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Can't open diff review"
        alert.informativeText = "\"\(path)\" isn't a valid absolute path."
        alert.runModal()
    }

    // MARK: - CLI-originated capture (`argus capture` → `argus://capture`)

    /// Unlike `handleDiffRequest`, this needs no app-shell-readiness gate: it targets Argus's own
    /// already-existing main window rather than opening new UI, and reports success/failure by
    /// writing to `output`/`output.error` on disk (`ScreenCaptureController`) rather than through
    /// a `NotificationCenter` round trip a SwiftUI view would need to be subscribed to receive.
    private func handleCaptureRequest(_ capture: ArgusURLRequest.Capture) {
        Task {
            switch capture.mode {
            case .screenshot:
                await ScreenCaptureController.shared.captureScreenshot(outputPath: capture.outputPath)

            case .video:
                await ScreenCaptureController.shared.captureVideo(
                    outputPath: capture.outputPath, duration: capture.duration)
            }
        }
    }

    func applicationDidFinishLaunching(_: Notification) {
        // The login-shell lookup spawns `dscl`; do that once, now, off the main thread, instead of
        // on the first pane creation.
        LoginShell.prewarm()
        installKeyEventMonitor()

        mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            NotificationCenter.default.post(name: .workspaceInteracted, object: nil)
            return event
        }
    }

    private func installKeyEventMonitor() {
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let char = event.charactersIgnoringModifiers?.lowercased()

            let config = ArgusConfigStore.shared.config

            // Leader key: enter leader mode, or pass through on double press (e.g. for nested tmux).
            if let chord = LeaderKey.parse(config.leaderKey),
                modifiers == Self.modifierFlags(from: chord.modifiers), char == chord.character
            {
                if self.awaitingLeader {
                    self.endLeaderMode()
                    return event
                }
                self.awaitingLeader = true
                LeaderModeState.shared.begin()
                self.leaderTimer?.invalidate()
                self.leaderTimer = Timer.scheduledTimer(
                    withTimeInterval: config.leaderTimeoutSeconds,
                    repeats: false
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.endLeaderMode() }
                }
                return nil
            }

            // Leader sequences (no modifier required on the second key)
            if self.awaitingLeader && modifiers.isEmpty {
                self.endLeaderMode()
                switch char.flatMap({ LeaderActionCatalog.target(forKey: $0, config: config) }) {
                case .action(let action):
                    NotificationCenter.default.post(name: action.notificationName, object: nil)
                    return nil

                case .popup(let id):
                    NotificationCenter.default.post(name: .openPopupTerminal, object: id)
                    return nil

                case nil:
                    break
                }
            }

            // ⌘⇧N as a direct shortcut for nvim (keeps the menu item working)
            if modifiers == [.command, .shift] && char == "n" {
                NotificationCenter.default.post(name: .openNvim, object: nil)
                return nil
            }

            NotificationCenter.default.post(name: .workspaceInteracted, object: nil)
            return event
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Fires before state restoration — wipe any saved window state so crash-recovery
        // replays don't create extra surfaces on the next launch.
        guard let bundleID = Bundle.main.bundleIdentifier,
            let libraryURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
        else { return }
        let savedStateURL =
            libraryURL
            .appendingPathComponent("Saved Application State/\(bundleID).savedState")
        try? FileManager.default.removeItem(at: savedStateURL)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows
                .first(where: { !($0 is NSPanel) })
                .map { $0.makeKeyAndOrderFront(nil) }
            sender.activate(ignoringOtherApps: true)
        }
        return false
    }

    // MARK: - Helpers

    private static func modifierFlags(from modifiers: Set<LeaderChord.Modifier>) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }

    private func endLeaderMode() {
        awaitingLeader = false
        leaderTimer?.invalidate()
        LeaderModeState.shared.end()
    }
}

@main
struct ArgusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Window("Argus", id: "main") {
            ContentView()
                .environmentObject(ArgusConfigStore.shared)
                .environmentObject(CodexUsageStore.shared)
                .environmentObject(ClaudeUsageStore.shared)
        }
        .defaultSize(width: 1200, height: 800)
        .windowStyle(.titleBar)
        // `argus://` URLs are handled by `AppDelegate.application(_:open:)`. Without this, SwiftUI also
        // treats each one as a request to open the scene and re-presents the window, which shows as
        // the whole window fading out and back in on every `argus diff`/`argus web`.
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(after: .windowArrangement) {
                Button("Open nvim") {
                    NotificationCenter.default.post(name: .openNvim, object: nil)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(after: .textEditing) {
                Button("Command Palette") {
                    NotificationCenter.default.post(name: .openCommandPalette, object: nil)
                }
                .keyboardShortcut("k", modifiers: [.command])
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .openSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }
        }

        Window("Settings", id: "settings") {
            SettingsRootView()
                .environmentObject(ArgusConfigStore.shared)
                .environmentObject(CodexUsageStore.shared)
                .environmentObject(ClaudeUsageStore.shared)
        }
        .defaultSize(width: 540, height: 460)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])
    }
}
