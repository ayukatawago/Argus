import AgentStateKit
import AppKit
import ArgusConfigKit
import SwiftUI

struct WorktreeContentView: View {
    @EnvironmentObject private var configStore: ArgusConfigStore
    var layout: WindowLayout
    @ObservedObject var shellHost: TerminalHost
    @ObservedObject var claudeHost: TerminalHost
    @ObservedObject var codexHost: TerminalHost
    @ObservedObject var tabsStore: TerminalTabsStore
    @ObservedObject var agentTabs: AgentTabsStore
    @ObservedObject var agentBus: AgentStateBus
    @ObservedObject private var webPane = WebPaneStore.shared
    var worktreePath: String
    /// The worktree's default agent, which also does the web view's page translation.
    var translateAgent: AgentSelection = .claude
    var onShellActivated: () -> Void = {}
    var onAgentActivated: (PaneRole) -> Void = { _ in }

    /// Width the user dragged the web view column to, kept across open/close. Nil until they drag:
    /// the column then opens at half the detail area (see `webWidth(in:)`).
    @State private var draggedWebWidth: CGFloat?

    private static var minWebWidth: CGFloat { 280 }
    /// What the shell + agent panes need (each has a 200pt minimum).
    private static var minLayoutWidth: CGFloat { 400 }

    /// The layout is always the HStack's first child, so opening the web view never changes its
    /// identity: SwiftUI used to rebuild it (and with it every `TerminalHostView`, which pulls the
    /// terminals out of the window and blanks them for a frame) whenever the column appeared. Now
    /// the terminals are only resized while the column slides in.
    var body: some View {
        let worktreeID = agentTabs.worktreeID
        let isOpen = worktreeID.map(webPane.isOpen) ?? false
        GeometryReader { geometry in
            HStack(spacing: 0) {
                layoutBody
                if isOpen, let worktreeID {
                    WebPaneDivider(
                        width: Binding(
                            get: { webWidth(in: geometry.size.width) }, set: { draggedWebWidth = $0 }),
                        range: Self.minWebWidth...maxWebWidth(in: geometry.size.width)
                    )
                    WebPaneView(
                        navigator: webPane.navigator(for: worktreeID), translateAgent: translateAgent,
                        translation: configStore.config.webTranslation
                    ) {
                        webPane.close(worktreeID: worktreeID)
                    }
                    .frame(width: webWidth(in: geometry.size.width))
                    .transition(.move(edge: .trailing))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: isOpen)
        }
        .clipped()
    }

    /// The dragged width, or an even split with the layout (minus the divider) before any drag —
    /// always kept within what both sides can show.
    private func webWidth(in total: CGFloat) -> CGFloat {
        let wanted = draggedWebWidth ?? (total - WebPaneDivider.thickness) / 2
        return min(max(wanted, Self.minWebWidth), maxWebWidth(in: total))
    }

    private func maxWebWidth(in total: CGFloat) -> CGFloat {
        max(Self.minWebWidth, total - Self.minLayoutWidth)
    }

    @ViewBuilder
    private var layoutBody: some View {
        switch layout {
        case .terminalAgent:
            terminalAgentLayout

        case .agentsOverTerminal:
            agentsOverTerminalLayout
        }
    }

    // MARK: - Layout variants

    /// Left: terminal. Right: the agent view (its own tabs, full-width or split — see
    /// `AgentPaneView`).
    @ViewBuilder
    private var terminalAgentLayout: some View {
        HSplitView {
            shellPane
                .frame(minWidth: 200)
            agentPane
                .frame(minWidth: 200)
        }
    }

    /// Top: the agent view. Bottom: full-width terminal. The split starts at the saved ratio
    /// (70/30 by default); the divider remains user-draggable and the new position is saved.
    @ViewBuilder
    private var agentsOverTerminalLayout: some View {
        RatioVSplitView(
            topFraction: configStore.config.clampedAgentsOverTerminalRatio,
            onRatioChange: { ratio in
                configStore.config.agentsOverTerminalRatio = ratio
                configStore.save()
            },
            top: { agentPane },
            bottom: { shellPane }
        )
    }

    private var agentPane: some View {
        AgentPaneView(
            agentTabs: agentTabs,
            agentBus: agentBus,
            claudeHost: claudeHost,
            codexHost: codexHost,
            worktreePath: worktreePath,
            onActivated: onAgentActivated
        )
    }

    /// The shell column: its tmux windows as a tab bar, above the terminal itself. Extracted so
    /// both layouts pick up the bar from one place. The focus border deliberately stays scoped to
    /// the terminal, not the tab bar above it.
    @ViewBuilder
    private var shellPane: some View {
        VStack(spacing: 0) {
            TerminalTabBarView(store: tabsStore, onActivate: activateShell)
            TerminalHostView(host: shellHost)
                .focusBorder(isFocused: shellHost.hasFocus)
        }
    }

    private func activateShell() {
        onShellActivated()
        shellHost.focusActiveTerminal()
    }
}

/// A vertical split view whose divider starts at a fixed fraction of the available height.
/// Plain SwiftUI `VSplitView` always starts at an even 50/50 split regardless of frame hints,
/// so the initial position is set here by driving `NSSplitView` directly.
private struct RatioVSplitView<Top: View, Bottom: View>: NSViewRepresentable {
    let topFraction: CGFloat
    /// Called (debounced) with the new top-pane fraction after the user moves the divider.
    let onRatioChange: (Double) -> Void
    let top: Top
    let bottom: Bottom

