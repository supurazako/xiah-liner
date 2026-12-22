import AppKit
import XiahLinerEditor

/// Thin draggable divider between the sidebar and the tab/pane area.
/// Drag to resize the sidebar; double-click to collapse or restore it.
final class SidebarDividerView: NSView {

    var currentWidth: (() -> CGFloat)?
    var onDrag: ((CGFloat) -> Void)?
    var onDoubleClick: (() -> Void)?

    private var dragStartX: CGFloat = 0
    private var dragStartWidth: CGFloat = 0
    private var isDragging = false

    override var acceptsFirstResponder: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        Theme.statusBorder.setFill()
        bounds.fill()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDoubleClick?()
            return
        }
        isDragging = true
        dragStartX = event.locationInWindow.x
        dragStartWidth = currentWidth?() ?? bounds.width
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let delta = event.locationInWindow.x - dragStartX
        onDrag?(dragStartWidth + delta)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
    }
}
