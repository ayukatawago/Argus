import SwiftUI

/// Tab bar of the shared web column, one chip per open page. Mirrors `TerminalTabBarView`'s look.
struct WebTabBarView: View {
    @ObservedObject var store: WebPaneStore

    private static var barHeight: CGFloat { 32 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(store.tabs) { tab in
                            WebTabChip(
                                navigator: tab.navigator, isActive: tab.id == store.activeTabID,
                                onSelect: { store.select(tab.id) }, onClose: { store.closeTab(tab.id) })
                        }
                    }
                    .padding(.horizontal, 4)
                }
                Button(action: store.newTab) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: Self.barHeight, height: Self.barHeight)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("New web tab")
                Spacer(minLength: 0)
            }
            .frame(height: Self.barHeight)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
        }
    }
}

private struct WebTabChip: View {
    @ObservedObject var navigator: WebPaneNavigator
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    private var label: String {
        if !navigator.title.isEmpty { return navigator.title }
        if let url = navigator.url {
            if url.isFileURL { return url.lastPathComponent }
            if let host = url.host, !host.isEmpty { return host }
        }
        return "New Tab"
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 13))
                .lineLimit(1)
                .frame(maxWidth: 180, alignment: .leading)
            if isHovered {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("Close \(label) tab")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isActive ? Color.accentColor.opacity(0.2) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contentShape(Rectangle())
        .contextMenu { Button("Close Tab", action: onClose) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
    }
}
