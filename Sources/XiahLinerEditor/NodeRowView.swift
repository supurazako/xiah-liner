import AppKit
import XiahLinerCore

// MARK: - Shared types

enum InsertCaret {
    case start
    case end
    case index(Int)
}

protocol RowActionDelegate: AnyObject {
    func rowDidRequestSelect(_ nodeID: UUID)
    func rowDidRequestEnterInsert(_ nodeID: UUID, caretIndex: Int?)
    func rowDidRequestToggleFold(_ nodeID: UUID)
    func rowDidRequestToggleCheckbox(_ nodeID: UUID)
    func rowDidRequestResizeImage(_ nodeID: UUID, image: EmbeddedImage, width: Int?)
    func rowDidRequestRelayout()
    func rowDidRequestTextChange(_ nodeID: UUID, text: String)
    func rowTextViewDidInsertNewline(_ textView: RowTextView)
    func rowTextViewDidRequestBackspaceAtStart(_ textView: RowTextView)
    func rowTextViewDidRequestTab(_ textView: RowTextView, shift: Bool)
    func rowTextViewDidRequestEscape(_ textView: RowTextView)
    func rowTextViewDidRequestToggleCheckbox(_ textView: RowTextView)
    func rowTextViewDidPaste(_ textView: RowTextView, pasteboard: NSPasteboard) -> Bool
    func rowTextViewDidRequestUndo(_ textView: RowTextView)
    func rowTextViewDidRequestRedo(_ textView: RowTextView)
    func rowDidRequestOpenLightbox(_ image: NSImage, title: String)
    // Code block editing
    func rowDidRequestCodeTextChange(_ nodeID: UUID, text: String)
    func rowDidRequestEndCodeEditing(_ nodeID: UUID)
    func rowDidRequestCodeUndo(_ nodeID: UUID)
    func rowDidRequestCodeRedo(_ nodeID: UUID)
    /// Clicking inside code text selects the node without stealing focus (so text selection works).
    func rowDidRequestSelectPreservingFocus(_ nodeID: UUID)
    /// NORMAL-mode keys typed while a read-only code text view has focus are forwarded to the editor.
    func rowDidRequestForwardNormalKey(_ nodeID: UUID, event: NSEvent)
    /// Esc / jj while editing a table's raw Markdown.
    func rowDidRequestEndTableEditing(_ nodeID: UUID)
}

/// Base class for the views that make up the visible outline. Rows use top-left coordinates.
class RowView: NSView {
    let nodeID: UUID
    var visualSelected = false

    init(nodeID: UUID) {
        self.nodeID = nodeID
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    func layoutRow(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat { 0 }
    func setCurrent(_ isCurrent: Bool) {}
    func setVisualSelected(_ selected: Bool) {
        visualSelected = selected
        needsDisplay = true
    }
    /// Characterwise visual (`v`) selection range in rendered/code UTF-16 offsets.
    func setCharacterSelection(_ range: NSRange?) {}
    func beginEditing(caret: InsertCaret) {}
    func refreshSearch(query: String?) {}
    /// Caret position (UTF-16 offset) while this row is being edited in INSERT mode.
    var caretRawOffset: Int? { nil }
    /// Raw Markdown draft shown while editing a code block/table (used for the status position).
    var editingTextForPosition: String? { nil }
}

/// Draws a characterwise visual selection behind the row's text view.
func drawCharacterSelection(_ range: NSRange?, in textView: NSTextView) {
    guard let range, range.length > 0,
          let layoutManager = textView.layoutManager,
          let container = textView.textContainer else { return }
    let length = (textView.string as NSString).length
    guard range.location >= 0, NSMaxRange(range) <= length else { return }
    let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    guard glyphRange.length > 0 else { return }
    Theme.accent.withAlphaComponent(0.28).setFill()
    layoutManager.enumerateEnclosingRects(
        forGlyphRange: glyphRange,
        withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
        in: container
    ) { rect, _ in
        let drawRect = rect.offsetBy(dx: textView.frame.minX, dy: textView.frame.minY)
        NSBezierPath(roundedRect: drawRect, xRadius: 2, yRadius: 2).fill()
    }
}

/// One-line height of the current code font (used for empty code blocks and cursor heights).
func codeLineHeight() -> CGFloat {
    let font = Theme.codeFont
    return ceil(font.ascender - font.descender + font.leading)
}

/// Measures an `NSTextView` for a fixed width and returns the required height.
func sizeTextViewToFit(_ textView: NSTextView, width: CGFloat) -> CGFloat {
    guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return 20 }
    var frame = textView.frame
    frame.size.width = width
    textView.frame = frame
    container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
    layoutManager.ensureLayout(for: container)
    let used = layoutManager.usedRect(for: container)
    return ceil(used.height)
}

// MARK: - RowTextView

/// The text view used inside a bullet row. In INSERT mode it behaves like a small text editor,
/// but keeps outliner shortcuts: Enter creates a node, Tab indents, Esc returns to NORMAL.
public final class RowTextView: NSTextView, NSTextViewDelegate {

    weak var actionDelegate: RowActionDelegate?
    var nodeID: UUID?
    /// Tracks a plain `j` keystroke so that `jj` in INSERT mode returns to NORMAL.
    private var lastKeyWasPlainJ = false

    static func make() -> RowTextView {
        let view = RowTextView(frame: .zero)
        view.configure()
        return view
    }

    private func configure() {
        isEditable = false
        isSelectable = false
        isRichText = false
        importsGraphics = false
        allowsUndo = false
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = true
        isHorizontallyResizable = false
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        usesFindBar = false
        isFieldEditor = false
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false
        textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        delegate = self
    }

