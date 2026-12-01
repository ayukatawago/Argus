import AppKit
import Monitors
import SwiftUI

struct PRMonitorView: View {
    @ObservedObject var store: PRMonitorStore
    @State private var isDNMExpanded = false
    @AppStorage("prMonitorCollapsed") private var isCollapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
            if !isCollapsed {
                content
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.2), value: isCollapsed)
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.isLoading && !store.hasAnyPRs {
                Text("Loading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
            } else {
                prSection(title: "My Open PRs", section: store.myOpen, showAuthor: false)
                prSection(title: "My Drafts", section: store.myDrafts, showAuthor: false)
                prSection(title: "Assigned", section: store.assigned, showAuthor: true)
                prSection(title: "Assigned Drafts", section: store.assignedDrafts, showAuthor: true)
                doNotMergeSection
                if !store.hasAnyPRs && store.lastError == nil {
                    Text("No open pull requests")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                }
                if let error = store.lastError {
                    Text("⚠ \(error)")
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.75))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .lineLimit(4)
                        .help(error)
                        .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private func prSection(title: String, section: PRSection, showAuthor: Bool) -> some View {
        if !section.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                sectionHeader(title: title, hiddenIDs: section.hiddenIDs)
                ForEach(section.visible) { pullRequest in
                    PRRow(
                        pr: pullRequest,
                        showAuthor: showAuthor,
                        isHighlighted: store.highlightedPRIDs.contains(pullRequest.id),
                        backgroundColor: store.backgroundColors[pullRequest.id],
                        onOpen: { store.dismissHighlight(prID: pullRequest.id) },
                        onHide: { store.hide(pullRequest) },
                        onSetColor: { store.setBackgroundColor($0, for: pullRequest) }
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 1)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.03))
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 6)
            .padding(.top, 4)
        }
    }

    private func sectionHeader(title: String, hiddenIDs: Set<Int>) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            if !hiddenIDs.isEmpty {
                Text("(\(hiddenIDs.count) hidden)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if !hiddenIDs.isEmpty {
                Button {
                    store.reveal(ids: hiddenIDs)
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reveal \(hiddenIDs.count) hidden pull request\(hiddenIDs.count == 1 ? "" : "s")")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05))
    }

    @ViewBuilder
    private var doNotMergeSection: some View {
        let section = store.doNotMerge
        if !section.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: isDNMExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text("Do Not Merge (\(section.visible.count))")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                    if !section.hiddenIDs.isEmpty {
                        Text("(\(section.hiddenIDs.count) hidden)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    if !section.hiddenIDs.isEmpty {
                        Button {
                            store.reveal(ids: section.hiddenIDs)
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(
                            "Reveal \(section.hiddenIDs.count) hidden pull request"
                                + "\(section.hiddenIDs.count == 1 ? "" : "s")")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05))
                .contentShape(Rectangle())
                .onTapGesture { isDNMExpanded.toggle() }
                if isDNMExpanded {
                    ForEach(section.visible) { pullRequest in
                        PRRow(
                            pr: pullRequest,
                            showAuthor: false,
                            isHighlighted: false,
                            backgroundColor: store.backgroundColors[pullRequest.id],
                            onOpen: {},
                            onHide: { store.hide(pullRequest) },
                            onSetColor: { store.setBackgroundColor($0, for: pullRequest) }
                        )
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.03))
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 6)
            .padding(.top, 4)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 4) {
            Text("Pull Requests")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
            Spacer()
            if store.isLoading {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 14, height: 14)
            }
            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Refresh pull requests")
            Button {
                isCollapsed.toggle()
            } label: {
                Image(systemName: isCollapsed ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(isCollapsed ? "Show pull requests" : "Hide pull requests")
            .padding(.trailing, 8)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

private struct PRRow: View {
    let pr: GitHubPR  // swiftlint:disable:this identifier_name
    let showAuthor: Bool
    let isHighlighted: Bool
    let backgroundColor: PRBackgroundColor?
    let onOpen: () -> Void
    let onHide: () -> Void
    let onSetColor: (PRBackgroundColor?) -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(pr.title)
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    Text(pr.repoName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("#\(pr.number)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let branch = pr.baseBranch {
                        Text("→ \(branch)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if showAuthor {
                    Text("by \(pr.authorLogin)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if pr.draft {
                    Text("draft")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else if pr.approvedBy.isEmpty {
                    Text("waiting for review")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("✓ \(pr.approvedBy.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(.green.opacity(0.75))
                }
            }
            Spacer()
            Button(action: onHide) {
                Image(systemName: "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Hide until updated")
            .opacity(isHovered ? 1 : 0)
            Image(systemName: "arrow.up.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(rowFill)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onOpen()
            NSWorkspace.shared.open(pr.htmlURL)
        }
        .onHover { isHovered = $0 }
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isHighlighted ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1.5)
        )
        .opacity(pr.approvedByMe || pr.draft ? 0.45 : 1.0)
        .help("\(pr.title) — \(pr.repoName) #\(pr.number)")
        .contextMenu {
            ControlGroup {
                Button {
                    onSetColor(nil)
                } label: {
                    Image(nsImage: PRColorDot.image(nil, selected: backgroundColor == nil))
                }
                ForEach(PRBackgroundColor.allCases, id: \.self) { color in
                    Button {
                        onSetColor(color)
                    } label: {
                        Image(nsImage: PRColorDot.image(color.nsColor, selected: backgroundColor == color))
                    }
                }
            }
            .controlGroupStyle(.palette)
            Button("Hide until updated", action: onHide)
        }
    }

    private var rowFill: Color {
        if let tint = backgroundColor?.swiftUIColor {
            return tint.opacity(isHovered ? 0.35 : 0.22)
        }
        return isHovered ? Color.accentColor.opacity(0.1) : Color.clear
    }
}

private extension PRBackgroundColor {
    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }

    var swiftUIColor: Color { Color(nsColor: nsColor) }
}

/// Non-template dot images for the context menu: filled for a color, hollow for "default". The dot
/// fills its whole image (no transparent margin) so the only gap between dots is the menu's own
/// padding; the current choice is shown at full strength and the others faded.
private enum PRColorDot {
    static func image(_ color: NSColor?, selected: Bool) -> NSImage {
        let alpha: CGFloat = selected ? 1 : 0.4
        let image = NSImage(size: NSSize(width: 13, height: 13), flipped: false) { rect in
            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 0.8, dy: 0.8))
            if let color {
                color.withAlphaComponent(alpha).setFill()
                dot.fill()
            } else {
                NSColor.secondaryLabelColor.withAlphaComponent(alpha).setStroke()
                dot.lineWidth = selected ? 1.6 : 1.2
                dot.stroke()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
