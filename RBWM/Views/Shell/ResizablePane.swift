import AppKit
import SwiftUI

/// Which edge carries the drag handle. The sidebar uses the trailing edge; right-hand panes use the leading edge.
enum PaneHandleEdge: Equatable {
    case leading, trailing
}

/// A pane with a draggable edge. Width is clamped to the range (brief §7, PaneClampingTests).
struct ResizablePane<Content: View>: View {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>
    let handleEdge: PaneHandleEdge
    @State private var isHoveringHandle = false
    private let content: () -> Content

    init(
        width: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        handleEdge: PaneHandleEdge,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self._width = width
        self.range = range
        self.handleEdge = handleEdge
        self.content = content
    }

    var body: some View {
        HStack(spacing: 0) {
            if handleEdge == .leading { handle }
            content()
                .frame(width: width)
                .frame(maxHeight: .infinity)
            if handleEdge == .trailing { handle }
        }
        .frame(maxHeight: .infinity)
    }

    private var handle: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(Color.secondary.opacity(isHoveringHandle ? 0.9 : 0.58))
                .frame(width: isHoveringHandle ? 4 : 3, height: isHoveringHandle ? 40 : 28)
                .allowsHitTesting(false)
            PaneResizeHandle(width: $width, range: range, edge: handleEdge)
        }
        .frame(width: Metrics.paneResizeHandleWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .rbwmAnimate(width, using: RBWMMotion.panel)
        .onHover { isHoveringHandle = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Resize pane")
        .accessibilityIdentifier("Resize pane")
        .accessibilityHint("Drag left or right to resize the pane.")
        .accessibilityValue("\(Int(width)) points")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PaneResizeHandle: NSViewRepresentable {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>
    let edge: PaneHandleEdge

    func makeCoordinator() -> Coordinator {
        Coordinator(width: $width, range: range, edge: edge)
    }

    func makeNSView(context: Context) -> PaneResizeControl {
        let view = PaneResizeControl()
        view.addGestureRecognizer(
            NSPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        )
        return view
    }

    func updateNSView(_ view: PaneResizeControl, context: Context) {
        context.coordinator.width = $width
        context.coordinator.range = range
        context.coordinator.edge = edge
    }

    @MainActor
    final class Coordinator: NSObject {
        var width: Binding<CGFloat>
        var range: ClosedRange<CGFloat>
        var edge: PaneHandleEdge
        private var startWidth: CGFloat?

        init(width: Binding<CGFloat>, range: ClosedRange<CGFloat>, edge: PaneHandleEdge) {
            self.width = width
            self.range = range
            self.edge = edge
        }

        @objc func handlePan(_ recognizer: NSPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                startWidth = width.wrappedValue
            case .changed:
                guard let startWidth,
                      let container = recognizer.view?.window?.contentView else { return }
                let delta = recognizer.translation(in: container).x
                let direction: CGFloat = edge == .trailing ? 1 : -1
                width.wrappedValue = (startWidth + delta * direction).clamped(to: range)
            case .ended, .cancelled, .failed:
                finish()
            default:
                break
            }
        }

        func finish() {
            startWidth = nil
        }
    }
}

@MainActor
private final class PaneResizeControl: NSView {
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }
}

#if DEBUG
private struct ResizablePanePreview: View {
    @State private var width: CGFloat = Metrics.sidebarIdealWidth

    var body: some View {
        HStack(spacing: 0) {
            ResizablePane(width: $width, range: Metrics.sidebarRange, handleEdge: .trailing) {
                Color.cardBackground
            }
            Color.cardHover
        }
        .frame(width: 800, height: 300)
    }
}

#Preview {
    ResizablePanePreview()
}
#endif