    public func textDidChange(_ notification: Notification) {
        guard let nodeID else { return }
        actionDelegate?.rowDidRequestTextChange(nodeID, text: string)
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // `jj` in INSERT mode returns to NORMAL, like Vim's `inoremap jj <Esc>`.
        if mods.isEmpty, event.characters == "j", !hasMarkedText() {
            if lastKeyWasPlainJ, let actionDelegate {
                let selection = selectedRange()
                let ns = string as NSString
                if selection.length == 0,
                   selection.location > 0,
                   selection.location <= ns.length,
                   ns.character(at: selection.location - 1) == 0x6A /* "j" */ {
                    // Remove the first `j`; the second one is swallowed and INSERT ends.
                    insertText("", replacementRange: NSRange(location: selection.location - 1, length: 1))
                    lastKeyWasPlainJ = false
                    actionDelegate.rowTextViewDidRequestEscape(self)
                    return
                }
            }
            lastKeyWasPlainJ = true
        } else {
            lastKeyWasPlainJ = false
        }

        if mods.contains(.command) {
            let lower = event.charactersIgnoringModifiers?.lowercased()
            if lower == "z" {
                if mods.contains(.shift) {
                    actionDelegate?.rowTextViewDidRequestRedo(self)
                } else {
                    actionDelegate?.rowTextViewDidRequestUndo(self)
                }
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                actionDelegate?.rowTextViewDidRequestToggleCheckbox(self)
                return
            }
            super.keyDown(with: event)
            return
        }

        if mods.isEmpty || mods == .shift {
            // While the Japanese IME is composing (marked text), let the IME handle Enter / Tab / Esc:
            // Enter confirms the conversion instead of creating a node, and Esc cancels the conversion
            // first instead of leaving INSERT mode.
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            switch event.keyCode {
            case 53: // Escape
                actionDelegate?.rowTextViewDidRequestEscape(self)
                return
            case 36, 76: // Return / Enter
                if mods.contains(.shift) {
                    insertText("\n", replacementRange: selectedRange())
                } else {
                    actionDelegate?.rowTextViewDidInsertNewline(self)
                }
                return
            case 48: // Tab
                actionDelegate?.rowTextViewDidRequestTab(self, shift: mods.contains(.shift))
                return
            case 51: // Delete (Backspace)
                let selection = selectedRange()
                if mods.isEmpty, selection.location == 0, selection.length == 0 {
                    actionDelegate?.rowTextViewDidRequestBackspaceAtStart(self)
                    return
                }
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    public override func paste(_ sender: Any?) {
        if let actionDelegate, actionDelegate.rowTextViewDidPaste(self, pasteboard: NSPasteboard.general) {
            return
        }
        super.paste(sender)
    }
}

// MARK: - BulletRowView

final class BulletRowView: RowView {

    private let textView = RowTextView.make()
    private var imageViews: [ImageAttachmentView] = []

    private weak var actionDelegate: RowActionDelegate?
    private var node: Node = Node()
    private var depth: Int = 0
    private var isCurrent = false
    private var isEditing = false
    private var searchQuery: String?
    private var baseDirectory: URL = URL(fileURLWithPath: "/")

    private var indentX: CGFloat = 16
    private var measuredTextHeight: CGFloat = 0
    private var foldHitRect = NSRect.zero
    private var checkboxHitRect = NSRect.zero
    /// Rendered UTF-16 offset of the NORMAL-mode block cursor, or nil when the cursor is hidden.
    private var cursorColumn: Int?
    private var cursorRect = NSRect.zero
    private var characterSelectionRange: NSRange?

    private let topPadding: CGFloat = 4
    private var lineHeight: CGFloat { Theme.bodyLineHeight }

    /// Caret position (UTF-16 offset in the raw Markdown) while editing in INSERT mode.
    override var caretRawOffset: Int? {
        isEditing ? textView.selectedRange().location : nil
    }

    /// Whether the NORMAL-mode block cursor is currently drawn on this row.
    var isCursorVisibleForTesting: Bool {
        cursorColumn != nil && !cursorRect.isEmpty
    }

    /// Testing helpers for the editing text view of an empty node.
    var isTextViewHiddenForTesting: Bool { textView.isHidden }
    var textViewHeightForTesting: CGFloat { textView.frame.height }

    init(nodeID: UUID, delegate: RowActionDelegate) {
        self.actionDelegate = delegate
        super.init(nodeID: nodeID)
        textView.nodeID = nodeID
        textView.actionDelegate = delegate
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Configuration

    func configure(node: Node, depth: Int, isCurrent: Bool, isEditing: Bool, searchQuery: String?, baseDirectory: URL, cursorColumn: Int? = nil) {
        self.node = node
        self.depth = depth
        self.isCurrent = isCurrent
        self.isEditing = isEditing
        self.searchQuery = searchQuery
        self.baseDirectory = baseDirectory
        self.cursorColumn = isEditing ? nil : cursorColumn
        textView.nodeID = nodeID
        textView.isEditable = isEditing
        textView.isSelectable = isEditing
        updateTextAppearance()
        updateImages(text: node.text)
        needsDisplay = true
    }

    /// Sets (or hides) the NORMAL-mode block cursor and recomputes its rectangle.
    func setCursorColumn(_ column: Int?) {
        if cursorColumn == column { return }
        cursorColumn = column
        updateCursorRect()
        needsDisplay = true
    }

    private func updateCursorRect() {
        guard let column = cursorColumn, !isEditing else {
            cursorRect = .zero
            return
        }
        let length = (textView.string as NSString).length
        if length == 0 {
            cursorRect = NSRect(x: textView.frame.minX - 1, y: topPadding, width: 8, height: max(lineHeight - 3, 16))
            return
        }
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
            cursorRect = .zero
            return
        }
        let clamped = min(max(column, 0), length - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: clamped)
        guard glyphIndex < layoutManager.numberOfGlyphs else {
            cursorRect = .zero
            return
        }
        var rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
        if rect.height < 4 { rect.size.height = lineHeight }
        if rect.width < 2 { rect.size.width = 8 }
        cursorRect = NSRect(
            x: textView.frame.minX + rect.minX - 1,
            y: textView.frame.minY + rect.minY,
            width: max(rect.width + 1, 8),
            height: max(rect.height, lineHeight - 4)
        )
    }

    private func updateTextAppearance() {
        if isEditing {
            textView.string = node.text
            let attributes = InlineRenderer.editingAttributes()
            textView.typingAttributes = attributes
            textView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (textView.string as NSString).length))
        } else {
            let rendered = InlineRenderer.render(
                node.text,
                isChecked: node.checkbox == true,
                searchQuery: searchQuery
            )
            textView.textStorage?.setAttributedString(rendered)
        }
        textView.needsDisplay = true
    }

    private func updateImages(text: String) {
        let images = ImageReference.extract(from: text)
        let newSignature = images.map { "\($0.source)|\($0.width ?? -1)|\($0.alt)" }
        let oldSignature = imageViews.map { "\($0.image.source)|\($0.image.width ?? -1)|\($0.image.alt)" }
        guard newSignature != oldSignature else { return }

        for view in imageViews { view.removeFromSuperview() }
        imageViews.removeAll()
        for image in images {
            let view = ImageAttachmentView(image: image, baseDirectory: baseDirectory)
            view.onResize = { [weak self] width in
                guard let self else { return }
                self.actionDelegate?.rowDidRequestResizeImage(self.nodeID, image: image, width: width)
            }
            view.onOpen = { [weak self] loaded, title in
                self?.actionDelegate?.rowDidRequestOpenLightbox(loaded, title: title)
            }
            view.onLoaded = { [weak self] in
                self?.actionDelegate?.rowDidRequestRelayout()
            }
            addSubview(view)
            imageViews.append(view)
        }
    }

    override func refreshSearch(query: String?) {
        guard searchQuery != query else { return }
        searchQuery = query
        if !isEditing { updateTextAppearance() }
    }

    /// Called on every keystroke in INSERT mode so images embedded in the text appear immediately.
    func refreshImages(for text: String) {
        node.text = text
        updateImages(text: text)
    }

    override func setCurrent(_ isCurrent: Bool) {
        self.isCurrent = isCurrent
        needsDisplay = true
    }

    override func setCharacterSelection(_ range: NSRange?) {
        if characterSelectionRange != range {
            characterSelectionRange = range
            needsDisplay = true
        }
    }

    // MARK: Editing

    override func beginEditing(caret: InsertCaret) {
        isEditing = true
        cursorColumn = nil
        cursorRect = .zero
        needsDisplay = true
        textView.isHidden = false
        textView.isEditable = true
        textView.isSelectable = true
        updateTextAppearance()
        window?.makeFirstResponder(textView)
        let length = (textView.string as NSString).length
        let location: Int
        switch caret {
        case .start: location = 0
        case .end: location = length
        case .index(let index): location = min(max(index, 0), length)
        }
        textView.setSelectedRange(NSRange(location: location, length: 0))
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
    }

    // MARK: Layout

    override func layoutRow(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        indentX = 16 + CGFloat(depth) * 22
        let contentX = indentX + 28
        let contentWidth = max(100, width - contentX - 16)

        var textHeight: CGFloat = 0
        if isEditing || !textView.string.isEmpty {
            let measured = sizeTextViewToFit(textView, width: contentWidth)
            textHeight = max(measured, lineHeight)
        } else if imageViews.isEmpty {
            // Empty node: reserve the same height as a one-line node so it does not look squashed.
            // (Image-only nodes keep their compact layout: the image takes the place of the text.)
            textHeight = lineHeight
        }
        measuredTextHeight = textHeight
        textView.isHidden = textView.string.isEmpty && !isEditing
        textView.frame = NSRect(x: contentX, y: topPadding, width: contentWidth, height: max(textHeight, 1))

        var cursorY = topPadding + textHeight
        if !imageViews.isEmpty {
            if textHeight > 0 { cursorY += 6 }
            for imageView in imageViews {
                let height = imageView.height(forMaxWidth: contentWidth)
                let imageWidth = imageView.displayWidth(forMaxWidth: contentWidth)
                imageView.frame = NSRect(x: contentX, y: cursorY, width: imageWidth, height: height)
                cursorY += height + 6
            }
            cursorY -= 6
        }

        let hasChildren = !node.children.isEmpty
        // The fold triangle / dot / checkbox all share the same marker column (centered at indentX + 17.5).
        let hitHeight = max(24, lineHeight)
        foldHitRect = hasChildren ? NSRect(x: indentX + 5, y: 1, width: 25, height: hitHeight) : .zero
        checkboxHitRect = node.checkbox != nil ? NSRect(x: indentX + 5, y: 1, width: 24, height: hitHeight) : .zero

        updateCursorRect()
        return cursorY + topPadding
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        if visualSelected {
            Theme.visualRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        } else if isCurrent {
            Theme.currentRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        }

        // Characterwise visual selection, drawn underneath the text view.
        drawCharacterSelection(characterSelectionRange, in: textView)

        // NORMAL-mode block cursor, drawn underneath the text view.
        if !cursorRect.isEmpty {
            Theme.accent.withAlphaComponent(0.32).setFill()
            NSBezierPath(roundedRect: cursorRect, xRadius: 2, yRadius: 2).fill()
        }

        let hasChildren = !node.children.isEmpty
        let markerCenter = NSPoint(x: indentX + 17.5, y: topPadding + lineHeight / 2 - 0.5)

        if let checked = node.checkbox {
            let box = NSRect(x: indentX + 11, y: topPadding + (lineHeight - 13) / 2, width: 13, height: 13)
            let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            if checked {
                Theme.accent.setFill()
                path.fill()
                let check = NSBezierPath()
                check.move(to: NSPoint(x: box.minX + 3, y: box.minY + 6.6))
                check.line(to: NSPoint(x: box.minX + 5.4, y: box.minY + 9.0))
                check.line(to: NSPoint(x: box.minX + 10.0, y: box.minY + 3.8))
                check.lineWidth = 1.8
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor.white.setStroke()
                check.stroke()
            } else {
                path.lineWidth = 1.4
                Theme.secondaryTextColor.setStroke()
                path.stroke()
            }
        } else if hasChildren {
            // One marker per node: nodes with children show only a triangle (down = open, right = folded).
            let path = NSBezierPath()
            if node.isFolded {
                path.move(to: NSPoint(x: markerCenter.x - 2.5, y: markerCenter.y - 4.5))
                path.line(to: NSPoint(x: markerCenter.x + 3.5, y: markerCenter.y))
                path.line(to: NSPoint(x: markerCenter.x - 2.5, y: markerCenter.y + 4.5))
            } else {
                path.move(to: NSPoint(x: markerCenter.x - 4.5, y: markerCenter.y - 2.5))
                path.line(to: NSPoint(x: markerCenter.x + 4.5, y: markerCenter.y - 2.5))
                path.line(to: NSPoint(x: markerCenter.x, y: markerCenter.y + 3.5))
            }
            path.close()
            (isCurrent ? Theme.accent : Theme.secondaryTextColor).setFill()
            path.fill()
        } else {
            // Leaf nodes show only a dot in the same column.
            let radius: CGFloat = 2.6
            let dot = NSBezierPath(ovalIn: NSRect(x: markerCenter.x - radius, y: markerCenter.y - radius, width: radius * 2, height: radius * 2))
            (isCurrent ? Theme.accent : Theme.tertiaryTextColor).setFill()
            dot.fill()
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !foldHitRect.isEmpty, foldHitRect.contains(point) {
            actionDelegate?.rowDidRequestToggleFold(nodeID)
            return
        }
        if !checkboxHitRect.isEmpty, checkboxHitRect.contains(point) {
            actionDelegate?.rowDidRequestToggleCheckbox(nodeID)
            return
        }
        if event.clickCount >= 2, !textView.isHidden {
            let textPoint = textView.convert(event.locationInWindow, from: nil)
            let index = textView.characterIndexForInsertion(at: textPoint)
            actionDelegate?.rowDidRequestEnterInsert(nodeID, caretIndex: index)
            return
        }
        actionDelegate?.rowDidRequestSelect(nodeID)
    }
}

// MARK: - CodeTextView

protocol CodeTextViewDelegate: AnyObject {
    func codeTextViewDidChange(_ textView: CodeTextView)
    func codeTextViewDidRequestEscape(_ textView: CodeTextView)
    func codeTextViewDidRequestUndo(_ textView: CodeTextView)
    func codeTextViewDidRequestRedo(_ textView: CodeTextView)
    func codeTextViewDidClick(_ textView: CodeTextView)
    func codeTextViewDidDoubleClick(_ textView: CodeTextView, event: NSEvent)
}

/// Text view used while editing a code block in INSERT mode.
/// Enter inserts a newline (keeping the current line's indentation), Tab inserts 4 spaces,
/// Shift+Tab removes up to 4 leading spaces, and Esc returns to NORMAL mode.
final class CodeTextView: NSTextView, NSTextViewDelegate {

    weak var codeDelegate: CodeTextViewDelegate?
    /// True only while INSERT editing is active. In NORMAL mode the view is read-only but selectable,
    /// and non-Command keys are forwarded to the outline editor.
    var isEditingMode = false
    var onNormalKeyDown: ((NSEvent) -> Void)?
    private var lastKeyWasPlainJ = false

    static func make() -> CodeTextView {
        let view = CodeTextView(frame: .zero)
        view.configure()
        return view
    }

    private func configure() {
        isEditable = false
        isSelectable = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = true
        isHorizontallyResizable = false
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        usesFindBar = false
        isFieldEditor = false
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false
        textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        insertionPointColor = Theme.codeTextColor
        delegate = self
    }

    public func textDidChange(_ notification: Notification) {
        codeDelegate?.codeTextViewDidChange(self)
    }

    public override func mouseDown(with event: NSEvent) {
        if !isEditingMode {
            codeDelegate?.codeTextViewDidClick(self)
            if event.clickCount >= 2 {
                codeDelegate?.codeTextViewDidDoubleClick(self, event: event)
                return
            }
        }
        super.mouseDown(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if !isEditingMode {
            // Read-only selection mode: Cmd+C / Cmd+A etc. work natively; everything else is an
            // outline NORMAL-mode key (j, k, v, i, ...) and is forwarded to the editor.
            if mods.contains(.command) {
                super.keyDown(with: event)
            } else {
                onNormalKeyDown?(event)
            }
            return
        }

        // `jj` in code editing returns to NORMAL, like in outline nodes.
        if mods.isEmpty, event.characters == "j", !hasMarkedText() {
            if lastKeyWasPlainJ, let codeDelegate {
                let selection = selectedRange()
                let ns = string as NSString
                if selection.length == 0,
                   selection.location > 0,
                   selection.location <= ns.length,
                   ns.character(at: selection.location - 1) == 0x6A /* "j" */ {
                    insertText("", replacementRange: NSRange(location: selection.location - 1, length: 1))
                    lastKeyWasPlainJ = false
                    codeDelegate.codeTextViewDidRequestEscape(self)
                    return
                }
            }
            lastKeyWasPlainJ = true
        } else {
            lastKeyWasPlainJ = false
        }

        if mods.contains(.command) {
            // Native undo/copy/paste while editing the raw fenced Markdown.
            super.keyDown(with: event)
            return
        }

        if mods.isEmpty || mods == .shift {
            // Let the Japanese IME handle Enter / Tab / Esc while it is composing (marked text),
            // so Enter confirms the conversion instead of inserting a newline.
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            switch event.keyCode {
            case 53: // Escape
                codeDelegate?.codeTextViewDidRequestEscape(self)
                return
            case 36, 76: // Return / Enter -> newline, keeping indentation
                insertNewlineWithIndent()
                return
            case 48: // Tab / Shift+Tab
                if mods.contains(.shift) {
                    unindentCurrentLine()
                } else {
                    insertText("    ", replacementRange: selectedRange())
                }
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    private func insertNewlineWithIndent() {
        let ns = string as NSString
        let selection = selectedRange()
        let location = min(max(selection.location, 0), ns.length)
        let before = ns.substring(to: location) as NSString
        let newline = before.range(of: "\n", options: .backwards).location
        let lineStart = newline == NSNotFound ? 0 : newline + 1
        let prefix = ns.substring(with: NSRange(location: lineStart, length: location - lineStart))
        var indent = ""
        for character in prefix {
            if character == " " || character == "\t" {
                indent.append(character)
            } else {
                break
            }
        }
        insertText("\n" + indent, replacementRange: selection)
    }

    private func unindentCurrentLine() {
        let ns = string as NSString
        let selection = selectedRange()
        let location = min(max(selection.location, 0), ns.length)
        let before = ns.substring(to: location) as NSString
        let newline = before.range(of: "\n", options: .backwards).location
        let lineStart = newline == NSNotFound ? 0 : newline + 1
        var count = 0
        while lineStart + count < location, count < 4, ns.character(at: lineStart + count) == 0x20 {
            count += 1
        }
        if count > 0 {
            insertText("", replacementRange: NSRange(location: lineStart, length: count))
        }
    }
}

// MARK: - CodeRowView

final class CodeRowView: RowView, CodeTextViewDelegate {

    private weak var actionDelegate: RowActionDelegate?
    private let session: DocumentSession
    private let codeTextView = CodeTextView.make()

    private var block = Node.CodeBlock()
    private var depth: Int = 0
    private var content: String = ""
    private var fileURL: URL?
    private var fileMissing = false
    private var watcher: LiveFileWatcher?

    private var isCurrent = false
    private(set) var isEditing = false
    private var copiedAt: Date?
    private var copyResetWorkItem: DispatchWorkItem?
    /// NORMAL-mode block cursor position (UTF-16 offset in the code), or nil when hidden.
    private var codeCursorColumn: Int?
    private var cursorRect = NSRect.zero
    private var characterSelectionRange: NSRange?

    private var boxRect = NSRect.zero
    private var openButtonRect = NSRect.zero
    private var copyButtonRect = NSRect.zero
    private var headerBaselineY: CGFloat = 0
    private var contentX: CGFloat = 0

    private let copyButtonWidth: CGFloat = 62

    init(nodeID: UUID, delegate: RowActionDelegate, session: DocumentSession) {
        self.actionDelegate = delegate
        self.session = session
        super.init(nodeID: nodeID)
        codeTextView.codeDelegate = self
        codeTextView.onNormalKeyDown = { [weak self] event in
            guard let self else { return }
            self.actionDelegate?.rowDidRequestForwardNormalKey(self.nodeID, event: event)
        }
        addSubview(codeTextView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        watcher = nil
        copyResetWorkItem?.cancel()
    }

    /// The referenced file makes a block read-only; plain code blocks can be edited in place.
    var isEditableCodeBlock: Bool { fileURL == nil }

    override var caretRawOffset: Int? {
        isEditing ? codeTextView.selectedRange().location : nil
    }

    func configure(node: Node, depth: Int, isCurrent: Bool) {
        guard case .codeBlock(let block) = node.kind else { return }
        self.block = block
        self.depth = depth
        self.isCurrent = isCurrent
        isEditing = false
        // Read-only in NORMAL mode, but still selectable so text can be selected and copied.
        codeTextView.isEditable = false
        codeTextView.isSelectable = true
        codeTextView.isEditingMode = false
        codeCursorColumn = nil

        if let path = block.filePath, !path.isEmpty {
            let baseDirectory = session.url.deletingLastPathComponent()
            let url = URL(fileURLWithPath: path, relativeTo: baseDirectory).standardizedFileURL
            fileURL = url
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                content = text.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
                fileMissing = false
            } else {
                content = block.content
                fileMissing = true
            }
            watcher = LiveFileWatcher(url: url) { [weak self] in
                self?.reloadFromDisk()
            }
        } else {
            fileURL = nil
            fileMissing = false
            content = block.content
            watcher = nil
        }
        updateCodeText()
        needsDisplay = true
    }

    override func setCurrent(_ isCurrent: Bool) {
        self.isCurrent = isCurrent
        needsDisplay = true
    }

    override func setCharacterSelection(_ range: NSRange?) {
        if characterSelectionRange != range {
            characterSelectionRange = range
            needsDisplay = true
        }
    }

    /// Sets (or hides) the NORMAL-mode block cursor inside the code text.
    func setCodeCursorColumn(_ column: Int?) {
        if codeCursorColumn == column { return }
        codeCursorColumn = column
        updateCursorRect()
        needsDisplay = true
    }

    private func updateCursorRect() {
        guard let column = codeCursorColumn, !isEditing else {
            cursorRect = .zero
            return
        }
        let ns = codeTextView.string as NSString
        let length = ns.length
        let lineHeight = ceil(Theme.codeFont.ascender - Theme.codeFont.descender + Theme.codeFont.leading)
        if length == 0 {
            cursorRect = NSRect(x: codeTextView.frame.minX - 1, y: codeTextView.frame.minY, width: 8, height: max(lineHeight, 17))
            return
        }
        guard let layoutManager = codeTextView.layoutManager, let container = codeTextView.textContainer else {
            cursorRect = .zero
            return
        }
        let clamped = min(max(column, 0), length - 1)
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: clamped)
        guard glyphIndex < layoutManager.numberOfGlyphs else {
            cursorRect = .zero
            return
        }
        var rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
        if rect.height < 4 { rect.size.height = lineHeight }
        if rect.width < 2 { rect.size.width = 8 }
        cursorRect = NSRect(
            x: codeTextView.frame.minX + rect.minX - 1,
            y: codeTextView.frame.minY + rect.minY,
            width: max(rect.width + 1, 8),
            height: max(rect.height, 17)
        )
    }

    private func updateCodeText() {
        let highlighted = SyntaxHighlighter.highlight(code: content, language: block.language)
        codeTextView.textStorage?.setAttributedString(highlighted)
        codeTextView.needsDisplay = true
    }

    private func reloadFromDisk() {
        guard let fileURL, !isEditing else { return }
        if let text = try? String(contentsOf: fileURL, encoding: .utf8) {
            let newContent = text.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            let wasMissing = fileMissing
            fileMissing = false
            if newContent != content {
                content = newContent
                updateCodeText()
                needsDisplay = true
                actionDelegate?.rowDidRequestRelayout()
            } else if wasMissing {
                needsDisplay = true
            }
        } else if !fileMissing {
            fileMissing = true
            needsDisplay = true
        }
    }

    // MARK: - Editing

    /// Fenced Markdown source shown while editing (temporarily undoes the code-block conversion).
    private func fencedSource() -> String {
        let info = block.language.isEmpty ? "" : block.language
        var lines = ["```" + info]
        lines.append(contentsOf: content.components(separatedBy: "\n"))
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    private var editingContentStart: Int {
        let info = block.language.isEmpty ? "" : block.language
        return (("```" + info) as NSString).length + 1
    }

    var draftMarkdown: String { codeTextView.string }
    override var editingTextForPosition: String? { isEditing ? codeTextView.string : nil }

    /// Converts a caret offset in the fenced draft to an offset in the code content.
    func contentOffset(forDraftCaret offset: Int) -> Int {
        let contentLength = (content as NSString).length
        return min(max(offset - editingContentStart, 0), contentLength)
    }

    override func beginEditing(caret: InsertCaret) {
        guard isEditableCodeBlock else { return }
        // Temporarily show the original fenced Markdown as a list-like editable row.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Theme.lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.bodyFont,
            .foregroundColor: Theme.textColor,
            .paragraphStyle: paragraph
        ]
        let source = fencedSource()
        codeTextView.string = source
        codeTextView.typingAttributes = attributes
        codeTextView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (source as NSString).length))
        codeTextView.insertionPointColor = Theme.textColor
        codeTextView.isEditable = true
        codeTextView.isSelectable = true
        codeTextView.isEditingMode = true
        isEditing = true
        codeCursorColumn = nil
        cursorRect = .zero
        needsDisplay = true
        window?.makeFirstResponder(codeTextView)
        let sourceLength = (source as NSString).length
        let prefix = editingContentStart
        let contentLength = (content as NSString).length
        let location: Int
        switch caret {
        case .start: location = min(prefix, sourceLength)
        case .end: location = min(prefix + contentLength, sourceLength)
        case .index(let index): location = min(prefix + min(max(index, 0), contentLength), sourceLength)
        }
        codeTextView.setSelectedRange(NSRange(location: location, length: 0))
        codeTextView.scrollRangeToVisible(NSRange(location: location, length: 0))
        needsDisplay = true
    }

    func endEditing() {
        guard isEditing else { return }
        isEditing = false
        codeTextView.isEditingMode = false
        codeTextView.isEditable = false
        codeTextView.isSelectable = true
        updateCodeText()
        needsDisplay = true
    }

    // MARK: - CodeTextViewDelegate

    func codeTextViewDidChange(_ textView: CodeTextView) {
        guard isEditing else { return }
        actionDelegate?.rowDidRequestRelayout()
    }

    func codeTextViewDidRequestEscape(_ textView: CodeTextView) {
        actionDelegate?.rowDidRequestEndCodeEditing(nodeID)
    }

    func codeTextViewDidRequestUndo(_ textView: CodeTextView) {
        actionDelegate?.rowDidRequestCodeUndo(nodeID)
    }

    func codeTextViewDidRequestRedo(_ textView: CodeTextView) {
        actionDelegate?.rowDidRequestCodeRedo(nodeID)
    }

    func codeTextViewDidClick(_ textView: CodeTextView) {
        actionDelegate?.rowDidRequestSelectPreservingFocus(nodeID)
    }

    func codeTextViewDidDoubleClick(_ textView: CodeTextView, event: NSEvent) {
        guard isEditableCodeBlock else {
            actionDelegate?.rowDidRequestEnterInsert(nodeID, caretIndex: nil)
            return
        }
        let point = textView.convert(event.locationInWindow, from: nil)
        let index = textView.characterIndexForInsertion(at: point)
        actionDelegate?.rowDidRequestEnterInsert(nodeID, caretIndex: index)
    }

    // MARK: - Copy

    private var isShowingCopied: Bool {
        guard let copiedAt else { return false }
        return Date().timeIntervalSince(copiedAt) < 1.5
    }

    /// Copies the code (or the live file's current content) to the clipboard and shows "✓ コピー" briefly.
    func performCopy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(content, forType: .string)
        copiedAt = Date()
        copyResetWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedAt = nil
            self?.needsDisplay = true
        }
        copyResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        needsDisplay = true
    }

    // MARK: Layout

    override func layoutRow(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        if isEditing {
            // List-like editing layout (bullet marker + raw fenced Markdown).
            let indentX = 16 + CGFloat(depth) * 22
            let editX = indentX + 28
            let editWidth = max(100, width - editX - 16)
            let textHeight = max(sizeTextViewToFit(codeTextView, width: editWidth), Theme.bodyLineHeight)
            codeTextView.frame = NSRect(x: editX, y: 4, width: editWidth, height: max(textHeight, 1))
            boxRect = .zero
            copyButtonRect = .zero
            openButtonRect = .zero
            return textHeight + 8
        }
        contentX = 16 + CGFloat(depth) * 22 + 4
        let boxWidth = max(140, width - contentX - 16)
        let innerPadding: CGFloat = 12
        let headerTop: CGFloat = 8
        let headerHeight: CGFloat = 16
        let codeTop = headerTop + headerHeight + 5
        let codeWidth = boxWidth - innerPadding * 2

        let minimumCodeHeight = max(18, codeLineHeight() + 2)
        var codeHeight = sizeTextViewToFit(codeTextView, width: codeWidth)
        if content.isEmpty {
            codeHeight = minimumCodeHeight
        }
        codeHeight = max(codeHeight, minimumCodeHeight)
        codeTextView.frame = NSRect(x: contentX + innerPadding, y: codeTop, width: codeWidth, height: codeHeight)

        headerBaselineY = headerTop
        let totalHeight = codeTop + codeHeight + 10
        boxRect = NSRect(x: contentX, y: 2, width: boxWidth, height: totalHeight - 4)

        // Header rects: copy button on the far right, optional file link to its left.
        copyButtonRect = NSRect(x: boxRect.maxX - 12 - copyButtonWidth, y: headerTop - 2, width: copyButtonWidth, height: 18)
        if let path = block.filePath, !path.isEmpty {
            let fileX = boxRect.minX + 80
            let fileWidth = max(40, copyButtonRect.minX - 8 - fileX)
            openButtonRect = NSRect(x: fileX, y: headerTop, width: fileWidth, height: 16)
        } else {
            openButtonRect = .zero
        }
        updateCursorRect()
        return totalHeight
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        if visualSelected {
            Theme.visualRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        } else if isCurrent {
            Theme.currentRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        }

        if isEditing {
            // Draw the same leaf dot as a bullet row while editing the raw fenced Markdown.
            let indentX = 16 + CGFloat(depth) * 22
            let markerCenter = NSPoint(x: indentX + 17.5, y: 4 + Theme.bodyLineHeight / 2 - 0.5)
            let radius: CGFloat = 2.6
            let dot = NSBezierPath(ovalIn: NSRect(x: markerCenter.x - radius, y: markerCenter.y - radius, width: radius * 2, height: radius * 2))
            (isCurrent ? Theme.accent : Theme.tertiaryTextColor).setFill()
            dot.fill()
            return
        }

        let path = NSBezierPath(roundedRect: boxRect, xRadius: 7, yRadius: 7)
        Theme.codeBackground.setFill()
        path.fill()
        Theme.codeBorderColor.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 1
        path.stroke()

        // Characterwise visual selection inside the code, drawn underneath the text view.
        drawCharacterSelection(characterSelectionRange, in: codeTextView)

        // NORMAL-mode block cursor inside the code, drawn underneath the text view.
        if !cursorRect.isEmpty {
            Theme.codeLinkColor.withAlphaComponent(0.38).setFill()
            NSBezierPath(roundedRect: cursorRect, xRadius: 2, yRadius: 2).fill()
        }

        // Header: language on the left.
        let languageText = block.language.isEmpty ? "code" : block.language
        let languageAttrs: [NSAttributedString.Key: Any] = [
            .font: Theme.smallBoldFont,
            .foregroundColor: Theme.codeSecondaryTextColor
        ]
        (languageText as NSString).draw(at: NSPoint(x: boxRect.minX + 12, y: headerBaselineY), withAttributes: languageAttrs)

        // Copy button.
        if !copyButtonRect.isEmpty {
            let copied = isShowingCopied
            let buttonPath = NSBezierPath(roundedRect: copyButtonRect, xRadius: 5, yRadius: 5)
            (copied ? Theme.codeLinkColor.withAlphaComponent(0.30) : Theme.codeButtonBackground).setFill()
            buttonPath.fill()
            let title = copied ? "✓ コピー" : "コピー"
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: copied ? Theme.codeLinkColor : Theme.codeTextColor,
                .paragraphStyle: paragraph
            ]
            let size = (title as NSString).size(withAttributes: attrs)
            let rect = NSRect(x: copyButtonRect.minX, y: copyButtonRect.midY - size.height / 2, width: copyButtonRect.width, height: size.height)
            (title as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: attrs)
        }

        // File reference (live code blocks).
        guard let filePath = block.filePath, !filePath.isEmpty, !openButtonRect.isEmpty else { return }
        var suffix = ""
        if fileMissing { suffix = "（見つかりません・スナップショット表示）" }
        let fileText = "↗ \(filePath)\(suffix)"
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        paragraph.alignment = .right
        let fileAttrs: [NSAttributedString.Key: Any] = [
            .font: Theme.smallFont,
            .foregroundColor: fileMissing ? Theme.codeSecondaryTextColor : Theme.codeLinkColor,
            .paragraphStyle: paragraph
        ]
        (fileText as NSString).draw(with: openButtonRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: fileAttrs)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !copyButtonRect.isEmpty, copyButtonRect.contains(point) {
            performCopy()
            return
        }
        if !openButtonRect.isEmpty, openButtonRect.contains(point), let fileURL, !fileMissing {
            NSWorkspace.shared.open(fileURL)
            return
        }
        if event.clickCount >= 2, !isEditing {
            if isEditableCodeBlock {
                let textPoint = codeTextView.convert(event.locationInWindow, from: nil)
                let index = codeTextView.characterIndexForInsertion(at: textPoint)
                actionDelegate?.rowDidRequestEnterInsert(nodeID, caretIndex: index)
            } else {
                actionDelegate?.rowDidRequestSelect(nodeID)
            }
            return
        }
        actionDelegate?.rowDidRequestSelect(nodeID)
    }

