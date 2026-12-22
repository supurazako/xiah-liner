import AppKit
import XiahLinerCore

/// Displays one embedded image inside a node row. Remote images are loaded through
/// `ImageCache` (so they are cached on disk for offline use), local images are read
/// relative to the Markdown file. Drag the handle on the right edge to resize.
public final class ImageAttachmentView: NSView {

    public let image: EmbeddedImage
    private let baseDirectory: URL

    /// Called when the user finished resizing. `nil` resets to the natural width.
    public var onResize: ((Int?) -> Void)?
    public var onOpen: ((NSImage, String) -> Void)?
    /// Called when an image finishes loading and the row height needs to be recomputed.
    public var onLoaded: (() -> Void)?

    private var loadedImage: NSImage?
    private var naturalSize: NSSize = .zero
    private var isLoading = true
    private var failed = false
    private var loadToken = UUID()

    private var dragStartMouseX: CGFloat = 0
    private var dragStartWidth: CGFloat = 0
    private var isDraggingHandle = false

    public init(image: EmbeddedImage, baseDirectory: URL) {
        self.image = image
        self.baseDirectory = baseDirectory
        super.init(frame: .zero)
        wantsLayer = true
        load()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override var isFlipped: Bool { true }

    public override var acceptsFirstResponder: Bool { false }

    // MARK: - Loading

    public func load() {
        loadToken = UUID()
        let token = loadToken
        isLoading = true
        failed = false
        loadedImage = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)

        guard let url = ImageReference.resolvedURL(for: image.source, relativeTo: baseDirectory) else {
            finishLoading(nil, token: token)
            return
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            if let cached = ImageCache.shared.cachedImage(for: url) {
                finishLoading(cached, token: token)
            } else {
                ImageCache.shared.loadImage(for: url) { [weak self] loaded in
                    self?.finishLoading(loaded, token: token)
                }
            }
        } else {
            let loaded = NSImage(contentsOf: url)
            finishLoading(loaded, token: token)
        }
    }

    private func finishLoading(_ loaded: NSImage?, token: UUID) {
        guard token == loadToken else { return }
        isLoading = false
        if let loaded {
            loadedImage = loaded
            naturalSize = loaded.size
            failed = false
        } else {
            loadedImage = nil
            failed = true
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        onLoaded?()
    }

    // MARK: - Layout

    private var aspectRatio: CGFloat {
        guard naturalSize.width > 0, naturalSize.height > 0 else { return 0 }
        return naturalSize.height / naturalSize.width
    }

    /// Images without an explicit width are shown at their natural size, capped so a
    /// screenshot does not take over the whole outline. Drag the handle to make them larger.
    public static let defaultMaxWidth: CGFloat = 520

    public func displayWidth(forMaxWidth maxWidth: CGFloat) -> CGFloat {
        guard loadedImage != nil else { return min(260, maxWidth) }
        let desired = image.width.map { CGFloat($0) } ?? min(naturalSize.width, ImageAttachmentView.defaultMaxWidth)
        return max(48, min(desired, maxWidth))
    }

    public func height(forMaxWidth maxWidth: CGFloat) -> CGFloat {
        guard loadedImage != nil else { return 34 }
        return max(24, displayWidth(forMaxWidth: maxWidth) * aspectRatio)
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let loadedImage {
            loadedImage.draw(
                in: bounds,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue]
            )
            // Subtle border so light images remain visible on a light background.
            context.setStrokeColor(NSColor.separatorColor.withAlphaComponent(0.6).cgColor)
            context.setLineWidth(1)
            context.stroke(bounds.insetBy(dx: 0.5, dy: 0.5))

            // Resize handle on the right edge.
            let handleWidth: CGFloat = 4
            let handleHeight = min(40, bounds.height - 8)
            let handleRect = NSRect(x: bounds.width - handleWidth - 2, y: bounds.midY - handleHeight / 2, width: handleWidth, height: handleHeight)
            let path = CGPath(roundedRect: handleRect, cornerWidth: handleWidth / 2, cornerHeight: handleWidth / 2, transform: nil)
            context.addPath(path)
            context.setFillColor(Theme.accent.withAlphaComponent(isDraggingHandle ? 0.95 : 0.45).cgColor)
            context.fillPath()
        } else {
            let background = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            Theme.placeholderBackground.setFill()
            background.fill()
            let text: String
            if isLoading {
                text = "画像を読み込み中… \(image.source)"
            } else {
                text = "画像を読み込めません: \(image.source)（クリックで再試行）"
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Theme.smallFont,
                .foregroundColor: Theme.secondaryTextColor,
                .paragraphStyle: paragraph
            ]
            let ns = text as NSString
            let size = ns.size(withAttributes: attributes)
            let rect = NSRect(x: 10, y: (bounds.height - size.height) / 2, width: bounds.width - 20, height: size.height)
            ns.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        }
    }

    // MARK: - Mouse

    public override func resetCursorRects() {
        super.resetCursorRects()
        if loadedImage != nil {
            addCursorRect(NSRect(x: bounds.width - 18, y: 0, width: 18, height: bounds.height), cursor: .resizeLeftRight)
            addCursorRect(NSRect(x: 0, y: 0, width: max(0, bounds.width - 18), height: bounds.height), cursor: .pointingHand)
        } else if failed {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if loadedImage != nil, point.x >= bounds.width - 18 {
            isDraggingHandle = true
            dragStartMouseX = NSEvent.mouseLocation.x
            dragStartWidth = bounds.width
            needsDisplay = true
            return
        }
        if let loadedImage {
            onOpen?(loadedImage, image.alt.isEmpty ? image.source : image.alt)
        } else if failed {
            load()
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDraggingHandle, loadedImage != nil else { return }
        let delta = NSEvent.mouseLocation.x - dragStartMouseX
        let newWidth = min(max(dragStartWidth + delta, 60), 2400)
        var newFrame = frame
        newFrame.size.width = newWidth
        newFrame.size.height = max(24, newWidth * aspectRatio)
        frame = newFrame
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDraggingHandle else { return }
        isDraggingHandle = false
        needsDisplay = true
        let width = Int(frame.width.rounded())
        // Snap back to the natural width when the user resizes to (almost) the natural size.
        let natural = Int(naturalSize.width.rounded())
        onResize?(abs(width - natural) <= 2 ? nil : width)
    }
}
