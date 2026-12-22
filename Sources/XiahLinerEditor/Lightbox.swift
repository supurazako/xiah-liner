import AppKit

/// Full-screen modal image viewer opened by clicking an image.
///
/// - Click anywhere (or press Esc / Return / Space) to close — there is no title bar or close button.
/// - Scroll wheel or pinch to zoom around the pointer, drag to pan.
/// - `+` / `-` zoom, `0` fits the image back into the screen, arrow keys pan.
public enum ImageLightbox {
    private static let shared = LightboxController()

    public static func show(image: NSImage, title: String, parentWindow: NSWindow? = nil) {
        shared.present(image: image, title: title, parentWindow: parentWindow ?? NSApp.keyWindow ?? NSApp.mainWindow)
    }

    /// True while the modal viewer is on screen.
    public static var isPresented: Bool { shared.isPresented }

    /// Closes the viewer if it is on screen.
    public static func dismiss() {
        shared.dismiss()
    }
}

/// Owns one reusable borderless panel. Reusing a single panel avoids creating and destroying
/// windows (and AppKit window animations) every time an image is opened.
final class LightboxController: NSObject {

    private let panel: LightboxPanel
    private let content: LightboxContentView
    private weak var parentWindow: NSWindow?
    private weak var previousFirstResponder: NSResponder?
    private(set) var isPresented = false