    private static var minPaneHeight: CGFloat { 120 }

    init(
        topFraction: CGFloat, onRatioChange: @escaping (Double) -> Void = { _ in },
        @ViewBuilder top: () -> Top, @ViewBuilder bottom: () -> Bottom
    ) {
        self.topFraction = topFraction
        self.onRatioChange = onRatioChange
        self.top = top()
        self.bottom = bottom()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(topFraction: topFraction, onRatioChange: onRatioChange)
    }

    func makeNSView(context: Context) -> NSSplitView {
        let splitView = NSSplitView()
        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.delegate = context.coordinator

        let topHost = NSHostingView(rootView: top)
        let bottomHost = NSHostingView(rootView: bottom)
        context.coordinator.topHost = topHost
        context.coordinator.bottomHost = bottomHost
        splitView.addArrangedSubview(topHost)
        splitView.addArrangedSubview(bottomHost)
        return splitView
    }

    func updateNSView(_: NSSplitView, context: Context) {
        context.coordinator.onRatioChange = onRatioChange
        context.coordinator.topHost?.rootView = top
        context.coordinator.bottomHost?.rootView = bottom
    }

    final class Coordinator: NSObject, NSSplitViewDelegate {
        let topFraction: CGFloat
        /// Refreshed on every `updateNSView`: SwiftUI hands over a new closure each render, and the
        /// one captured at creation would keep writing through stale state.
        var onRatioChange: (Double) -> Void
        var topHost: NSHostingView<Top>?
        var bottomHost: NSHostingView<Bottom>?
        private var didSetInitialPosition = false
        private var pendingSave: DispatchWorkItem?
        private lazy var lastReportedRatio = Double(topFraction)

        init(topFraction: CGFloat, onRatioChange: @escaping (Double) -> Void) {
            self.topFraction = topFraction
            self.onRatioChange = onRatioChange
        }

        /// Fires for the initial placement too, hence the `didSetInitialPosition` guard; the write
        /// is debounced so a drag saves once when it settles rather than on every frame.
        func splitViewDidResizeSubviews(_ notification: Notification) {
            guard didSetInitialPosition, let splitView = notification.object as? NSSplitView,
                let top = splitView.arrangedSubviews.first, splitView.bounds.height > 0
            else { return }
            let ratio = Double(top.frame.height / splitView.bounds.height)
            guard abs(ratio - lastReportedRatio) > 0.005 else { return }
            pendingSave?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.lastReportedRatio = ratio
                self?.onRatioChange(ratio)
            }
            pendingSave = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }

        func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
            splitView.adjustSubviews()
            guard !didSetInitialPosition, splitView.bounds.height > 0 else { return }
            splitView.setPosition(splitView.bounds.height * topFraction, ofDividerAt: 0)
            didSetInitialPosition = true
        }

        func splitView(
            _: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt _: Int
        ) -> CGFloat {
            max(proposedMinimumPosition, RatioVSplitView.minPaneHeight)
        }

        func splitView(
            _ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt _: Int
        ) -> CGFloat {
            min(proposedMaximumPosition, splitView.bounds.height - RatioVSplitView.minPaneHeight)
        }
    }
}