    // MARK: - Testing helpers

    var copyButtonRectForTesting: NSRect { copyButtonRect }
    var isShowingCopiedForTesting: Bool { isShowingCopied }
    var codeTextViewForTesting: CodeTextView { codeTextView }
    var isCodeCursorVisibleForTesting: Bool { codeCursorColumn != nil && !cursorRect.isEmpty }
}

// MARK: - TableTextView

protocol TableTextViewDelegate: AnyObject {
    func tableTextViewDidChange(_ textView: TableTextView)
    func tableTextViewDidRequestEscape(_ textView: TableTextView)
}

/// Text view used while editing a table's raw Markdown in INSERT mode.
final class TableTextView: NSTextView, NSTextViewDelegate {
    weak var tableDelegate: TableTextViewDelegate?
    var isEditingMode = false
    private var lastKeyWasPlainJ = false

    static func make() -> TableTextView {
        let view = TableTextView(frame: .zero)
        view.configure()
        return view
    }

    private func configure() {
        isEditable = false
        isSelectable = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        isVerticallyResizable = true
        isHorizontallyResizable = false
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        usesFindBar = false
        isFieldEditor = false
        textContainer?.widthTracksTextView = true
        textContainer?.heightTracksTextView = false
        textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        insertionPointColor = Theme.tableTextColor
        delegate = self
    }