    override init() {
        let screenFrame = NSScreen.main?.frame ?? NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel = LightboxPanel(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("com.supurazako.xiahliner.lightbox")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        content = LightboxContentView(frame: NSRect(origin: .zero, size: screenFrame.size))
        panel.contentView = content
        panel.initialFirstResponder = content
        super.init()
        content.onClose = { [weak self] in self?.dismiss() }
    }

    func present(image: NSImage, title: String, parentWindow: NSWindow?) {
        if isPresented {
            dismiss(restoreFocus: false)
        }
        self.parentWindow = parentWindow
        self.previousFirstResponder = parentWindow?.firstResponder
        content.image = image
        content.title = title

        if let parentWindow {
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        // Adding a child window resets its level to the parent's, so raise it afterwards.
        panel.level = .modalPanel
        let frame = parentWindow?.screen?.frame ?? NSScreen.main?.frame ?? panel.frame
        panel.setFrame(frame, display: false)
        content.fitToBounds()
        isPresented = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(content)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss(restoreFocus: Bool = true) {
        guard isPresented else { return }
        isPresented = false
        parentWindow?.removeChildWindow(panel)
        panel.orderOut(nil)
        content.image = nil
        content.needsDisplay = true

        // Give keyboard focus back to whatever had it before the viewer opened (usually the editor).
        if restoreFocus, let parentWindow {
            if parentWindow.isVisible { parentWindow.makeKey() }
            if let previous = previousFirstResponder, (previous as? NSView)?.window === parentWindow {
                parentWindow.makeFirstResponder(previous)
            }
        }
        previousFirstResponder = nil
    }
}

final class LightboxPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The zoomable/pannable image canvas. A simple click (no drag) closes the viewer.
final class LightboxContentView: NSView {

    var image: NSImage?
    var title: String = ""
    var onClose: (() -> Void)?

    private(set) var currentScale: CGFloat = 1
    private(set) var fitScale: CGFloat = 1
    private(set) var offset: NSPoint = .zero

    private var dragStartPoint: NSPoint?
    private var dragStartOffset: NSPoint = .zero
    private var didDrag = false

    private let maxScale: CGFloat = 16
    private let edgeMargin: CGFloat = 48
    private let hintText = "スクロール / ピンチでズーム · ドラッグで移動 · クリックまたは Esc で閉じる"

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }

    /// The first click activates the panel and dismisses it even when the app was inactive.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Fit & zoom

    private var imageSize: NSSize {
        guard let image else { return .zero }
        return NSSize(width: max(image.size.width, 1), height: max(image.size.height, 1))
    }

    private func computeFitScale() -> CGFloat {
        guard image != nil, bounds.width > 0, bounds.height > 0 else { return 1 }
        let size = imageSize
        let availableWidth = max(bounds.width - edgeMargin * 2, 100)
        let availableHeight = max(bounds.height - 140, 100)
        return min(availableWidth / size.width, availableHeight / size.height, 1.0)
    }

    /// Shows the whole image centered at its natural size (capped to the screen).
    func fitToBounds() {
        fitScale = computeFitScale()
        currentScale = fitScale
        offset = .zero
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        refitIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refitIfNeeded()
    }

    private func refitIfNeeded() {
        guard image != nil else { return }
        let wasFitted = abs(currentScale - fitScale) < 0.002
        let newFit = computeFitScale()
        if newFit > 0 { fitScale = newFit }
        if wasFitted {
            currentScale = fitScale
            offset = .zero
        } else {
            currentScale = min(max(currentScale, minScale), max(maxScale, fitScale * 8))
        }
        clampOffset()
        needsDisplay = true
    }

    private var minScale: CGFloat {
        max(fitScale * 0.5, 0.02)
    }

    private var maximumScale: CGFloat {
        max(maxScale, fitScale * 8)
    }

    /// Zooms by `factor`, keeping the image point under `point` (view coordinates) fixed.
    func zoom(by factor: CGFloat, around point: NSPoint? = nil) {
        guard image != nil, factor > 0, factor.isFinite else { return }
        let anchor = point ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let oldScale = currentScale
        let newScale = min(max(oldScale * factor, minScale), maximumScale)
        guard abs(newScale - oldScale) > 0.0001 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let imagePoint = NSPoint(
            x: (anchor.x - center.x - offset.x) / oldScale,
            y: (anchor.y - center.y - offset.y) / oldScale
        )
        currentScale = newScale
        offset = NSPoint(
            x: anchor.x - center.x - imagePoint.x * newScale,
            y: anchor.y - center.y - imagePoint.y * newScale
        )
        clampOffset()
        needsDisplay = true
    }

    private func clampOffset() {
        guard image != nil else { return }
        let size = imageSize
        let drawWidth = size.width * currentScale
        let drawHeight = size.height * currentScale
        let maxX = max(0, (drawWidth - bounds.width) / 2) + edgeMargin
        let maxY = max(0, (drawHeight - bounds.height) / 2) + edgeMargin
        offset = NSPoint(
            x: min(max(offset.x, -maxX), maxX),
            y: min(max(offset.y, -maxY), maxY)
        )
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.04, alpha: 0.95).setFill()
        bounds.fill()

        guard let image else { return }
        let size = imageSize
        let drawSize = NSSize(width: size.width * currentScale, height: size.height * currentScale)
        let center = NSPoint(x: bounds.midX + offset.x, y: bounds.midY + offset.y)
        let rect = NSRect(
            x: center.x - drawSize.width / 2,
            y: center.y - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        let interpolation: NSImageInterpolation = currentScale > 1.5 ? .none : .high
        image.draw(
            in: rect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: false,
            hints: [.interpolation: interpolation.rawValue]
        )

        // Title (top-left) and zoom percentage (top-right).
        let metaAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.65)
        ]
        if !title.isEmpty {
            let titleRect = NSRect(x: 20, y: bounds.height - 30, width: bounds.width * 0.6, height: 18)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            var attributes = metaAttributes
            attributes[.paragraphStyle] = paragraph
            (title as NSString).draw(with: titleRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        }
        let percent = "\(Int((currentScale * 100).rounded()))%"
        let percentSize = (percent as NSString).size(withAttributes: metaAttributes)
        (percent as NSString).draw(at: NSPoint(x: bounds.width - 20 - percentSize.width, y: bounds.height - 30), withAttributes: metaAttributes)

        // Hint at the bottom.
        let hintParagraph = NSMutableParagraphStyle()
        hintParagraph.alignment = .center
        let hintAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.white.withAlphaComponent(0.55),
            .paragraphStyle: hintParagraph
        ]
        let hintRect = NSRect(x: 20, y: 18, width: bounds.width - 40, height: 18)
        (hintText as NSString).draw(with: hintRect, options: [.usesLineFragmentOrigin], attributes: hintAttributes)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53, 36, 49, 76: // Esc, Return, Space, Enter
            onClose?()
            return
        case 123: panBy(dx: 48, dy: 0); return
        case 124: panBy(dx: -48, dy: 0); return
        case 125: panBy(dx: 0, dy: 48); return
        case 126: panBy(dx: 0, dy: -48); return
        default:
            break
        }
        if let characters = event.charactersIgnoringModifiers {
            switch characters {
            case "+", "=":
                zoom(by: 1.25)
                return
            case "-", "_":
                zoom(by: 0.8)
                return
            case "0":
                fitToBounds()
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    private func panBy(dx: CGFloat, dy: CGFloat) {
        offset = NSPoint(x: offset.x + dx, y: offset.y + dy)
        clampOffset()
        needsDisplay = true
    }

    // MARK: - Mouse & trackpad

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let factor: CGFloat
        if event.hasPreciseScrollingDeltas {
            factor = exp(delta * 0.012)
        } else {
            factor = exp(delta * 0.08)
        }
        let point = convert(event.locationInWindow, from: nil)
        zoom(by: factor, around: point)
    }

    override func magnify(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        zoom(by: 1 + event.magnification, around: point)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
        dragStartOffset = offset
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dx = point.x - start.x
        let dy = point.y - start.y
        if !didDrag, hypot(dx, dy) > 3 {
            didDrag = true
            NSCursor.closedHand.push()
        }
        guard didDrag else { return }
        offset = NSPoint(x: dragStartOffset.x + dx, y: dragStartOffset.y + dy)
        clampOffset()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStartPoint = nil
            didDrag = false
        }
        if didDrag {
            NSCursor.pop()
            return
        }
        // A simple click anywhere dismisses the viewer.
        onClose?()
    }
}
