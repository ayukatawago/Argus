import ArgusConfigKit
import Monitors
import SwiftUI
import Workspaces

/// An agent's logo from the asset catalog, sized to sit beside the usage chips' caption-size text.
/// `ClaudeLogo` keeps its own orange; `CodexLogo` is a template image, so it follows the toolbar's
/// foreground color in light and dark mode.
struct UsageChipLogo: View {
    let asset: String

    var body: some View {
        Image(asset)
            .resizable()
            .scaledToFit()
            .frame(width: 13, height: 13)
    }
}

/// The window-layout and agent-pane-mode toolbar controls, factored out of `AppShellView.swift` to
/// keep its type body under SwiftLint's line-count limit.
extension AppShellView {
    /// Free disk space chip. Below 10% free it gets an orange/red capsule (same colors as the popover
    /// gauge); while healthy it stays plain. The popover it opens is `DiskStatusView`.
    var diskUsageChip: some View {
        let free = diskMonitor.availableBytes
        let isWarning = diskMonitor.availablePercent < 10
        let bindings = configStore.config.keyBindings
        return Button {
            isDiskUsagePopoverPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "internaldrive")
                Text("\(free.formatted(.byteCount(style: .file))) free")
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(isWarning ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(isWarning ? diskMonitor.gaugeColor : Color.clear))
        }
        .help("Disk usage (\(configStore.config.leaderKey) then \(bindings.openDiskStatus))")
        .popover(isPresented: $isDiskUsagePopoverPresented, arrowEdge: .bottom) {
            DiskStatusView(store: diskMonitor, scanner: diskScanner)
        }
    }

    /// Today's Codex token/cost chip. Always shown (even at "0") so the toolbar doesn't reflow
    /// across a day with no Codex activity; the popover it opens is `CodexUsageView`.
    var codexUsageChip: some View {
        let summary = CodexUsageSummary(today: codexUsageStore.today, usage: configStore.config.codexUsage)
        // The cost is omitted (not shown as a misleading "$0.00") when no model has a price.
        let cost = summary.totalCost
        let bindings = configStore.config.keyBindings
        return Button {
            isCodexUsagePopoverPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                UsageChipLogo(asset: "CodexLogo")
                Text(TokenCountFormatter.short(summary.totalTokens))
                if let cost {
                    Text("· \(CostFormatter.usd(cost))")
                }
            }
            .font(.caption)
            .monospacedDigit()
        }
        .help("Codex usage today (\(configStore.config.leaderKey) then \(bindings.openCodexUsage))")
        .popover(isPresented: $isCodexUsagePopoverPresented, arrowEdge: .bottom) {
            CodexUsageView(store: codexUsageStore)
                .environmentObject(configStore)
        }
    }

    /// Both agents' daily usage chips as one toolbar item (also keeps `AppShellView.swift` under
    /// SwiftLint's file-length limit).
    var agentUsageChips: some View {
        HStack(spacing: 8) {
            claudeUsageChip
            codexUsageChip
        }
    }

    /// Today's Claude token/cost chip, the sibling of `codexUsageChip`. Click-only — it has no leader
    /// key; the popover it opens is `ClaudeUsageView`.
    var claudeUsageChip: some View {
        let summary = ClaudeUsageSummary(
            today: claudeUsageStore.today, prices: configStore.config.claudeUsage.modelPrices)
        // The cost is omitted (not shown as a misleading "$0.00") when no model could be priced.
        let cost = summary.totalCost
        return Button {
            isClaudeUsagePopoverPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                UsageChipLogo(asset: "ClaudeLogo")
                Text(TokenCountFormatter.short(summary.totalTokens))
                if let cost {
                    Text("· \(CostFormatter.usd(cost))")
                }
            }
            .font(.caption)
            .monospacedDigit()
        }
        .help("Claude usage today (API-equivalent estimate)")
        .popover(isPresented: $isClaudeUsagePopoverPresented, arrowEdge: .bottom) {
            ClaudeUsageView(store: claudeUsageStore)
                .environmentObject(configStore)
        }
    }

    var layoutPicker: some View {
        let config = configStore.config
        return Menu {
            ForEach(WindowLayout.allCases) { layout in
                Button {
                    selectLayout(layout)
                } label: {
                    Label(layout.displayName, systemImage: layout.toolbarIcon)
                }
            }
        } label: {
            Image(systemName: config.layout.toolbarIcon)
        }
        .help("Window layout")
    }

    func selectLayout(_ layout: WindowLayout) {
        configStore.config.layout = layout
        configStore.save()
        // A layout switch never changes which roles are required — both layouts show the shell
        // plus the agent view — so there is nothing to register here, only focus to clamp.
        clampFocusedRole()
    }

    /// A role can stop being visible without a layout change — a tab
    /// close/switch changing which agent is active — leaving `focusedRole` pointing at an
    /// unmounted host if not re-clamped against `orderedRoles`.
    func clampFocusedRole() {
        let ordered = PaneLayoutResolver.orderedRoles(
            layout: configStore.config.layout, tabs: agentTabs.tabs)
        if !ordered.contains(focusedRole) {
            focusedRole = ordered.first ?? .shell
        }
    }

    /// A custom agent deleted in Settings: close its tabs everywhere (killing the tmux sessions) and
    /// keep every worktree on at least one tab.
    func pruneRemovedAgents(worktrees: [GitWorktree]) {
        let config = configStore.config
        agentTabs.pruneUnavailableAgents(
            available: config.availableAgents, fallback: config.resolved(config.agent),
            pathForID: { id in worktrees.first { $0.id == id }?.path })
        clampFocusedRole()
    }
}