    func textDidChange(_ notification: Notification) {
        tableDelegate?.tableTextViewDidChange(self)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if !isEditingMode {
            super.keyDown(with: event)
            return
        }
        // `jj` leaves table editing, like bullet/code editing.
        if mods.isEmpty, event.characters == "j", !hasMarkedText() {
            if lastKeyWasPlainJ, let tableDelegate {
                let selection = selectedRange()
                let ns = string as NSString
                if selection.length == 0,
                   selection.location > 0,
                   selection.location <= ns.length,
                   ns.character(at: selection.location - 1) == 0x6A {
                    insertText("", replacementRange: NSRange(location: selection.location - 1, length: 1))
                    lastKeyWasPlainJ = false
                    tableDelegate.tableTextViewDidRequestEscape(self)
                    return
                }
            }
            lastKeyWasPlainJ = true
        } else {
            lastKeyWasPlainJ = false
        }
        if mods.contains(.command) {
            super.keyDown(with: event)
            return
        }
        if mods.isEmpty || mods == .shift {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            if event.keyCode == 53 {
                tableDelegate?.tableTextViewDidRequestEscape(self)
                return
            }
        }
        super.keyDown(with: event)
    }
}

// MARK: - TableRowView

/// Renders a Markdown pipe table as a grid (header + body rows). `i` / `a` or double-click
/// edits the raw Markdown in place; leaving INSERT parses it back into the grid.
final class TableRowView: RowView, TableTextViewDelegate {

