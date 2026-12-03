import AppKit
import SwiftUI

/// Wraps a `TerminalHost` NSView unchanged, so SwiftUI can place it in a layout tree. Shared by
/// `WorktreeContentView`'s shell pane and `AgentPaneView`'s agent panes.
///
/// `updateNSView` is deliberately empty: `makeNSView` runs once per view *identity*, and if a
/// later render passes a different `host` into the same identity slot, SwiftUI won't call
/// `makeNSView` again — it calls this no-op instead, and the originally-mounted host stays on
/// screen forever. Any call site whose `host` can change over time (not just its properties, the
/// value itself) must force a fresh identity per host, e.g. `.id(role)` — see `AgentPaneView`.
///
/// The host is shown through a fresh container per representable rather than returned directly:
/// switching the window layout rebuilds the SwiftUI tree, and the same long-lived host NSView is then
/// mounted in a new slot while the old slot is still being torn down. Without its own container the
/// outgoing teardown can detach the host from (or leave it sized by) the wrong parent, breaking the
/// layout until the next relaunch.
struct TerminalHostView: NSViewRepresentable {
    let host: TerminalHost

    func makeNSView(context _: Context) -> HostContainer {
        let container = HostContainer()
        container.attach(host)
        return container
    }

    func updateNSView(_: HostContainer, context _: Context) {}

    static func dismantleNSView(_ container: HostContainer, coordinator _: ()) {
        container.detach()
    }

    final class HostContainer: NSView {
        private weak var host: TerminalHost?

        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

        /// Sized by autoresizing, not constraints: constraints let the terminal's own (stale,
        /// previous-layout) size feed back into the split view, leaving the pane wider than its slot.
        func attach(_ host: TerminalHost) {
            self.host = host
            host.removeFromSuperview()
            host.translatesAutoresizingMaskIntoConstraints = true
            host.autoresizingMask = [.width, .height]
            host.frame = bounds
            addSubview(host)
        }

        /// Only releases the host if this container still owns it — a newer container may already
        /// have taken it over by the time the old one is dismantled.
        func detach() {
            if let host, host.superview === self { host.removeFromSuperview() }
            host = nil
        }
    }
}
