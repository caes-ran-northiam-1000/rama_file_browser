import AppKit
import SwiftUI

/// A deliberately small AppKit drag handle. Unlike a single Transferable proxy, this
/// starts one native session containing every selected file URL for Finder and other apps.
@MainActor
struct NativeFileDragHandle: NSViewRepresentable {
    let urls: [URL]

    func makeNSView(context: Context) -> NativeFileDragSourceView {
        let view = NativeFileDragSourceView()
        view.urls = urls
        return view
    }

    func updateNSView(_ nsView: NativeFileDragSourceView, context: Context) {
        nsView.urls = urls
    }
}

@MainActor
final class NativeFileDragSourceView: NSView, NSDraggingSource {
    var urls: [URL] = [] {
        didSet { needsDisplay = true }
    }

    private var mouseDownPoint: NSPoint?
    private var mouseDownEvent: NSEvent?
    private var didStartDragging = false
    private var isHovered = false
    private var activeSession: NSDraggingSession?

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        mouseDownEvent = event
        didStartDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDragging,
              let mouseDownPoint,
              let mouseDownEvent,
              !urls.isEmpty else { return }
        let currentPoint = convert(event.locationInWindow, from: nil)
        let horizontalDistance = currentPoint.x - mouseDownPoint.x
        let verticalDistance = currentPoint.y - mouseDownPoint.y
        guard hypot(horizontalDistance, verticalDistance) >= 4 else { return }

        didStartDragging = true
        let uniqueURLs = FileURLBatch(urls: urls).urls
        let dragItems = uniqueURLs.enumerated().map { index, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 5)) * 2
            let frame = NSRect(
                x: bounds.midX - 14 + offset,
                y: bounds.midY - 14 - offset,
                width: 28,
                height: 28
            )
            let symbol = url.hasDirectoryPath ? "folder.fill" : "doc.fill"
            let image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: url.lastPathComponent
            )
            item.setDraggingFrame(frame, contents: image)
            return item
        }
        guard !dragItems.isEmpty else { return }
        activeSession = beginDraggingSession(with: dragItems, event: mouseDownEvent, source: self)
        activeSession?.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        mouseDownEvent = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 1, dy: 1),
            xRadius: 6,
            yRadius: 6
        )
        (isHovered ? NSColor.controlAccentColor.withAlphaComponent(0.18) : NSColor.clear).setFill()
        background.fill()

        guard let image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "Drag to another app") else {
            return
        }
        image.isTemplate = true
        image.draw(in: bounds.insetBy(dx: 5, dy: 5))
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        // Drag-out is non-destructive. Files are copied into external destinations.
        .copy
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        false
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        if activeSession === session {
            activeSession = nil
        }
    }
}