    private weak var actionDelegate: RowActionDelegate?
    private let textView = TableTextView.make()
    private var table = Node.Table()
    private var depth = 0
    private var isCurrent = false
    private(set) var isEditing = false
    private var boxRect = NSRect.zero
    private var columnWidths: [CGFloat] = []
    private var rowRects: [NSRect] = []
    private var renderedRows: [[NSAttributedString]] = []
    private let cellPaddingX: CGFloat = 10
    private let cellPaddingY: CGFloat = 6

    init(nodeID: UUID, delegate: RowActionDelegate) {
        self.actionDelegate = delegate
        super.init(nodeID: nodeID)
        textView.tableDelegate = self
        textView.isHidden = true
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(node: Node, depth: Int, isCurrent: Bool) {
        guard case .table(let table) = node.kind else { return }
        self.table = table
        self.depth = depth
        self.isCurrent = isCurrent
        needsDisplay = true
    }

    override func setCurrent(_ isCurrent: Bool) {
        self.isCurrent = isCurrent
        needsDisplay = true
    }

    var isEditingForTesting: Bool { isEditing }
    var draftMarkdown: String { textView.string }
    var tableTextViewForTesting: TableTextView { textView }
    override var editingTextForPosition: String? { isEditing ? textView.string : nil }

    override func beginEditing(caret: InsertCaret) {
        guard !isEditing else { return }
        isEditing = true
        let markdown = MarkdownDocument.serialize(OutlineDocument(nodes: [Node(kind: .table(table), text: "")]))
        let initial = markdown.hasSuffix("\n") ? String(markdown.dropLast()) : markdown
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = Theme.lineSpacing
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.bodyFont,
            .foregroundColor: Theme.textColor,
            .paragraphStyle: paragraph
        ]
        textView.isEditingMode = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.isHidden = false
        textView.string = initial
        textView.typingAttributes = attributes
        textView.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (initial as NSString).length))
        textView.insertionPointColor = Theme.textColor
        needsDisplay = true
        window?.makeFirstResponder(textView)
        let length = (initial as NSString).length
        let location: Int
        switch caret {
        case .start: location = 0
        case .end: location = length
        case .index(let index): location = min(max(index, 0), length)
        }
        textView.setSelectedRange(NSRange(location: location, length: 0))
    }

    func endEditing() {
        guard isEditing else { return }
        isEditing = false
        textView.isEditingMode = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isHidden = true
        needsDisplay = true
    }

    func tableTextViewDidChange(_ textView: TableTextView) {
        actionDelegate?.rowDidRequestRelayout()
    }

    func tableTextViewDidRequestEscape(_ textView: TableTextView) {
        actionDelegate?.rowDidRequestEndTableEditing(nodeID)
    }

    private func makeAttributed(_ text: String, header: Bool, alignment: Node.ColumnAlignment) -> NSAttributedString {
        let font = header ? Theme.tableHeaderFont : Theme.tableFont
        let rendered = InlineRenderer.render(text, baseFont: font, textColor: Theme.tableTextColor)
        let result = NSMutableAttributedString(attributedString: rendered)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = .byWordWrapping
        switch alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
        return result
    }

    override func layoutRow(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let contentX = 16 + CGFloat(depth) * 22 + 4
        let available = max(180, width - contentX - 16)
        if isEditing {
            // List-like editing layout (bullet marker + raw table Markdown).
            let indentX = 16 + CGFloat(depth) * 22
            let editX = indentX + 28
            let editWidth = max(100, width - editX - 16)
            let textHeight = max(sizeTextViewToFit(textView, width: editWidth), Theme.bodyLineHeight)
            textView.frame = NSRect(x: editX, y: 4, width: editWidth, height: max(textHeight, 1))
            boxRect = .zero
            columnWidths = []
            rowRects = []
            renderedRows = []
            return textHeight + 8
        }
        let columns = table.columnCount
        guard columns > 0 else {
            boxRect = .zero
            columnWidths = []
            rowRects = []
            renderedRows = []
            return 8
        }

        // Row 0 is the header.
        var rawRows: [[String]] = [table.header]
        for row in table.rows {
            var cells = row
            if cells.count < columns { cells += Array(repeating: "", count: columns - cells.count) }
            rawRows.append(Array(cells.prefix(columns)))
        }
        var rowsAttributed: [[NSAttributedString]] = []
        for (rowIndex, row) in rawRows.enumerated() {
            var cells: [NSAttributedString] = []
            for column in 0..<columns {
                let text = column < row.count ? row[column] : ""
                cells.append(makeAttributed(text, header: rowIndex == 0, alignment: table.alignment(forColumn: column)))
            }
            rowsAttributed.append(cells)
        }
        renderedRows = rowsAttributed

        // Natural column widths from single-line measurement, then shrink to fit the available width.
        var widths = [CGFloat](repeating: 48, count: columns)
        for (rowIndex, cells) in rowsAttributed.enumerated() {
            for column in 0..<columns {
                let size = cells[column].boundingRect(
                    with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                ).size
                let needed = ceil(size.width) + cellPaddingX * 2 + (rowIndex == 0 ? 2 : 0)
                widths[column] = max(widths[column], needed)
            }
        }
        let naturalTotal = widths.reduce(0, +)
        if naturalTotal > available {
            let minWidth: CGFloat = 44
            let flexible = max(available - minWidth * CGFloat(columns), 0)
            widths = widths.map { max(minWidth, floor(minWidth + flexible * ($0 / naturalTotal))) }
            var difference = widths.reduce(0, +) - available
            while difference > 0, let index = widths.indices.max(by: { widths[$0] < widths[$1] }), widths[index] > minWidth {
                let step = min(difference, widths[index] - minWidth, 8)
                widths[index] -= step
                difference -= step
            }
            if difference < 0, !widths.isEmpty {
                widths[widths.count - 1] += -difference
            }
        }
        columnWidths = widths
        let tableWidth = widths.reduce(0, +)

        // Row heights depend on wrapped cell text.
        var rowRects: [NSRect] = []
        var cursorY: CGFloat = 2
        for (rowIndex, cells) in rowsAttributed.enumerated() {
            var maxHeight: CGFloat = rowIndex == 0 ? 24 : 22
            for column in 0..<columns {
                let textWidth = max(widths[column] - cellPaddingX * 2, 10)
                let size = cells[column].boundingRect(
                    with: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                ).size
                maxHeight = max(maxHeight, ceil(size.height) + cellPaddingY * 2)
            }
            rowRects.append(NSRect(x: contentX, y: cursorY, width: tableWidth, height: maxHeight))
            cursorY += maxHeight
        }
        self.rowRects = rowRects
        boxRect = NSRect(x: contentX, y: 2, width: tableWidth, height: cursorY - 2)
        return boxRect.height + 4
    }

    override func draw(_ dirtyRect: NSRect) {
        if visualSelected {
            Theme.visualRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        } else if isCurrent {
            Theme.currentRowBackground.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 6, yRadius: 6).fill()
        }

        if isEditing {
            // Draw the same leaf dot as a bullet row while editing the raw table Markdown.
            let indentX = 16 + CGFloat(depth) * 22
            let markerCenter = NSPoint(x: indentX + 17.5, y: 4 + Theme.bodyLineHeight / 2 - 0.5)
            let radius: CGFloat = 2.6
            let dot = NSBezierPath(ovalIn: NSRect(x: markerCenter.x - radius, y: markerCenter.y - radius, width: radius * 2, height: radius * 2))
            (isCurrent ? Theme.accent : Theme.tertiaryTextColor).setFill()
            dot.fill()
            return
        }
        guard !boxRect.isEmpty else { return }

        let outerPath = NSBezierPath(roundedRect: boxRect, xRadius: 6, yRadius: 6)
        if let headerRow = rowRects.first {
            NSGraphicsContext.saveGraphicsState()
            outerPath.addClip()
            Theme.tableHeaderBackground.setFill()
            headerRow.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        // Grid lines.
        Theme.tableBorder.setStroke()
        let grid = NSBezierPath()
        grid.lineWidth = 1
        for rowRect in rowRects.dropFirst() {
            grid.move(to: NSPoint(x: boxRect.minX, y: rowRect.minY))
            grid.line(to: NSPoint(x: boxRect.maxX, y: rowRect.minY))
        }
        var xCursor = boxRect.minX
        if columnWidths.count > 1 {
            for column in 0..<(columnWidths.count - 1) {
                xCursor += columnWidths[column]
                grid.move(to: NSPoint(x: xCursor, y: boxRect.minY))
                grid.line(to: NSPoint(x: xCursor, y: boxRect.maxY))
            }
        }
        grid.stroke()
        outerPath.lineWidth = 1
        Theme.tableBorder.setStroke()
        outerPath.stroke()

        // Cell text.
        for (rowIndex, cells) in renderedRows.enumerated() where rowIndex < rowRects.count {
            let rowRect = rowRects[rowIndex]
            var cellX = boxRect.minX
            for column in 0..<min(cells.count, columnWidths.count) {
                let width = columnWidths[column]
                let textRect = NSRect(
                    x: cellX + cellPaddingX,
                    y: rowRect.minY + cellPaddingY,
                    width: max(width - cellPaddingX * 2, 10),
                    height: max(rowRect.height - cellPaddingY * 2, 10)
                )
                cells[column].draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
                cellX += width
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2, !isEditing {
            actionDelegate?.rowDidRequestEnterInsert(nodeID, caretIndex: nil)
            return
        }
        actionDelegate?.rowDidRequestSelect(nodeID)
    }
}

// MARK: - RawRowView

final class RawRowView: RowView {

    private weak var actionDelegate: RowActionDelegate?
    private let textView = NSTextView(frame: .zero)
    private var depth: Int = 0

    init(nodeID: UUID, delegate: RowActionDelegate) {
        self.actionDelegate = delegate
        super.init(nodeID: nodeID)
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        addSubview(textView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(node: Node, depth: Int) {
        self.depth = depth
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.codeFont,
            .foregroundColor: Theme.secondaryTextColor,
            .paragraphStyle: paragraph
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: node.text, attributes: attributes))
    }

    override func layoutRow(x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        let contentX = 16 + CGFloat(depth) * 22 + 4
        let contentWidth = max(100, width - contentX - 16)
        let height = max(sizeTextViewToFit(textView, width: contentWidth), max(18, codeLineHeight() + 2))
        textView.frame = NSRect(x: contentX, y: 4, width: contentWidth, height: height)
        return height + 8
    }

    override func mouseDown(with event: NSEvent) {
        actionDelegate?.rowDidRequestSelect(nodeID)
    }
}

// MARK: - LiveFileWatcher

/// Watches the directory that contains a file and calls `onChange` on the main thread
/// when something in that directory is written (used by live code-file references).
final class LiveFileWatcher {
    private var source: DispatchSourceFileSystemObject?

    init?(url: URL, onChange: @escaping () -> Void) {
        let directory = url.deletingLastPathComponent()
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                onChange()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        self.source = source
    }

    deinit {
        source?.cancel()
    }
}
