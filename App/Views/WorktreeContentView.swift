import AgentStateKit
import AppKit
import ArgusConfigKit
import SwiftUI

struct WorktreeContentView: View {
    @EnvironmentObject private var configStore: ArgusConfigStore
    var layout: WindowLayout
    @ObservedObject var shellHost: TerminalHost
    var pool: PanePool
    @ObservedObject var tabsStore: TerminalTabsStore
    @ObservedObject var agentTabs: AgentTabsStore
    @ObservedObject var agentBus: AgentStateBus
    var worktreePath: String
    var onShellActivated: () -> Void = {}
    var onAgentActivated: (PaneRole) -> Void = { _ in }

    var body: some View {
        layoutBody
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

    /// Left: terminal. Right: the agent view (its own tabs — see `AgentPaneView`).
    @ViewBuilder
    private var terminalAgentLayout: some View {
        RatioSplitView(
            isVertical: true, firstFraction: 0.5, minPaneLength: 200,
            first: { shellPane }, second: { agentPane }
        )
    }

    /// Top: the agent view. Bottom: full-width terminal. The split starts at the saved ratio
    /// (70/30 by default); the divider remains user-draggable and the new position is saved.
    @ViewBuilder
    private var agentsOverTerminalLayout: some View {
        RatioSplitView(
            isVertical: false, firstFraction: configStore.config.clampedAgentsOverTerminalRatio, minPaneLength: 120,
            onRatioChange: { ratio in
                configStore.config.agentsOverTerminalRatio = ratio
                configStore.save()
            },
            first: { agentPane }, second: { shellPane }
        )
    }

    private var agentPane: some View {
        AgentPaneView(
            agentTabs: agentTabs,
            agentBus: agentBus,
            pool: pool,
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

/// A split view whose divider starts at a fixed fraction of the available length, driving
/// `NSSplitView` directly. SwiftUI's `HSplitView`/`VSplitView` always start at an even split and,
/// for `HSplitView`, mis-size AppKit-backed children (the terminals) after a layout switch.
/// `isVertical` follows `NSSplitView`: true puts the panes side by side.
private struct RatioSplitView<First: View, Second: View>: NSViewRepresentable {
    let isVertical: Bool
    let firstFraction: CGFloat
    let minPaneLength: CGFloat
    /// Called (debounced) with the new first-pane fraction after the user moves the divider.
    let onRatioChange: (Double) -> Void
    let first: First
    let second: Second

    init(
        isVertical: Bool, firstFraction: CGFloat, minPaneLength: CGFloat,
        onRatioChange: @escaping (Double) -> Void = { _ in },
        @ViewBuilder first: () -> First, @ViewBuilder second: () -> Second
    ) {
        self.isVertical = isVertical
        self.firstFraction = firstFraction
        self.minPaneLength = minPaneLength
        self.onRatioChange = onRatioChange
        self.first = first()
        self.second = second()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isVertical: isVertical, fraction: firstFraction, minPaneLength: minPaneLength,
            onRatioChange: onRatioChange)
    }

    func makeNSView(context: Context) -> NSSplitView {
        let splitView = NSSplitView()
        splitView.isVertical = isVertical
        splitView.dividerStyle = .thin
        splitView.delegate = context.coordinator

        let firstHost = NSHostingView(rootView: first)
        let secondHost = NSHostingView(rootView: second)
        context.coordinator.firstHost = firstHost
        context.coordinator.secondHost = secondHost
        splitView.addArrangedSubview(firstHost)
        splitView.addArrangedSubview(secondHost)
        return splitView
    }

    func updateNSView(_: NSSplitView, context: Context) {
        context.coordinator.onRatioChange = onRatioChange
        context.coordinator.firstHost?.rootView = first
        context.coordinator.secondHost?.rootView = second
    }

    final class Coordinator: NSObject, NSSplitViewDelegate {
        let isVertical: Bool
        let fraction: CGFloat
        let minPaneLength: CGFloat
        /// Refreshed on every `updateNSView`: SwiftUI hands over a new closure each render, and the
        /// one captured at creation would keep writing through stale state.
        var onRatioChange: (Double) -> Void
        var firstHost: NSHostingView<First>?
        var secondHost: NSHostingView<Second>?
        private var didSetInitialPosition = false
        private var pendingSave: DispatchWorkItem?
        private lazy var lastReportedRatio = Double(fraction)

        init(isVertical: Bool, fraction: CGFloat, minPaneLength: CGFloat, onRatioChange: @escaping (Double) -> Void) {
            self.isVertical = isVertical
            self.fraction = fraction
            self.minPaneLength = minPaneLength
            self.onRatioChange = onRatioChange
        }

        private func length(of size: NSSize) -> CGFloat { isVertical ? size.width : size.height }

        /// Fires for the initial placement too, hence the `didSetInitialPosition` guard; the write
        /// is debounced so a drag saves once when it settles rather than on every frame.
        func splitViewDidResizeSubviews(_ notification: Notification) {
            guard didSetInitialPosition, let splitView = notification.object as? NSSplitView,
                let first = splitView.arrangedSubviews.first, length(of: splitView.bounds.size) > 0
            else { return }
            let ratio = Double(length(of: first.frame.size) / length(of: splitView.bounds.size))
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
            let total = length(of: splitView.bounds.size)
            guard !didSetInitialPosition, total > 0 else { return }
            splitView.setPosition(total * fraction, ofDividerAt: 0)
            didSetInitialPosition = true
        }

        func splitView(
            _: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt _: Int
        ) -> CGFloat {
            max(proposedMinimumPosition, minPaneLength)
        }

        func splitView(
            _ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt _: Int
        ) -> CGFloat {
            min(proposedMaximumPosition, length(of: splitView.bounds.size) - minPaneLength)
        }
    }
}
