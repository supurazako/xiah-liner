import AppKit
import XiahLinerCore

public enum EditorMode: String {
    case normal = "NORMAL"
    case insert = "INSERT"
    case visual = "VISUAL"
}

public enum PaneDirection {
    case left, down, up, right, next
}

public enum SplitAxis {
    case vertical, horizontal
}

public enum PromptKind {
    case command, search
}

public protocol OutlineEditorDelegate: AnyObject {
    func editor(_ editor: OutlineEditorView, didChangeMode mode: EditorMode)
    func editor(_ editor: OutlineEditorView, didChangePendingKeys prefix: String?, hints: [KeyHint])
    func editor(_ editor: OutlineEditorView, didChangeZoom zoomNodeID: UUID?)
    func editor(_ editor: OutlineEditorView, didChangePosition position: String)
    func editor(_ editor: OutlineEditorView, didShowMessage message: String)
    func editor(_ editor: OutlineEditorView, didRequestPrompt kind: PromptKind, initialText: String)
    func editor(_ editor: OutlineEditorView, didRequestOpenDocument url: URL, nodeID: UUID?, in editor: OutlineEditorView)
    func editor(_ editor: OutlineEditorView, didRequestSplit axis: SplitAxis, target: ResolvedTarget?, in editor: OutlineEditorView)
    func editor(_ editor: OutlineEditorView, didRequestClosePane editor: OutlineEditorView)
    func editor(_ editor: OutlineEditorView, didRequestFocusPane direction: PaneDirection)
    func editorDidRequestHelp(_ editor: OutlineEditorView)
    func editorDidBecomeActive(_ editor: OutlineEditorView)
    /// A command such as `:touch` or `:mkdir` changed the files/folders in the workspace.
    func editorDidChangeWorkspace(_ editor: OutlineEditorView)
    /// `:tabnew [path]` — open a new tab (nil target = duplicate the current view).
    func editor(_ editor: OutlineEditorView, didRequestNewTab target: ResolvedTarget?)
    /// `:tabclose` — close the active tab.
    func editorDidRequestCloseTab(_ editor: OutlineEditorView)
    /// `gt` / `gT` — switch to the next (+1) or previous (-1) tab.
    func editor(_ editor: OutlineEditorView, didRequestSwitchTab offset: Int)
    /// `:sidebar` — collapse or restore the left file list.
    func editorDidRequestToggleSidebar(_ editor: OutlineEditorView)
}

/// The outliner editor: a vertically scrolling list of node rows with Vim-style modal keys,
/// folds, zoom, split-pane navigation, search, and undo/redo.
public final class OutlineEditorView: NSView, RowActionDelegate {

    public weak var delegate: OutlineEditorDelegate?

    public private(set) var session: DocumentSession
    public let workspace: Workspace
    public private(set) var documentRef: DocumentRef?

    public private(set) var zoomNodeID: UUID?
    public private(set) var currentID: UUID?
    public private(set) var mode: EditorMode = .normal
    public private(set) var pendingKeys: String?
    public private(set) var searchQuery: String?

    private enum VisualKind {
        case character
        case node
    }

    private var visualAnchorID: UUID?
    private var visualKind: VisualKind = .node
    /// Characterwise visual (`v`) anchor columns, in rendered text / code text offsets.
    private var visualAnchorColumn: Int = 0
    private var visualAnchorCodeColumn: Int = 0
    private var searchMatches: [UUID] = []

    private let scrollView = NSScrollView()
    private let canvas = FlippedCanvasView()
    private var orderedRows: [RowView] = []
    private var rowByID: [UUID: RowView] = [:]
    private var visibleNodes: [OutlineDocument.VisibleNode] = []
    private var lastLayoutWidth: CGFloat = 0
    private var lastLayoutHeight: CGFloat = 0

    private var undoStack: [OutlineDocument] = []
    private var redoStack: [OutlineDocument] = []
    private var registerText: String = ""

    /// NORMAL-mode block cursor: rendered UTF-16 offset of the character under the cursor.
    private var cursorColumn: Int = 0
    /// Desired column remembered while moving vertically between nodes (like Vim's curswant).
    private var preferredColumn: Int = 0
    /// NORMAL-mode block cursor inside a code block: UTF-16 offset in the code text.
    private var codeCursorColumn: Int = 0
    /// Caret offset in code content captured just before committing a fenced draft.
    private var pendingCodeCaretInContent: Int?
    /// Desired column remembered while moving between code blocks / nodes.
    private var codePreferredColumn: Int = 0

    // MARK: - Init

    public init(session: DocumentSession, workspace: Workspace, documentRef: DocumentRef? = nil) {
        self.session = session
        self.workspace = workspace
        self.documentRef = documentRef
        super.init(frame: .zero)

        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = canvas
        canvas.editor = self
        addSubview(scrollView)

        reloadRows(resetCurrent: true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Public API

    public var pathString: String {
        PathResolver.displayPath(
            documentRelativePath: workspace.relativePath(for: session.url),
            document: session.document,
            nodeID: zoomNodeID
        )
    }

    /// Vim-ruler style readout for the status bar: `3/12 (25%)` and, in INSERT mode, the caret column.
    public var positionText: String {
        let ids = visibleNodes.map(\.id)
        guard !ids.isEmpty, let current = currentID, let index = ids.firstIndex(of: current) else { return "" }
        let percent = Int((Double(index + 1) / Double(ids.count) * 100).rounded())
        var text = "\(index + 1)/\(ids.count) (\(percent)%)"
        if let node = session.document.node(id: current), case .codeBlock(let block) = node.kind {
            // In code blocks show line and column: at the block cursor in NORMAL, at the caret in INSERT.
            let offset: Int?
            let source: String
            if mode == .insert, let draft = rowFor(current)?.editingTextForPosition {
                offset = rowFor(current)?.caretRawOffset
                source = draft
            } else if mode == .normal {
                offset = codeCursorColumn
                source = block.content
            } else {
                offset = nil
                source = block.content
            }
            if let offset {
                let ns = source as NSString
                let clamped = min(max(offset, 0), ns.length)
                let lines = ns.substring(to: clamped).components(separatedBy: "\n")
                let column = (lines.last?.count ?? 0) + 1
                text += " · \(lines.count)行 \(column)列"
            }
        } else if mode == .insert, let rawCaret = rowFor(current)?.caretRawOffset {
            text += " · \(rawCaret + 1)列"
        }
        return text
    }

    public override var acceptsFirstResponder: Bool { true }

    public override func becomeFirstResponder() -> Bool {
        delegate?.editorDidBecomeActive(self)
        return true
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        let size = scrollView.contentSize
        var needsLayout = false
        if size.width > 0, abs(size.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = size.width
            needsLayout = true
        }
        if size.height > 0, abs(size.height - lastLayoutHeight) > 0.5 {
            lastLayoutHeight = size.height
            needsLayout = true
        }
        if needsLayout { layoutRows() }
    }

    /// Makes the editor the first responder and refreshes the status bar.
    public func focus() {
        window?.makeFirstResponder(self)
        delegate?.editorDidBecomeActive(self)
        notifyState()
    }

    /// Loads a different document (or the same document at a different zoom position) into this editor.
    public func load(session newSession: DocumentSession, documentRef ref: DocumentRef?, zoomNodeID newZoom: UUID?) {
        session = newSession
        documentRef = ref
        var zoom = newZoom
        if let candidate = zoom, newSession.document.node(id: candidate) == nil {
            zoom = nil
        }
        zoomNodeID = zoom
        mode = .normal
        visualAnchorID = nil
        pendingKeys = nil
        undoStack.removeAll()
        redoStack.removeAll()
        registerText = ""
        searchQuery = nil
        searchMatches = []
        currentID = nil
        cursorColumn = 0
        preferredColumn = 0
        codeCursorColumn = 0
        codePreferredColumn = 0
        reloadRows(resetCurrent: true)
        delegate?.editor(self, didChangeZoom: zoomNodeID)
        notifyState()
    }

    /// Called when the Markdown file was changed by another program.
    public func reloadFromSession() {
        if let zoom = zoomNodeID, session.document.node(id: zoom) == nil {
            zoomNodeID = nil
            delegate?.editor(self, didChangeZoom: nil)
        }
        if mode == .insert {
            mode = .normal
            delegate?.editor(self, didChangeMode: mode)
        }
        // The document was reloaded from disk: start the cursor at the beginning of the current node.
        cursorColumn = 0
        preferredColumn = 0
        codeCursorColumn = 0
        codePreferredColumn = 0
        recomputeSearchMatches()
        reloadRows()
        if mode == .normal { focus() }
    }

    // MARK: - State persistence helpers

    /// Index path of the zoom root (for saving the tab layout).
    public var zoomNodePathIndices: [Int]? {
        zoomNodeID.flatMap { session.document.indexPath(of: $0) }
    }

    /// Node titles from the document root to the zoom root (fallback if the tree changed).
    public var zoomNodePathTitles: [String]? {
        zoomNodeID.flatMap { id in session.document.lineage(of: id).map(\.displayTitle) }
    }

    public var currentNodePathIndices: [Int]? {
        currentID.flatMap { session.document.indexPath(of: $0) }
    }

    public var currentNodePathTitles: [String]? {
        currentID.flatMap { id in session.document.lineage(of: id).map(\.displayTitle) }
    }

    /// Restores the zoom root and current node (used when restoring saved tabs on launch).
    /// Does not take keyboard focus; the caller focuses the pane afterwards.
    public func restorePosition(zoomNodeID restoredZoom: UUID?, currentNodeID restoredCurrent: UUID?) {
        var zoom = restoredZoom
        if let candidate = zoom, session.document.node(id: candidate) == nil { zoom = nil }
        var target = restoredCurrent
        if let candidate = target, session.document.node(id: candidate) == nil { target = nil }

        // A current node outside the restored zoom scope means the zoom should fall back to the root.
        if let candidate = target, let zoomCandidate = zoom,
           !session.document.lineage(of: candidate).contains(where: { $0.id == zoomCandidate }) {
            zoom = nil
        }
        zoomNodeID = zoom

        // Unfold ancestors of the current node so it is visible.
        if let candidate = target, let path = session.document.indexPath(of: candidate), path.count > 1 {
            var document = session.document
            var changed = false
            for length in 1..<path.count {
                let ancestor = Array(path.prefix(length))
                if document.node(at: ancestor)?.isFolded == true {
                    document.update(at: ancestor) { $0.isFolded = false }
                    changed = true
                }
            }
            if changed { session.setDocument(document) }
        }

        cursorColumn = 0
        preferredColumn = 0
        codeCursorColumn = 0
        codePreferredColumn = 0
        currentID = target
        reloadRows()
        delegate?.editor(self, didChangeZoom: zoomNodeID)
        delegate?.editor(self, didChangeMode: mode)
        updateRowCursors()
        scrollCurrentToVisible()
    }

    /// Handles the result of the `:` command line or `/` search prompt.
    public func handlePrompt(kind: PromptKind, text: String) {
        switch kind {
        case .search:
            beginSearch(query: text)
        case .command:
            executeCommand(text)
        }
        // A command such as `:vsplit` or `:q` may have moved focus to another pane.
        // Only take focus back when no editor/text view took it over.
        let responder = window?.firstResponder
        if responder is OutlineEditorView || responder is RowTextView {
            return
        }
        focus()
    }

    /// Shows a message in the status bar (used by the app shell for non-editor messages).
    public func showStatusMessage(_ text: String) {
        showMessage(text)
    }

    /// Leaves INSERT / VISUAL mode and returns to NORMAL.
    /// Called by the shell when keyboard focus moves away from this editor (e.g. switching tabs),
    /// so the editor is never left in a mode whose text view is no longer first responder.
    public func endEditingModes() {
        if mode == .insert {
            exitInsertToNormal()
        } else if mode == .visual {
            cancelVisual(silent: true)
        }
    }

    /// Re-renders every row after the global font size changed.
    /// Only view attributes and layout are rebuilt; the document and cursor position are preserved.
    public func fontSizeDidChange() {
        if mode == .insert {
            exitInsertToNormal() // rebuilds rows with the new font and refocuses the editor
            scrollCurrentToVisible()
            return
        }
        let responder = window?.firstResponder
        let hadFocus = responder === self || responder is RowTextView || responder is CodeTextView
        reloadRows()
        scrollCurrentToVisible()
        if hadFocus { focus() }
    }

    /// Layout height of the visible row for `nodeID` (used by layout tests).
    public func rowHeightForTesting(_ nodeID: UUID) -> CGFloat {
        rowFor(nodeID)?.frame.height ?? 0
    }

    /// Frame of the visible row for `nodeID` in canvas coordinates (used by scroll tests).
    func rowFrameForTesting(_ nodeID: UUID) -> NSRect {
        rowFor(nodeID)?.frame ?? .zero
    }

    /// Vertical scroll offset and visible height of the outline scroll view (used by scroll tests).
    var scrollOffsetForTesting: CGFloat { scrollView.contentView.bounds.origin.y }
    var visibleHeightForTesting: CGFloat { scrollView.contentView.bounds.height }

    /// Titles of the rows currently shown in the view (used by tests).
    var visibleNodeTitlesForTesting: [String] {
        visibleNodes.map { $0.node.isBullet ? $0.node.text : $0.node.displayTitle }
    }
    /// The code row view for `nodeID` (used by tests).
    func codeRowForTesting(_ nodeID: UUID) -> CodeRowView? { rowFor(nodeID) as? CodeRowView }
    /// The bullet row view for `nodeID` (used by tests).
    func bulletRowForTesting(_ nodeID: UUID) -> BulletRowView? { rowFor(nodeID) as? BulletRowView }
    /// The table row view for `nodeID` (used by tests).
    func tableRowForTesting(_ nodeID: UUID) -> TableRowView? { rowFor(nodeID) as? TableRowView }
    /// Current NORMAL-mode cursor column inside a code block (UTF-16 offset).
    var codeCursorColumnForTesting: Int { codeCursorColumn }
    /// Whether the current code row is drawing its NORMAL-mode block cursor.
    var isCodeCursorVisibleForTesting: Bool {
        (rowFor(currentID) as? CodeRowView)?.isCodeCursorVisibleForTesting ?? false
    }
    /// Current NORMAL-mode cursor column (rendered UTF-16 offset), used by tests.
    var cursorColumnForTesting: Int { cursorColumn }
    /// Whether the current row is currently drawing the NORMAL-mode block cursor.
    var isCursorVisibleForTesting: Bool {
        (rowFor(currentID) as? BulletRowView)?.isCursorVisibleForTesting ?? false
    }

    // MARK: - Layout & rows

    private func notifyState() {
        delegate?.editor(self, didChangeMode: mode)
        delegate?.editor(self, didChangePendingKeys: pendingKeys, hints: pendingKeys.map { Keymap.hints(forPrefix: $0) } ?? [])
        delegate?.editor(self, didChangeZoom: zoomNodeID)
        notifyPosition()
    }

    private func notifyPosition() {
        delegate?.editor(self, didChangePosition: positionText)
    }

    private func showMessage(_ text: String) {
        delegate?.editor(self, didShowMessage: text)
    }

    private func reloadRows(resetCurrent: Bool = false, scrollToCurrent: Bool = false) {
        let visible = session.document.visibleNodes(under: zoomNodeID)
        visibleNodes = visible

        for row in orderedRows {
            row.removeFromSuperview()
        }
        orderedRows.removeAll()
        rowByID.removeAll()

        let visibleIDs = Set(visible.map(\.id))
        if resetCurrent || currentID == nil || !(currentID.map { visibleIDs.contains($0) } ?? false) {
            if let current = currentID, !visibleIDs.contains(current) {
                // Keep the nearest visible ancestor of the previous current node.
                let lineage = session.document.lineage(of: current)
                if let ancestor = lineage.reversed().first(where: { visibleIDs.contains($0.id) }) {
                    currentID = ancestor.id
                } else {
                    currentID = visible.first?.id
                }
            } else {
                currentID = visible.first?.id
            }
        }

        syncCursorToCurrentNode()
        let baseDirectory = session.url.deletingLastPathComponent()
        for item in visible {
            let row: RowView
            switch item.node.kind {
            case .bullet:
                let bulletRow = BulletRowView(nodeID: item.id, delegate: self)
                bulletRow.configure(
                    node: item.node,
                    depth: item.depth,
                    isCurrent: item.id == currentID,
                    isEditing: false,
                    searchQuery: searchQuery,
                    baseDirectory: baseDirectory
                )
                row = bulletRow
            case .codeBlock:
                let codeRow = CodeRowView(nodeID: item.id, delegate: self, session: session)
                codeRow.configure(node: item.node, depth: item.depth, isCurrent: item.id == currentID)
                row = codeRow
            case .table:
                let tableRow = TableRowView(nodeID: item.id, delegate: self)
                tableRow.configure(node: item.node, depth: item.depth, isCurrent: item.id == currentID)
                row = tableRow
            case .raw:
                let rawRow = RawRowView(nodeID: item.id, delegate: self)
                rawRow.configure(node: item.node, depth: item.depth)
                row = rawRow
            }
            canvas.addSubview(row)
            orderedRows.append(row)
            rowByID[item.id] = row
        }
        applyVisualSelection()
        layoutRows()
        updateRowCursors()
        if scrollToCurrent { scrollCurrentToVisible() }
    }

    private func layoutRows() {
        let width = max(lastLayoutWidth > 0 ? lastLayoutWidth : scrollView.contentSize.width, 320)
        var y: CGFloat = 6
        for row in orderedRows {
            let height = row.layoutRow(x: 0, y: y, width: width)
            row.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height + 2
        }
        let visibleHeight = scrollView.contentSize.height
        // Reserve one viewport of blank space below the content so that any row (including the
        // last one) can be scrolled up to the top of the view, even when the document is short.
        let contentHeight = max(y + 24, visibleHeight) + visibleHeight
        canvas.frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
    }

    private func rowFor(_ id: UUID?) -> RowView? {
        guard let id else { return nil }
        return rowByID[id]
    }

    private func scrollCurrentToVisible() {
        guard let row = rowFor(currentID) else { return }
        canvas.scrollToVisible(row.frame.insetBy(dx: 0, dy: -10))
    }

    private enum ScrollPosition {
        case top, center, bottom
    }

    /// `zz` / `zt` / `zb`: move the viewport so the current row sits at the center, top, or bottom.
    private func scrollCurrentTo(_ position: ScrollPosition) {
        guard let row = rowFor(currentID) else { return }
        let clipView = scrollView.contentView
        let visibleHeight = clipView.bounds.height > 0 ? clipView.bounds.height : scrollView.contentSize.height
        guard visibleHeight > 0 else { return }
        let maxY = max(0, canvas.frame.height - visibleHeight)
        let targetY: CGFloat
        switch position {
        case .top:
            targetY = row.frame.minY
        case .center:
            targetY = row.frame.midY - visibleHeight / 2
        case .bottom:
            targetY = row.frame.maxY - visibleHeight
        }
        var origin = clipView.bounds.origin
        origin.y = min(max(targetY, 0), maxY)
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func setCurrent(_ id: UUID?, scroll: Bool = true) {
        currentID = id
        syncCursorToCurrentNode()
        for row in orderedRows {
            row.setCurrent(row.nodeID == id)
        }
        applyVisualSelection()
        updateRowCursors()
        if scroll { scrollCurrentToVisible() }
    }

    private func applyVisualSelection() {
        guard mode == .visual, visualKind == .node, let anchor = visualAnchorID, let current = currentID else {
            for row in orderedRows { row.setVisualSelected(false) }
            return
        }
        let ids = visibleNodes.map(\.id)
        guard let a = ids.firstIndex(of: anchor), let b = ids.firstIndex(of: current) else {
            for row in orderedRows { row.setVisualSelected(false) }
            return
        }
        let selected = Set(ids[min(a, b)...max(a, b)])
        for row in orderedRows {
            row.setVisualSelected(selected.contains(row.nodeID))
        }
    }

    // MARK: - Undo / redo

    private func pushUndoSnapshot() {
        undoStack.append(session.document)
        if undoStack.count > 200 {
            undoStack.removeFirst(undoStack.count - 200)
        }
        redoStack.removeAll()
    }

    @objc public func performUndo(_ sender: Any?) {
        undoInternal()
    }

    @objc public func performRedo(_ sender: Any?) {
        redoInternal()
    }

    private func undoInternal() {
        if mode == .insert { exitInsertToNormal() }
        guard let previous = undoStack.popLast() else {
            showMessage("これ以上元に戻せません")
            return
        }
        redoStack.append(session.document)
        restore(previous)
        showMessage("元に戻しました")
    }

    private func redoInternal() {
        if mode == .insert { exitInsertToNormal() }
        guard let next = redoStack.popLast() else {
            showMessage("やり直せる操作がありません")
            return
        }
        undoStack.append(session.document)
        restore(next)
        showMessage("やり直しました")
    }

    private func restore(_ document: OutlineDocument) {
        session.setDocument(document)
        if let zoom = zoomNodeID, document.node(id: zoom) == nil {
            zoomNodeID = nil
            delegate?.editor(self, didChangeZoom: nil)
        }
        if let current = currentID, document.node(id: current) == nil {
            currentID = nil
        }
        if let anchor = visualAnchorID, document.node(id: anchor) == nil {
            visualAnchorID = nil
        }
        recomputeSearchMatches()
        reloadRows()
        if mode == .normal { focus() }
    }

    // MARK: - Key handling (NORMAL / VISUAL)

    public override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Alt+Shift+Up/Down is an alias for K / J (moving nodes), like Dynalist.
        if mods.contains(.option) && mods.contains(.shift) {
            if event.keyCode == 126 { moveCurrentNode(by: -1); return }
            if event.keyCode == 125 { moveCurrentNode(by: 1); return }
        }

        if mods.contains(.command) {
            if event.keyCode == 36 || event.keyCode == 76 {
                toggleCheckboxCurrent()
                return
            }
            super.keyDown(with: event)
            return
        }

        if mods.contains(.control) {
            let lower = event.charactersIgnoringModifiers?.lowercased()
            if lower == "w" {
                setPendingKeys("ctrl+w")
                return
            }
            if lower == "r" {
                redoInternal()
                return
            }
            if lower == "d" {
                moveCurrent(by: 10)
                return
            }
            if lower == "u" {
                moveCurrent(by: -10)
                return
            }
            super.keyDown(with: event)
            return
        }

        // Escape cancels the pending prefix, VISUAL mode, or the search highlight.
        if event.keyCode == 53 {
            if pendingKeys != nil {
                setPendingKeys(nil)
                return
            }
            if mode == .visual {
                cancelVisual()
                return
            }
            if searchQuery != nil {
                clearSearch()
                return
            }
            return
        }

        // Tab / Shift+Tab in NORMAL mode and nodewise VISUAL mode (V).
        if event.keyCode == 48, pendingKeys == nil {
            if mode == .visual {
                if visualKind == .node {
                    indentVisualSelection(shift: mods.contains(.shift))
                }
                return
            }
            let changed = mods.contains(.shift) ? outdentCurrent() : indentCurrent()
            if changed {
                reloadRows()
                setCurrent(currentID)
                focus()
            }
            return
        }

        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty else {
            super.keyDown(with: event)
            return
        }

        if let prefix = pendingKeys {
            handlePending(prefix: prefix, key: characters)
        } else if mode == .visual {
            handleVisual(key: characters)
        } else {
            handleNormal(key: characters)
        }
    }

    private func handleNormal(key: String) {
        switch key {
        case ":":
            delegate?.editor(self, didRequestPrompt: .command, initialText: "")
        case "/":
            delegate?.editor(self, didRequestPrompt: .search, initialText: searchQuery ?? "")
        case "?":
            delegate?.editorDidRequestHelp(self)
        case "n":
            nextMatch(backward: false)
        case "N":
            nextMatch(backward: true)
        case "i":
            enterInsertAtCursor(.beforeCursor)
        case "a":
            enterInsertAtCursor(.afterCursor)
        case "I":
            enterInsertAtCursor(.firstNonBlank)
        case "A":
            enterInsertAtCursor(.end)
        case "o", "\r":
            insertNodeAndEdit(below: true)
        case "O":
            insertNodeAndEdit(below: false)
        case "j":
            moveCurrent(by: 1)
        case "k":
            moveCurrent(by: -1)
        case "h":
            moveCursorHorizontally(by: -1)
        case "l":
            moveCursorHorizontally(by: 1)
        case "H":
            moveToParentNode()
        case "L":
            moveToFirstChildNode()
        case "w":
            moveCursorByWord(.nextWordStart)
        case "b":
            moveCursorByWord(.prevWordStart)
        case "e":
            moveCursorByWord(.wordEnd)
        case "0":
            moveCursorToEdge(.start)
        case "^":
            moveCursorToEdge(.firstNonBlank)
        case "$":
            moveCursorToEdge(.end)
        case "g":
            setPendingKeys("g")
        case "G":
            moveCurrentToEdge(first: false)
        case "{":
            moveToSibling(next: false)
        case "}":
            moveToSibling(next: true)
        case "J":
            moveCurrentNode(by: 1)
        case "K":
            moveCurrentNode(by: -1)
        case "z":
            setPendingKeys("z")
        case "d":
            setPendingKeys("d")
        case "c":
            setPendingKeys("c")
        case "y":
            setPendingKeys("y")
        case "r":
            setPendingKeys("r")
        case "p":
            paste(below: true)
        case "P":
            paste(below: false)
        case "u":
            undoInternal()
        case "x":
            deleteCharacterAtCursor()
        case "v":
            beginVisual(kind: .character)
        case "V":
            beginVisual(kind: .node)
        case "-":
            zoomOut()
        default:
            unknownKey(key)
        }
    }

    private func handleVisual(key: String) {
        switch visualKind {
        case .node:
            handleNodeVisual(key: key)
        case .character:
            handleCharacterVisual(key: key)
        }
    }

    private func handleNodeVisual(key: String) {
        switch key {
        case "j":
            moveCurrent(by: 1)
        case "k":
            moveCurrent(by: -1)
        case "G":
            moveCurrentToEdge(first: false)
        case "g":
            setPendingKeys("g")
        case "d", "x":
            let ids = visualSelectedIDs()
            cancelVisual(silent: true)
            deleteNodes(ids)
        case "y":
            let ids = visualSelectedIDs()
            yankNodes(ids)
            cancelVisual(silent: true)
        case "V":
            cancelVisual()
        case "v":
            beginVisual(kind: .character)
        default:
            unknownKey(key)
        }
    }

    private func handleCharacterVisual(key: String) {
        switch key {
        case "h":
            moveCursorHorizontally(by: -1)
        case "l":
            moveCursorHorizontally(by: 1)
        case "w":
            moveCursorByWord(.nextWordStart)
        case "b":
            moveCursorByWord(.prevWordStart)
        case "e":
            moveCursorByWord(.wordEnd)
        case "0":
            moveCursorToEdge(.start)
        case "^":
            moveCursorToEdge(.firstNonBlank)
        case "$", "G":
            moveCursorToEdge(.end)
        case "g":
            setPendingKeys("g")
        case "y":
            yankCharacterSelection()
        case "d", "x":
            deleteCharacterSelection(change: false)
        case "c":
            deleteCharacterSelection(change: true)
        case "v":
            cancelVisual()
        case "V":
            beginVisual(kind: .node)
        case "j", "k":
            showMessage("文字選択中は h/l/w/b/e/0/^/$ で移動（ノード選択は V）")
        default:
            unknownKey(key)
        }
    }

    private func handlePending(prefix: String, key: String) {
        let lower = key.lowercased()
        switch prefix {
        case "g":
            setPendingKeys(nil)
            if mode == .visual, visualKind == .character {
                if key == "g" {
                    moveCursorToEdge(.start)
                } else {
                    unknownKey("g \(key)")
                }
            } else if key == "g" {
                moveCurrentToEdge(first: true)
            } else if key == "t" {
                delegate?.editor(self, didRequestSwitchTab: 1)
            } else if key == "T" {
                delegate?.editor(self, didRequestSwitchTab: -1)
            } else {
                unknownKey("g \(key)")
            }
        case "z":
            setPendingKeys(nil)
            switch key {
            case "a":
                if let id = currentID { toggleFold(id) }
            case "o":
                if let id = currentID { setFold(id, folded: false) }
            case "c":
                if let id = currentID { setFold(id, folded: true) }
            case "M":
                setFoldAll(true)
            case "R":
                setFoldAll(false)
            case "m":
                foldOneLevel()
            case "r":
                unfoldOneLevel()
            case "z":
                scrollCurrentTo(.center)
            case "t":
                scrollCurrentTo(.top)
            case "b":
                scrollCurrentTo(.bottom)
            case "i":
                zoomToCurrentNode()
            default:
                unknownKey("z \(key)")
            }
        case "d", "c", "y":
            if key == "i" || key == "a" {
                setPendingKeys(prefix + key)
                return
            }
            setPendingKeys(nil)
            switch prefix {
            case "d":
                switch key {
                case "d":
                    if let id = currentID { deleteNodes([id]) }
                case "j":
                    deleteNodes(siblingIDs(offset: 1))
                case "k":
                    deleteNodes(siblingIDs(offset: -1))
                default:
                    unknownKey("d \(key)")
                }
            case "y":
                switch key {
                case "y":
                    if let id = currentID { yankNodes([id]) }
                case "j":
                    yankNodes(siblingIDs(offset: 1))
                case "k":
                    yankNodes(siblingIDs(offset: -1))
                default:
                    unknownKey("y \(key)")
                }
            default:
                unknownKey("c \(key)")
            }
        case "di", "da", "ci", "ca", "yi", "ya":
            setPendingKeys(nil)
            guard let op = prefix.first.map(String.init), isTextObjectKey(key) else {
                unknownKey("\(prefix) \(key)")
                return
            }
            performTextObject(op: op, inner: prefix.hasSuffix("i"), key: key)
        case "r":
            setPendingKeys(nil)
            replaceCharacterAtCursor(with: key)
        case "ctrl+w":
            setPendingKeys(nil)
            switch lower {
            case "h": delegate?.editor(self, didRequestFocusPane: .left)
            case "j": delegate?.editor(self, didRequestFocusPane: .down)
            case "k": delegate?.editor(self, didRequestFocusPane: .up)
            case "l": delegate?.editor(self, didRequestFocusPane: .right)
            case "w": delegate?.editor(self, didRequestFocusPane: .next)
            default: unknownKey("Ctrl+w \(key)")
            }
        default:
            setPendingKeys(nil)
            unknownKey(key)
        }
    }

    private func setPendingKeys(_ prefix: String?) {
        pendingKeys = prefix
        delegate?.editor(self, didChangePendingKeys: prefix, hints: prefix.map { Keymap.hints(forPrefix: $0) } ?? [])
    }

    private func unknownKey(_ key: String) {
        let display: String
        switch key {
        case "\r": display = "Enter"
        case "\t": display = "Tab"
        case " ": display = "Space"
        default: display = key
        }
        showMessage("未定義: `\(display)`（? でキー一覧）")
    }

    private func setActive() {
        delegate?.editorDidBecomeActive(self)
    }

    // MARK: - NORMAL-mode cursor position

    private enum InsertStart {
        case beforeCursor
        case afterCursor
        case firstNonBlank
        case end
    }

    private enum WordMotion {
        case nextWordStart
        case prevWordStart
        case wordEnd
    }

    private enum CursorEdge {
        case start
        case firstNonBlank
        case end
    }

    private func currentMapping() -> RenderMapping? {
        guard let id = currentID, let node = session.document.node(id: id), node.isBullet else { return nil }
        return InlineRenderer.renderMapping(node.text)
    }

    /// Recomputes the cursor column for the current node, remembering the preferred column
    /// while moving between nodes of different lengths.
    private func syncCursorToCurrentNode() {
        if let id = currentID, let node = session.document.node(id: id), case .codeBlock(let block) = node.kind {
            let length = (block.content as NSString).length
            codeCursorColumn = length > 0 ? min(max(codePreferredColumn, 0), length - 1) : 0
            return
        }
        guard let mapping = currentMapping() else {
            cursorColumn = 0
            return
        }
        let length = mapping.renderedLength
        cursorColumn = length > 0 ? min(max(preferredColumn, 0), length - 1) : 0
    }

    private func updateRowCursors() {
        for row in orderedRows {
            if let bullet = row as? BulletRowView {
                bullet.setCursorColumn(row.nodeID == currentID && mode == .normal ? cursorColumn : nil)
                bullet.setCharacterSelection(characterSelectionRange(for: row.nodeID))
            } else if let codeRow = row as? CodeRowView {
                codeRow.setCodeCursorColumn(row.nodeID == currentID && mode == .normal ? codeCursorColumn : nil)
                codeRow.setCharacterSelection(characterSelectionRange(for: row.nodeID))
            }
        }
        notifyPosition()
    }

    /// Inclusive rendered/code range selected in characterwise visual (`v`) for the current node.
    private func characterSelectionRange(for nodeID: UUID) -> NSRange? {
        guard mode == .visual, visualKind == .character, nodeID == currentID else { return nil }
        guard let node = session.document.node(id: nodeID) else { return nil }
        if case .codeBlock(let block) = node.kind {
            let length = (block.content as NSString).length
            guard length > 0 else { return nil }
            let a = min(max(visualAnchorCodeColumn, 0), length - 1)
            let b = min(max(codeCursorColumn, 0), length - 1)
            return NSRange(location: min(a, b), length: abs(a - b) + 1)
        }
        guard node.isBullet else { return nil }
        let mapping = InlineRenderer.renderMapping(node.text)
        let length = mapping.renderedLength
        guard length > 0 else { return nil }
        let a = min(max(visualAnchorColumn, 0), length - 1)
        let b = min(max(cursorColumn, 0), length - 1)
        return NSRange(location: min(a, b), length: abs(a - b) + 1)
    }

    private func isWordUnit(_ unit: unichar) -> Bool {
        // Surrogate pairs (emoji, rare kanji) are treated as word characters.
        if unit >= 0xD800, unit <= 0xDFFF { return true }
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.alphanumerics.contains(scalar) || unit == 0x5F // "_"
    }

    private func isWhitespaceUnit(_ unit: unichar) -> Bool {
        if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D { return true }
        guard let scalar = UnicodeScalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private func setCursorColumn(_ column: Int) {
        guard let mapping = currentMapping() else { return }
        let length = mapping.renderedLength
        cursorColumn = length > 0 ? min(max(column, 0), length - 1) : 0
        preferredColumn = cursorColumn
        updateRowCursors()
        scrollCurrentToVisible()
    }

    // MARK: - Code block cursor motions (NORMAL mode)

    private func currentCodeBlock() -> Node.CodeBlock? {
        guard let id = currentID, let node = session.document.node(id: id), case .codeBlock(let block) = node.kind else { return nil }
        return block
    }

    private func setCodeCursorColumn(_ column: Int) {
        guard let block = currentCodeBlock() else { return }
        let length = (block.content as NSString).length
        codeCursorColumn = length > 0 ? min(max(column, 0), length - 1) : 0
        codePreferredColumn = codeCursorColumn
        updateRowCursors()
        scrollCurrentToVisible()
    }

    /// Start/end (exclusive) of the code line that contains `offset`.
    private func codeLineBounds(_ ns: NSString, at offset: Int) -> (start: Int, end: Int) {
        let length = ns.length
        guard length > 0 else { return (0, 0) }
        let clamped = min(max(offset, 0), length - 1)
        var start = clamped
        while start > 0, ns.character(at: start - 1) != 0x0A { start -= 1 }
        var end = clamped
        while end < length, ns.character(at: end) != 0x0A { end += 1 }
        return (start, end)
    }

    private func moveCodeCursorByWord(_ motion: WordMotion, in text: String) {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return }
        var index = min(max(codeCursorColumn, 0), length - 1)
        switch motion {
        case .nextWordStart:
            let startUnit = ns.character(at: index)
            if isWhitespaceUnit(startUnit) {
                while index < length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            } else if isWordUnit(startUnit) {
                while index < length, isWordUnit(ns.character(at: index)) { index += 1 }
            } else {
                while index < length, !isWhitespaceUnit(ns.character(at: index)), !isWordUnit(ns.character(at: index)) { index += 1 }
            }
            while index < length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            if index >= length { index = length - 1 }
            setCodeCursorColumn(index)

        case .prevWordStart:
            var target = index - 1
            guard target >= 0 else { return }
            while target > 0, isWhitespaceUnit(ns.character(at: target)) { target -= 1 }
            let unit = ns.character(at: target)
            if isWordUnit(unit) {
                while target > 0, isWordUnit(ns.character(at: target - 1)) { target -= 1 }
            } else {
                while target > 0, !isWhitespaceUnit(ns.character(at: target - 1)), !isWordUnit(ns.character(at: target - 1)) { target -= 1 }
            }
            setCodeCursorColumn(target)

        case .wordEnd:
            var target = index
            let unit = ns.character(at: target)
            if !isWhitespaceUnit(unit), isWordUnit(unit), target + 1 < length, isWordUnit(ns.character(at: target + 1)) {
                target += 1
                while target + 1 < length, isWordUnit(ns.character(at: target + 1)) { target += 1 }
            } else {
                target += 1
                while target < length, isWhitespaceUnit(ns.character(at: target)) { target += 1 }
                if target >= length {
                    target = length - 1
                } else if isWordUnit(ns.character(at: target)) {
                    while target + 1 < length, isWordUnit(ns.character(at: target + 1)) { target += 1 }
                } else {
                    while target + 1 < length, !isWhitespaceUnit(ns.character(at: target + 1)), !isWordUnit(ns.character(at: target + 1)) { target += 1 }
                }
            }
            setCodeCursorColumn(target)
        }
    }

    private func moveCodeCursorToEdge(_ edge: CursorEdge, in text: String) {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return }
        let bounds = codeLineBounds(ns, at: codeCursorColumn)
        switch edge {
        case .start:
            setCodeCursorColumn(bounds.start)
        case .end:
            setCodeCursorColumn(bounds.end > bounds.start ? bounds.end - 1 : bounds.start)
        case .firstNonBlank:
            var index = bounds.start
            while index < bounds.end, ns.character(at: index) == 0x20 || ns.character(at: index) == 0x09 { index += 1 }
            if index >= bounds.end { index = bounds.end > bounds.start ? bounds.end - 1 : bounds.start }
            setCodeCursorColumn(index)
        }
    }

    /// Caret offset in the code text for `i` / `a` / `I` / `A` at the code block cursor.
    private func codeCaretOffset(for start: InsertStart, in text: String) -> Int {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return 0 }
        let cursor = min(max(codeCursorColumn, 0), length - 1)
        switch start {
        case .beforeCursor:
            return cursor
        case .afterCursor:
            var next = cursor + 1
            let unit = ns.character(at: cursor)
            if unit >= 0xD800, unit <= 0xDBFF, next < length {
                let low = ns.character(at: next)
                if low >= 0xDC00, low <= 0xDFFF { next += 1 }
            }
            return min(next, length)
        case .firstNonBlank:
            let bounds = codeLineBounds(ns, at: cursor)
            var index = bounds.start
            while index < bounds.end, ns.character(at: index) == 0x20 || ns.character(at: index) == 0x09 { index += 1 }
            return index
        case .end:
            return codeLineBounds(ns, at: cursor).end
        }
    }

    /// `h` / `l`: move the block cursor one rendered character left or right (clamped at the node edges).
    private func moveCursorHorizontally(by delta: Int) {
        if let block = currentCodeBlock() {
            let length = (block.content as NSString).length
            guard length > 0 else { return }
            let target = min(max(codeCursorColumn + delta, 0), length - 1)
            if target != codeCursorColumn { setCodeCursorColumn(target) }
            return
        }
        guard let mapping = currentMapping() else { return }
        let length = mapping.renderedLength
        guard length > 0 else { return }
        let target = min(max(cursorColumn + delta, 0), length - 1)
        if target != cursorColumn {
            setCursorColumn(target)
        }
    }

    private func moveCursorByWord(_ motion: WordMotion) {
        if let block = currentCodeBlock() {
            moveCodeCursorByWord(motion, in: block.content)
            return
        }
        guard let mapping = currentMapping() else { return }
        let ns = mapping.renderedText as NSString
        let length = ns.length
        guard length > 0 else { return }
        var index = min(max(cursorColumn, 0), length - 1)
        switch motion {
        case .nextWordStart:
            let startUnit = ns.character(at: index)
            if isWhitespaceUnit(startUnit) {
                while index < length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            } else if isWordUnit(startUnit) {
                while index < length, isWordUnit(ns.character(at: index)) { index += 1 }
            } else {
                while index < length, !isWhitespaceUnit(ns.character(at: index)), !isWordUnit(ns.character(at: index)) { index += 1 }
            }
            while index < length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            if index >= length { index = length - 1 }
            setCursorColumn(index)

        case .prevWordStart:
            var target = index - 1
            guard target >= 0 else { return }
            while target > 0, isWhitespaceUnit(ns.character(at: target)) { target -= 1 }
            let unit = ns.character(at: target)
            if isWordUnit(unit) {
                while target > 0, isWordUnit(ns.character(at: target - 1)) { target -= 1 }
            } else {
                while target > 0, !isWhitespaceUnit(ns.character(at: target - 1)), !isWordUnit(ns.character(at: target - 1)) { target -= 1 }
            }
            setCursorColumn(target)

        case .wordEnd:
            var target = index
            let unit = ns.character(at: target)
            if !isWhitespaceUnit(unit), isWordUnit(unit), target + 1 < length, isWordUnit(ns.character(at: target + 1)) {
                target += 1
                while target + 1 < length, isWordUnit(ns.character(at: target + 1)) { target += 1 }
            } else {
                target += 1
                while target < length, isWhitespaceUnit(ns.character(at: target)) { target += 1 }
                if target >= length {
                    target = length - 1
                } else if isWordUnit(ns.character(at: target)) {
                    while target + 1 < length, isWordUnit(ns.character(at: target + 1)) { target += 1 }
                } else {
                    while target + 1 < length, !isWhitespaceUnit(ns.character(at: target + 1)), !isWordUnit(ns.character(at: target + 1)) { target += 1 }
                }
            }
            setCursorColumn(target)
        }
    }

    private func moveCursorToEdge(_ edge: CursorEdge) {
        if let block = currentCodeBlock() {
            moveCodeCursorToEdge(edge, in: block.content)
            return
        }
        guard let mapping = currentMapping() else { return }
        let ns = mapping.renderedText as NSString
        let length = ns.length
        guard length > 0 else { return }
        switch edge {
        case .start:
            setCursorColumn(0)
        case .end:
            setCursorColumn(length - 1)
        case .firstNonBlank:
            var index = 0
            while index < length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            setCursorColumn(min(index, length - 1))
        }
    }

    /// `x`: delete the character under the NORMAL-mode cursor without entering INSERT.
    /// Works for bullet nodes (raw Markdown character mapping) and plain code blocks.
    private func deleteCharacterAtCursor() {
        guard mode == .normal, let id = currentID, let node = session.document.node(id: id) else { return }

        if case .codeBlock(let block) = node.kind {
            guard block.filePath == nil else {
                showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                return
            }
            let ns = block.content as NSString
            let length = ns.length
            guard length > 0 else {
                showMessage("削除する文字がありません")
                return
            }
            var index = min(max(codeCursorColumn, 0), length - 1)
            let unit = ns.character(at: index)
            // If the cursor sits on the low half of a surrogate pair, delete the whole character.
            if unit >= 0xDC00, unit <= 0xDFFF, index > 0 {
                let previous = ns.character(at: index - 1)
                if previous >= 0xD800, previous <= 0xDBFF { index -= 1 }
            }
            let startUnit = ns.character(at: index)
            var count = 1
            if startUnit >= 0xD800, startUnit <= 0xDBFF, index + 1 < length {
                let low = ns.character(at: index + 1)
                if low >= 0xDC00, low <= 0xDFFF { count = 2 }
            }
            let newContent = ns.replacingCharacters(in: NSRange(location: index, length: count), with: "")
            pushUndoSnapshot()
            var document = session.document
            document.update(id: id) { node in
                guard case .codeBlock(var block) = node.kind else { return }
                block.content = newContent
                node.kind = .codeBlock(block)
                node.text = newContent
            }
            session.setDocument(document)
            codePreferredColumn = index
            reloadRows()
            scrollCurrentToVisible()
            focus()
            return
        }

        guard node.isBullet else {
            showMessage("このノードは編集できません")
            return
        }
        let mapping = InlineRenderer.renderMapping(node.text)
        guard mapping.renderedLength > 0, cursorColumn >= 0, cursorColumn < mapping.renderedLength else {
            showMessage("削除する文字がありません")
            return
        }
        var rawStart = mapping.rawStart(forRenderedOffset: cursorColumn)
        let rawEnd = mapping.rawEnd(forRenderedOffset: cursorColumn)
        guard rawEnd > rawStart else { return }
        let ns = node.text as NSString
        // If the cursor sits on the low half of a surrogate pair, delete the whole character.
        if rawEnd == rawStart + 1, rawStart > 0, rawStart < ns.length {
            let unit = ns.character(at: rawStart)
            let previous = ns.character(at: rawStart - 1)
            if unit >= 0xDC00, unit <= 0xDFFF, previous >= 0xD800, previous <= 0xDBFF {
                rawStart -= 1
            }
        }
        let range = NSRange(location: rawStart, length: rawEnd - rawStart)
        guard NSMaxRange(range) <= ns.length else { return }
        let newText = ns.replacingCharacters(in: range, with: "")
        pushUndoSnapshot()
        var document = session.document
        document.update(id: id) { $0.text = newText }
        session.setDocument(document)
        preferredColumn = cursorColumn
        reloadRows()
        scrollCurrentToVisible()
        focus()
    }

    // MARK: - Text objects (diw / daw / ciw / yiw / di" / di( ...)

    private func isTextObjectKey(_ key: String) -> Bool {
        switch key {
        case "w", "\"", "'", "`", "(", ")", "b", "[", "]", "{", "}", "B":
            return true
        default:
            return false
        }
    }

    private func textClass(of unit: unichar) -> Int {
        if isWhitespaceUnit(unit) { return 0 }
        if isWordUnit(unit) { return 1 }
        return 2
    }

    private func wordRange(in ns: NSString, at index: Int, inner: Bool) -> NSRange? {
        let length = ns.length
        guard length > 0 else { return nil }
        let cursor = min(max(index, 0), length - 1)
        let cls = textClass(of: ns.character(at: cursor))
        var start = cursor
        while start > 0, textClass(of: ns.character(at: start - 1)) == cls { start -= 1 }
        var end = cursor + 1
        while end < length, textClass(of: ns.character(at: end)) == cls { end += 1 }
        if !inner {
            // Vim's `aw`: include trailing whitespace, or leading whitespace at the end of a line.
            let beforeTrailing = end
            while end < length, isWhitespaceUnit(ns.character(at: end)) { end += 1 }
            if end == beforeTrailing {
                while start > 0, isWhitespaceUnit(ns.character(at: start - 1)) { start -= 1 }
            }
        }
        return NSRange(location: start, length: end - start)
    }

    private func quoteRange(in ns: NSString, at index: Int, quote: unichar, inner: Bool) -> NSRange? {
        let length = ns.length
        guard length > 0 else { return nil }
        let cursor = min(max(index, 0), length - 1)
        var lineStart = cursor
        while lineStart > 0, ns.character(at: lineStart - 1) != 0x0A { lineStart -= 1 }
        var lineEnd = cursor
        while lineEnd < length, ns.character(at: lineEnd) != 0x0A { lineEnd += 1 }
        var positions: [Int] = []
        var i = lineStart
        while i < lineEnd {
            if ns.character(at: i) == quote {
                var backslashes = 0
                var j = i - 1
                while j >= lineStart, ns.character(at: j) == 0x5C {
                    backslashes += 1
                    j -= 1
                }
                if backslashes % 2 == 0 { positions.append(i) }
            }
            i += 1
        }
        var pair: (Int, Int)?
        var p = 0
        while p + 1 < positions.count {
            let open = positions[p]
            let close = positions[p + 1]
            if cursor <= close {
                pair = (open, close)
                break
            }
            p += 2
        }
        guard let pair else { return nil }
        if inner {
            return NSRange(location: pair.0 + 1, length: max(0, pair.1 - pair.0 - 1))
        }
        return NSRange(location: pair.0, length: pair.1 - pair.0 + 1)
    }

    private func bracketRange(in ns: NSString, at index: Int, open: unichar, close: unichar, inner: Bool) -> NSRange? {
        let length = ns.length
        guard length > 0 else { return nil }
        let cursor = min(max(index, 0), length - 1)
        var scan = cursor
        if ns.character(at: cursor) == close { scan = cursor - 1 }
        var depth = 0
        var openIndex = -1
        var i = scan
        while i >= 0 {
            let c = ns.character(at: i)
            if c == close {
                depth += 1
            } else if c == open {
                if depth == 0 {
                    openIndex = i
                    break
                }
                depth -= 1
            }
            i -= 1
        }
        if openIndex < 0 {
            var j = cursor
            while j < length, ns.character(at: j) != open { j += 1 }
            guard j < length else { return nil }
            openIndex = j
        }
        var matchDepth = 0
        var closeIndex = -1
        var k = openIndex
        while k < length {
            let c = ns.character(at: k)
            if c == open {
                matchDepth += 1
            } else if c == close {
                matchDepth -= 1
                if matchDepth == 0 {
                    closeIndex = k
                    break
                }
            }
            k += 1
        }
        guard closeIndex >= 0 else { return nil }
        if inner {
            return NSRange(location: openIndex + 1, length: max(0, closeIndex - openIndex - 1))
        }
        return NSRange(location: openIndex, length: closeIndex - openIndex + 1)
    }

    private func textObjectRange(in text: String, cursor: Int, inner: Bool, key: String) -> NSRange? {
        let ns = text as NSString
        switch key {
        case "w":
            return wordRange(in: ns, at: cursor, inner: inner)
        case "\"":
            return quoteRange(in: ns, at: cursor, quote: 0x22, inner: inner)
        case "'":
            return quoteRange(in: ns, at: cursor, quote: 0x27, inner: inner)
        case "`":
            return quoteRange(in: ns, at: cursor, quote: 0x60, inner: inner)
        case "(", ")", "b":
            return bracketRange(in: ns, at: cursor, open: 0x28, close: 0x29, inner: inner)
        case "[", "]":
            return bracketRange(in: ns, at: cursor, open: 0x5B, close: 0x5D, inner: inner)
        case "{", "}", "B":
            return bracketRange(in: ns, at: cursor, open: 0x7B, close: 0x7D, inner: inner)
        default:
            return nil
        }
    }

    private func performTextObject(op: String, inner: Bool, key: String) {
        guard mode == .normal, let id = currentID, let node = session.document.node(id: id) else { return }

        if case .codeBlock(let block) = node.kind {
            guard block.filePath == nil else {
                showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                return
            }
            let ns = block.content as NSString
            guard ns.length > 0 else {
                showMessage("対象がありません")
                return
            }
            let cursor = min(max(codeCursorColumn, 0), ns.length - 1)
            guard let range = textObjectRange(in: block.content, cursor: cursor, inner: inner, key: key) else {
                showMessage("テキストオブジェクトが見つかりません")
                return
            }
            if op == "y" {
                let text = ns.substring(with: range)
                copyToClipboard(text)
                showMessage("\(text.count) 文字をコピーしました")
                return
            }
            if op == "d", range.length == 0 {
                showMessage("削除する文字がありません")
                return
            }
            let newContent = ns.replacingCharacters(in: range, with: "")
            pushUndoSnapshot()
            var document = session.document
            document.update(id: id) { node in
                guard case .codeBlock(var block) = node.kind else { return }
                block.content = newContent
                node.kind = .codeBlock(block)
                node.text = newContent
            }
            session.setDocument(document)
            codePreferredColumn = range.location
            reloadRows()
            if op == "c" {
                enterCodeEditing(caret: .index(range.location), pushUndo: false)
            } else {
                scrollCurrentToVisible()
                focus()
            }
            return
        }

        guard node.isBullet else {
            showMessage("このノードは編集できません")
            return
        }
        let mapping = InlineRenderer.renderMapping(node.text)
        guard mapping.renderedLength > 0 else {
            showMessage("対象がありません")
            return
        }
        let renderedCursor = min(max(cursorColumn, 0), mapping.renderedLength - 1)
        let rawCursor = mapping.rawStart(forRenderedOffset: renderedCursor)
        guard let range = textObjectRange(in: node.text, cursor: rawCursor, inner: inner, key: key) else {
            showMessage("テキストオブジェクトが見つかりません")
            return
        }
        let ns = node.text as NSString
        if op == "y" {
            let text = ns.substring(with: range)
            copyToClipboard(text)
            showMessage("\(text.count) 文字をコピーしました")
            return
        }
        if op == "d", range.length == 0 {
            showMessage("削除する文字がありません")
            return
        }
        let newText = ns.replacingCharacters(in: range, with: "")
        pushUndoSnapshot()
        var document = session.document
        document.update(id: id) { $0.text = newText }
        session.setDocument(document)
        let newMapping = InlineRenderer.renderMapping(newText)
        preferredColumn = newMapping.renderedOffset(forRawOffset: range.location)
        reloadRows()
        if op == "c" {
            enterInsert(caret: .index(range.location), pushUndo: false)
        } else {
            scrollCurrentToVisible()
            focus()
        }
    }

    // MARK: - r (replace character)

    private func replaceCharacterAtCursor(with replacement: String) {
        guard mode == .normal, let id = currentID, let node = session.document.node(id: id), !replacement.isEmpty else { return }

        if case .codeBlock(let block) = node.kind {
            guard block.filePath == nil else {
                showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                return
            }
            let ns = block.content as NSString
            let length = ns.length
            guard length > 0 else {
                showMessage("置換する文字がありません")
                return
            }
            var index = min(max(codeCursorColumn, 0), length - 1)
            let unit = ns.character(at: index)
            if unit >= 0xDC00, unit <= 0xDFFF, index > 0 {
                let previous = ns.character(at: index - 1)
                if previous >= 0xD800, previous <= 0xDBFF { index -= 1 }
            }
            let startUnit = ns.character(at: index)
            var count = 1
            if startUnit >= 0xD800, startUnit <= 0xDBFF, index + 1 < length {
                let low = ns.character(at: index + 1)
                if low >= 0xDC00, low <= 0xDFFF { count = 2 }
            }
            let newContent = ns.replacingCharacters(in: NSRange(location: index, length: count), with: replacement)
            pushUndoSnapshot()
            var document = session.document
            document.update(id: id) { node in
                guard case .codeBlock(var block) = node.kind else { return }
                block.content = newContent
                node.kind = .codeBlock(block)
                node.text = newContent
            }
            session.setDocument(document)
            codePreferredColumn = index
            reloadRows()
            scrollCurrentToVisible()
            focus()
            return
        }

        guard node.isBullet else {
            showMessage("このノードは編集できません")
            return
        }
        let mapping = InlineRenderer.renderMapping(node.text)
        guard mapping.renderedLength > 0, cursorColumn >= 0, cursorColumn < mapping.renderedLength else {
            showMessage("置換する文字がありません")
            return
        }
        var rawStart = mapping.rawStart(forRenderedOffset: cursorColumn)
        let rawEnd = mapping.rawEnd(forRenderedOffset: cursorColumn)
        let ns = node.text as NSString
        if rawEnd == rawStart + 1, rawStart > 0, rawStart < ns.length {
            let unit = ns.character(at: rawStart)
            let previous = ns.character(at: rawStart - 1)
            if unit >= 0xDC00, unit <= 0xDFFF, previous >= 0xD800, previous <= 0xDBFF {
                rawStart -= 1
            }
        }
        guard rawEnd > rawStart, NSMaxRange(NSRange(location: rawStart, length: rawEnd - rawStart)) <= ns.length else { return }
        let newText = ns.replacingCharacters(in: NSRange(location: rawStart, length: rawEnd - rawStart), with: replacement)
        pushUndoSnapshot()
        var document = session.document
        document.update(id: id) { $0.text = newText }
        session.setDocument(document)
        preferredColumn = cursorColumn
        reloadRows()
        scrollCurrentToVisible()
        focus()
    }

    /// Raw Markdown caret offset for starting INSERT mode at the cursor.
    private func rawCaretOffset(for start: InsertStart) -> Int {
        guard let mapping = currentMapping() else { return 0 }
        switch start {
        case .beforeCursor:
            return mapping.rawOffsetForInsertion(beforeRenderedOffset: cursorColumn)
        case .afterCursor:
            return mapping.rawOffsetForInsertion(afterRenderedOffset: cursorColumn)
        case .end:
            return mapping.rawLength
        case .firstNonBlank:
            let ns = mapping.renderedText as NSString
            var index = 0
            while index < ns.length, isWhitespaceUnit(ns.character(at: index)) { index += 1 }
            if index >= ns.length { return mapping.rawLength }
            return mapping.rawOffsetForInsertion(beforeRenderedOffset: index)
        }
    }

    private func enterInsertAtCursor(_ start: InsertStart) {
        guard let id = currentID, let node = session.document.node(id: id) else { return }
        guard node.isBullet else {
            if case .codeBlock(let block) = node.kind {
                if block.filePath != nil {
                    showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                } else {
                    enterCodeEditing(caret: .index(codeCaretOffset(for: start, in: block.content)))
                }
            } else if case .table = node.kind {
                let caret: InsertCaret = (start == .beforeCursor || start == .firstNonBlank) ? .start : .end
                enterTableEditing(caret: caret)
            } else {
                showMessage("このノードは編集できません")
            }
            return
        }
        enterInsert(caret: .index(rawCaretOffset(for: start)), pushUndo: true)
    }

    /// Enters INSERT mode for editing a table's raw Markdown (like a code block).
    private func enterTableEditing(caret: InsertCaret = .end) {
        guard let id = currentID, let node = session.document.node(id: id), case .table = node.kind else { return }
        pushUndoSnapshot()
        mode = .insert
        visualAnchorID = nil
        if pendingKeys != nil { setPendingKeys(nil) }
        for row in orderedRows {
            (row as? BulletRowView)?.setCursorColumn(nil)
            (row as? CodeRowView)?.setCodeCursorColumn(nil)
        }
        if let row = rowFor(id) as? TableRowView {
            row.beginEditing(caret: caret)
            layoutRows()
        }
        delegate?.editor(self, didChangeMode: mode)
        setActive()
        scrollCurrentToVisible()
        notifyPosition()
    }

    /// Parses the edited table draft and commits it to the document.
    /// Returns false only when `allowStay` is true and the draft is not a valid table.
    private func commitTableEditingIfNeeded(allowStay: Bool) -> Bool {
        guard let id = currentID, let node = session.document.node(id: id), case .table(let original) = node.kind,
              let row = rowFor(id) as? TableRowView, row.isEditing else { return true }
        var lines = row.draftMarkdown.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard let table = MarkdownDocument.parseTableBlock(lines) else {
            if allowStay {
                showMessage("表として解釈できません（ヘッダー行・区切り行・列数を確認）")
                return false
            }
            // Leaving the table editor via focus change / tab switch: keep the original table.
            row.endEditing()
            showMessage("表として解釈できなかったため元の表に戻しました")
            return true
        }
        if table != original {
            var document = session.document
            document.update(id: id) { node in
                node.kind = .table(table)
                node.text = ""
            }
            session.setDocument(document)
            showMessage("表を更新しました")
        }
        row.endEditing()
        return true
    }

    func rowDidRequestEndTableEditing(_ nodeID: UUID) {
        guard mode == .insert else { return }
        if commitTableEditingIfNeeded(allowStay: true) {
            exitInsertToNormal()
        }
    }

    /// Enters INSERT mode for a plain (non file-referenced) code block.
    private func enterCodeEditing(caret: InsertCaret, pushUndo: Bool = true) {
        guard let id = currentID, let node = session.document.node(id: id), case .codeBlock(let block) = node.kind else { return }
        guard block.filePath == nil else {
            showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
            return
        }
        if pushUndo { pushUndoSnapshot() }
        mode = .insert
        visualAnchorID = nil
        if pendingKeys != nil { setPendingKeys(nil) }
        for row in orderedRows {
            (row as? BulletRowView)?.setCursorColumn(nil)
        }
        if let row = rowFor(id) as? CodeRowView {
            row.beginEditing(caret: caret)
            layoutRows()
        }
        delegate?.editor(self, didChangeMode: mode)
        setActive()
        scrollCurrentToVisible()
        notifyPosition()
    }

    // MARK: - INSERT mode

    private func enterInsert(caret: InsertCaret, pushUndo: Bool) {
        guard let id = currentID, let node = session.document.node(id: id) else { return }
        guard node.isBullet else {
            showMessage("このノードは編集できません（コードブロックは読み取り専用）")
            return
        }
        if pushUndo { pushUndoSnapshot() }
        mode = .insert
        visualAnchorID = nil
        if pendingKeys != nil { setPendingKeys(nil) }
        for row in orderedRows {
            (row as? BulletRowView)?.setCursorColumn(nil)
        }
        if let row = rowFor(id) as? BulletRowView {
            let depth = visibleNodes.first(where: { $0.id == id })?.depth ?? 0
            row.configure(
                node: node,
                depth: depth,
                isCurrent: true,
                isEditing: true,
                searchQuery: nil,
                baseDirectory: session.url.deletingLastPathComponent()
            )
            // Lay out right away so an empty node's text view becomes visible (and its caret can blink)
            // before any character is typed.
            layoutRows()
            row.beginEditing(caret: caret)
        }
        delegate?.editor(self, didChangeMode: mode)
        setActive()
        scrollCurrentToVisible()
        notifyPosition()
    }

    private func exitInsertToNormal() {
        guard mode == .insert else { return }
        // Commit a code block / table being edited (revert when invalid, since focus is leaving it).
        var codeCaretInContent = pendingCodeCaretInContent
        pendingCodeCaretInContent = nil
        if let id = currentID, let row = rowFor(id) as? CodeRowView, row.isEditing {
            if let draftCaret = row.caretRawOffset {
                codeCaretInContent = row.contentOffset(forDraftCaret: draftCaret)
            }
            _ = commitCodeEditingIfNeeded(allowStay: false)
        }
        if let id = currentID, let row = rowFor(id) as? TableRowView, row.isEditing {
            _ = commitTableEditingIfNeeded(allowStay: false)
        }
        // Where was the caret in the raw Markdown? After leaving INSERT the block cursor
        // should sit on the rendered character next to it.
        let rawCaret = rowFor(currentID)?.caretRawOffset
        // If nothing changed during this INSERT session, drop the snapshot pushed on entry.
        if let last = undoStack.last, last == session.document {
            undoStack.removeLast()
        }
        mode = .normal
        let convertedMessage: String?
        if convertTypedTableIfNeeded() {
            convertedMessage = "表として表示しました"
        } else if convertTypedCodeBlockIfNeeded() {
            convertedMessage = "コードブロックとして表示しました"
        } else {
            convertedMessage = nil
        }
        if let id = currentID, let node = session.document.node(id: id) {
            if node.isBullet, let rawCaret {
                let mapping = InlineRenderer.renderMapping(node.text)
                // Like Vim, leaving INSERT puts the block cursor on the character just before the caret
                // (the last typed character).
                let rendered = mapping.renderedOffset(forRawOffset: rawCaret)
                let length = mapping.renderedLength
                let column = rendered > 0 ? rendered - 1 : 0
                cursorColumn = length > 0 ? min(column, length - 1) : 0
                preferredColumn = cursorColumn
            } else if case .codeBlock(let block) = node.kind {
                let caret = codeCaretInContent ?? rawCaret ?? 0
                let ns = block.content as NSString
                let length = ns.length
                if length > 0 {
                    var column = min(max(caret, 0), length)
                    if column > 0 {
                        column -= 1
                        if column > 0 {
                            let unit = ns.character(at: column)
                            let previous = ns.character(at: column - 1)
                            if unit >= 0xDC00, unit <= 0xDFFF, previous >= 0xD800, previous <= 0xDBFF {
                                column -= 1
                            }
                        }
                    }
                    codeCursorColumn = min(max(column, 0), length - 1)
                } else {
                    codeCursorColumn = 0
                }
                codePreferredColumn = codeCursorColumn
            }
        }
        delegate?.editor(self, didChangeMode: mode)
        reloadRows()
        focus()
        if let convertedMessage {
            showMessage(convertedMessage)
        }
    }

    /// Parses the edited fenced Markdown draft and commits it to the code block.
    /// Returns false only when `allowStay` is true and the draft is not a valid fenced block.
    private func commitCodeEditingIfNeeded(allowStay: Bool) -> Bool {
        guard let id = currentID, let node = session.document.node(id: id), case .codeBlock(let original) = node.kind,
              let row = rowFor(id) as? CodeRowView, row.isEditing else { return true }
        var lines = row.draftMarkdown.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard let parsed = MarkdownDocument.parseFencedCodeBlock(lines) else {
            if allowStay {
                showMessage("コードブロックとして解釈できません（閉じフェンス ``` を確認）")
                return false
            }
            row.endEditing()
            showMessage("コードブロックとして解釈できなかったため元のコードに戻しました")
            return true
        }
        let updated = Node.CodeBlock(language: parsed.language, filePath: nil, content: parsed.content)
        if updated != original {
            var document = session.document
            document.update(id: id) { node in
                node.kind = .codeBlock(updated)
                node.text = updated.content
            }
            session.setDocument(document)
            showMessage("コードブロックを更新しました")
        }
        row.endEditing()
        return true
    }

    /// If the node being edited contains a valid pipe-table block at the end of its text
    /// (typed with Shift+Enter), convert it into a table node on leaving INSERT.
    /// - A node whose whole text is a table becomes a table node.
    /// - Text before the table stays as the bullet and the table becomes its first child.
    private func convertTypedTableIfNeeded() -> Bool {
        guard let id = currentID, let node = session.document.node(id: id), node.isBullet else { return false }
        var lines = node.text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard !lines.isEmpty else { return false }

        var blockStart: Int?
        var blockEnd: Int?
        var parsedTable: Node.Table?
        var index = 0
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                var end = index
                while end < lines.count, lines[end].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    end += 1
                }
                if let table = MarkdownDocument.parseTableBlock(Array(lines[index..<end])) {
                    blockStart = index
                    blockEnd = end
                    parsedTable = table
                    break
                }
                index = end
            } else {
                index += 1
            }
        }
        guard let start = blockStart, let end = blockEnd, end == lines.count, let table = parsedTable else {
            return false
        }
        guard let path = session.document.indexPath(of: id) else { return false }

        var document = session.document
        if start == 0 {
            // The whole node is a table. Do not drop existing children silently.
            guard node.children.isEmpty else { return false }
            document.update(id: id) { node in
                node.kind = .table(table)
                node.text = ""
            }
        } else {
            var prefix = Array(lines[0..<start])
            while let last = prefix.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
                prefix.removeLast()
            }
            guard !prefix.isEmpty else { return false }
            document.update(id: id) { $0.text = prefix.joined(separator: "\n") }
            let tableNode = Node(kind: .table(table), text: "")
            document.insert(tableNode, at: path + [0])
        }
        session.setDocument(document)
        return true
    }

    /// If the node being edited ends with a fenced code block (typed with Shift+Enter),
    /// convert it into a code block node on leaving INSERT.
    /// - A node whose whole text is a fenced block becomes a code block node.
    /// - Text before the fence stays as the bullet and the code block becomes its first child.
    private func convertTypedCodeBlockIfNeeded() -> Bool {
        guard let id = currentID, let node = session.document.node(id: id), node.isBullet else { return false }
        var lines = node.text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        guard lines.count >= 2 else { return false }

        var blockStart: Int?
        var parsedBlock: Node.CodeBlock?
        for start in 0..<lines.count {
            let trimmed = lines[start].trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") else { continue }
            if let block = MarkdownDocument.parseFencedCodeBlock(Array(lines[start...])) {
                blockStart = start
                parsedBlock = block
                break
            }
        }
        guard let start = blockStart, let block = parsedBlock, let path = session.document.indexPath(of: id) else {
            return false
        }

        var document = session.document
        if start == 0 {
            guard node.children.isEmpty else { return false }
            document.update(id: id) { node in
                node.kind = .codeBlock(block)
                node.text = block.content
            }
        } else {
            var prefix = Array(lines[0..<start])
            while let last = prefix.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
                prefix.removeLast()
            }
            guard !prefix.isEmpty else { return false }
            document.update(id: id) { $0.text = prefix.joined(separator: "\n") }
            let codeNode = Node(kind: .codeBlock(block), text: block.content)
            document.insert(codeNode, at: path + [0])
        }
        session.setDocument(document)
        return true
    }

    private func insertNodeAndEdit(below: Bool) {
        if mode == .insert { exitInsertToNormal() }
        let newNode = Node(text: "")
        var document = session.document
        if let id = currentID, let path = document.indexPath(of: id) {
            if id == zoomNodeID {
                // The zoom root has no siblings inside the zoomed view, so Enter / o / O add a child.
                document.update(at: path) { $0.isFolded = false }
                let childCount = document.node(at: path)?.children.count ?? 0
                document.insert(newNode, at: path + [below ? childCount : 0])
            } else {
                let parentPath = Array(path.dropLast())
                let index = (path.last ?? 0) + (below ? 1 : 0)
                document.insert(newNode, at: parentPath + [index])
            }
        } else {
            document.insert(newNode, at: [document.nodes.count])
        }
        pushUndoSnapshot()
        session.setDocument(document)
        currentID = newNode.id
        mode = .normal
        reloadRows()
        enterInsert(caret: .start, pushUndo: false)
    }

    // MARK: - RowActionDelegate: text editing

    func rowDidRequestSelect(_ nodeID: UUID) {
        if mode == .insert { exitInsertToNormal() }
        if mode == .visual {
            mode = .normal
            visualAnchorID = nil
            delegate?.editor(self, didChangeMode: mode)
        }
        setCurrent(nodeID)
        focus()
    }

    func rowDidRequestEnterInsert(_ nodeID: UUID, caretIndex: Int?) {
        if mode == .insert {
            exitInsertToNormal()
        } else if mode == .visual {
            mode = .normal
            visualAnchorID = nil
            delegate?.editor(self, didChangeMode: mode)
        }
        // Code blocks: double-click enters editing at the clicked character (plain blocks only).
        if let node = session.document.node(id: nodeID), case .codeBlock(let block) = node.kind {
            setCurrent(nodeID, scroll: false)
            if block.filePath != nil {
                focus()
                showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                return
            }
            enterCodeEditing(caret: caretIndex.map { InsertCaret.index($0) } ?? .end)
            return
        }
        // Tables: double-click edits the raw Markdown table.
        if let node = session.document.node(id: nodeID), case .table = node.kind {
            setCurrent(nodeID, scroll: false)
            enterTableEditing(caret: .end)
            return
        }
        // Double-click passes an insertion offset in the rendered text; translate it to raw Markdown.
        var rawCaret: Int?
        if let caretIndex, let node = session.document.node(id: nodeID), node.isBullet {
            let mapping = InlineRenderer.renderMapping(node.text)
            if mapping.renderedLength == 0 || caretIndex >= mapping.renderedLength {
                rawCaret = mapping.rawLength
            } else {
                rawCaret = mapping.rawOffsetForInsertion(beforeRenderedOffset: caretIndex)
            }
        }
        setCurrent(nodeID, scroll: false)
        enterInsert(caret: rawCaret.map { InsertCaret.index($0) } ?? .end, pushUndo: true)
    }

    func rowDidRequestTextChange(_ nodeID: UUID, text: String) {
        session.mutate { document in
            document.update(id: nodeID) { $0.text = text }
        }
        if let row = rowFor(nodeID) as? BulletRowView {
            row.refreshImages(for: text)
        }
        layoutRows()
        notifyPosition()
    }

    func rowTextViewDidInsertNewline(_ textView: RowTextView) {
        guard let id = textView.nodeID,
              let path = session.document.indexPath(of: id) else { return }
        let selection = textView.selectedRange()
        let ns = textView.string as NSString
        let location = min(max(selection.location, 0), ns.length)
        let left = ns.substring(to: location)
        let right = ns.substring(from: location)

        var document = session.document
        let newNode = Node(text: right)
        if id == zoomNodeID {
            // Enter on the zoom root keeps the left part on the root and puts the right part
            // into a new first child (the root has no siblings inside the zoomed view).
            document.update(at: path) { node in
                node.text = left
                node.isFolded = false
            }
            document.insert(newNode, at: path + [0])
        } else {
            document.update(at: path) { $0.text = left }
            let parentPath = Array(path.dropLast())
            let index = path.last ?? 0
            document.insert(newNode, at: parentPath + [index + 1])
        }
        pushUndoSnapshot()
        session.setDocument(document)
        currentID = newNode.id
        mode = .normal
        reloadRows()
        enterInsert(caret: .start, pushUndo: false)
    }

    func rowTextViewDidRequestBackspaceAtStart(_ textView: RowTextView) {
        guard let id = textView.nodeID, let path = session.document.indexPath(of: id), let index = path.last else { return }
        // The zoom root must not merge into a sibling that is outside the zoomed view.
        if id == zoomNodeID { return }
        guard index > 0 else { return }
        let previousPath = Array(path.dropLast()) + [index - 1]
        guard let previous = session.document.node(at: previousPath), previous.isBullet else { return }

        let currentText = textView.string
        let previousText = previous.text
        var document = session.document
        guard let moved = document.remove(at: path) else { return }
        let newLength = (previousText as NSString).length
        document.update(at: previousPath) { node in
            node.text = previousText + currentText
            node.children.append(contentsOf: moved.children)
        }
        pushUndoSnapshot()
        session.setDocument(document)
        currentID = previous.id
        mode = .normal
        reloadRows()
        enterInsert(caret: .index(newLength), pushUndo: false)
    }

    func rowTextViewDidRequestTab(_ textView: RowTextView, shift: Bool) {
        guard let id = textView.nodeID, currentID == id else { return }
        let caret = textView.selectedRange().location
        let changed = shift ? outdentCurrent() : indentCurrent()
        guard changed else { return }
        reloadRows()
        enterInsert(caret: .index(caret), pushUndo: false)
    }

    func rowTextViewDidRequestEscape(_ textView: RowTextView) {
        exitInsertToNormal()
    }

    func rowTextViewDidRequestToggleCheckbox(_ textView: RowTextView) {
        guard let id = textView.nodeID else { return }
        if mode == .insert { exitInsertToNormal() }
        currentID = id
        toggleCheckbox(id)
    }

    func rowTextViewDidPaste(_ textView: RowTextView, pasteboard: NSPasteboard) -> Bool {
        let replacement = textView.selectedRange()

        // 1. A single image URL (e.g. https://img.supurazako.com/Ar7ZL7J1.webp).
        if let string = pasteboard.string(forType: .string), let url = ImageReference.imageURL(fromClipboardString: string) {
            let markdown = ImageReference.markdown(source: url.absoluteString, alt: "image")
            textView.insertText(markdown, replacementRange: replacement)
            showMessage("画像 URL を埋め込みました")
            return true
        }

        // 2. Raw image data (screenshot, copied image): save it into the workspace's assets/ folder.
        if let image = NSImage(pasteboard: pasteboard), let png = image.pngData() {
            guard let assetPath = workspace.saveAsset(data: png, fileExtension: "png") else {
                showMessage("画像の保存に失敗しました")
                return true
            }
            let assetURL = workspace.rootURL.appendingPathComponent(assetPath)
            let relative = Workspace.relativePath(from: session.url.deletingLastPathComponent(), to: assetURL)
            let markdown = ImageReference.markdown(source: relative, alt: "image")
            textView.insertText(markdown, replacementRange: replacement)
            showMessage("画像を \(assetPath) に保存して埋め込みました（アップロードなし）")
            return true
        }
        return false
    }

    func rowTextViewDidRequestUndo(_ textView: RowTextView) {
        undoInternal()
    }

    func rowTextViewDidRequestRedo(_ textView: RowTextView) {
        redoInternal()
    }

    // MARK: - RowActionDelegate: structure & images

    func rowDidRequestToggleFold(_ nodeID: UUID) {
        toggleFold(nodeID)
    }

    func rowDidRequestToggleCheckbox(_ nodeID: UUID) {
        toggleCheckbox(nodeID)
    }

    func rowDidRequestRelayout() {
        layoutRows()
        notifyPosition()
    }

    func rowDidRequestResizeImage(_ nodeID: UUID, image: EmbeddedImage, width: Int?) {
        guard let node = session.document.node(id: nodeID), node.isBullet else { return }
        if mode == .insert { exitInsertToNormal() }
        let newText = ImageReference.replacingWidth(of: image, with: width, in: node.text)
        pushUndoSnapshot()
        session.mutate { document in
            document.update(id: nodeID) { $0.text = newText }
        }
        currentID = nodeID
        reloadRows()
        focus()
        if let width {
            showMessage("画像の幅を \(width) px にしました")
        } else {
            showMessage("画像を元のサイズに戻しました")
        }
    }

    func rowDidRequestOpenLightbox(_ image: NSImage, title: String) {
        ImageLightbox.show(image: image, title: title, parentWindow: window)
    }

    // MARK: - RowActionDelegate: code block editing

    func rowDidRequestCodeTextChange(_ nodeID: UUID, text: String) {
        session.mutate { document in
            document.update(id: nodeID) { node in
                guard case .codeBlock(var block) = node.kind else { return }
                block.content = text
                node.kind = .codeBlock(block)
                node.text = text
            }
        }
        layoutRows()
        notifyPosition()
    }

    func rowDidRequestEndCodeEditing(_ nodeID: UUID) {
        guard mode == .insert else { return }
        pendingCodeCaretInContent = nil
        if let id = currentID, let row = rowFor(id) as? CodeRowView, row.isEditing, let draftCaret = row.caretRawOffset {
            pendingCodeCaretInContent = row.contentOffset(forDraftCaret: draftCaret)
        }
        if commitCodeEditingIfNeeded(allowStay: true) {
            exitInsertToNormal()
        } else {
            pendingCodeCaretInContent = nil
        }
    }

    func rowDidRequestCodeUndo(_ nodeID: UUID) {
        undoInternal()
    }

    func rowDidRequestCodeRedo(_ nodeID: UUID) {
        redoInternal()
    }

    /// Clicking inside read-only code text selects the code node but leaves keyboard focus in the
    /// text view so the user can drag-select and copy part of the code.
    func rowDidRequestSelectPreservingFocus(_ nodeID: UUID) {
        if mode == .insert { exitInsertToNormal() }
        if mode == .visual {
            mode = .normal
            visualAnchorID = nil
            delegate?.editor(self, didChangeMode: mode)
        }
        setCurrent(nodeID)
        delegate?.editorDidBecomeActive(self)
    }

    /// NORMAL-mode keys pressed while a read-only code text view has focus.
    func rowDidRequestForwardNormalKey(_ nodeID: UUID, event: NSEvent) {
        if currentID != nodeID {
            setCurrent(nodeID)
        }
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        keyDown(with: event)
    }

    // MARK: - Navigation

    private func moveCurrent(by delta: Int) {
        guard !visibleNodes.isEmpty else { return }
        let ids = visibleNodes.map(\.id)
        guard let current = currentID, let index = ids.firstIndex(of: current) else {
            setCurrent(ids.first)
            return
        }
        let target = min(max(index + delta, 0), ids.count - 1)
        setCurrent(ids[target])
    }

    private func moveCurrentToEdge(first: Bool) {
        guard let id = first ? visibleNodes.first?.id : visibleNodes.last?.id else { return }
        setCurrent(id)
    }

    private func siblings(of path: [Int]) -> [Node] {
        let parentPath = Array(path.dropLast())
        if parentPath.isEmpty { return session.document.nodes }
        return session.document.node(at: parentPath)?.children ?? []
    }

    private func moveToSibling(next: Bool) {
        guard let id = currentID, let path = session.document.indexPath(of: id), let index = path.last else { return }
        let list = siblings(of: path)
        let target = index + (next ? 1 : -1)
        guard target >= 0, target < list.count else { return }
        setCurrent(list[target].id)
    }

    private func siblingIDs(offset: Int) -> [UUID] {
        guard let id = currentID, let path = session.document.indexPath(of: id), let index = path.last else { return [] }
        let list = siblings(of: path)
        let target = index + offset
        guard target >= 0, target < list.count else { return [id] }
        return offset >= 0 ? [id, list[target].id] : [list[target].id, id]
    }

    /// `H`: move to the parent node. On the zoom root, `H` zooms out instead (the parent lives
    /// outside the zoomed view).
    private func moveToParentNode() {
        guard let id = currentID else { return }
        if id == zoomNodeID {
            zoomOut()
            return
        }
        guard let parent = session.document.parentID(of: id),
              visibleNodes.contains(where: { $0.id == parent }) else { return }
        setCurrent(parent)
    }

    /// `L`: unfold the current node if it is folded, otherwise move to its first child.
    private func moveToFirstChildNode() {
        guard let id = currentID, let node = session.document.node(id: id), !node.children.isEmpty else { return }
        if node.isFolded {
            setFold(id, folded: false)
            return
        }
        if let firstChild = node.children.first {
            setCurrent(firstChild.id)
        }
    }

    private func moveCurrentNode(by offset: Int) {
        guard let id = currentID, let path = session.document.indexPath(of: id), let index = path.last else { return }
        if id == zoomNodeID {
            showMessage("ズーム中のルートノードは移動できません（- でズームアウト）")
            return
        }
        let list = siblings(of: path)
        let target = index + offset
        guard target >= 0, target < list.count else { return }
        var document = session.document
        guard let node = document.remove(at: path) else { return }
        document.insert(node, at: Array(path.dropLast()) + [target])
        pushUndoSnapshot()
        session.setDocument(document)
        reloadRows()
        setCurrent(id)
        focus()
    }

    // MARK: - Folding

    private func toggleFold(_ id: UUID) {
        guard let node = session.document.node(id: id) else { return }
        setFold(id, folded: !node.isFolded)
    }

    private func setFold(_ id: UUID, folded: Bool) {
        if mode == .insert { exitInsertToNormal() }
        if folded, let current = currentID, session.document.lineage(of: current).contains(where: { $0.id == id }) {
            currentID = id
        }
        session.mutate { document in
            document.update(id: id) { $0.isFolded = folded }
        }
        reloadRows()
        scrollCurrentToVisible()
    }

    private func setFoldAll(_ folded: Bool) {
        if mode == .insert { exitInsertToNormal() }
        var document = session.document

        func apply(_ nodes: inout [Node]) {
            for index in nodes.indices {
                if !nodes[index].children.isEmpty {
                    nodes[index].isFolded = folded
                }
                apply(&nodes[index].children)
            }
        }

        if let zoom = zoomNodeID, let path = document.indexPath(of: zoom) {
            var root = document.node(at: path) ?? Node()
            apply(&root.children)
            document.update(at: path) { node in
                node.isFolded = folded
                node.children = root.children
            }
        } else {
            apply(&document.nodes)
        }
        session.setDocument(document)
        reloadRows()
        scrollCurrentToVisible()
    }

    private func foldOneLevel() {
        let visible = session.document.visibleNodes(under: zoomNodeID)
        guard let maxDepth = visible.map(\.depth).max(), maxDepth > 0 else { return }
        let targetDepth = maxDepth - 1
        var document = session.document
        var changed = false
        for item in visible where item.depth == targetDepth && !item.node.children.isEmpty && !item.node.isFolded {
            document.update(at: item.path) { $0.isFolded = true }
            changed = true
        }
        guard changed else { return }
        session.setDocument(document)
        reloadRows()
        scrollCurrentToVisible()
    }

    private func unfoldOneLevel() {
        let visible = session.document.visibleNodes(under: zoomNodeID)
        guard let maxDepth = visible.map(\.depth).max() else { return }
        var document = session.document
        var changed = false
        for item in visible where item.depth == maxDepth && !item.node.children.isEmpty && item.node.isFolded {
            document.update(at: item.path) { $0.isFolded = false }
            changed = true
        }
        guard changed else { return }
        session.setDocument(document)
        reloadRows()
        scrollCurrentToVisible()
    }

    // MARK: - Indent / outdent

    @discardableResult
    private func indentCurrent() -> Bool {
        guard let id = currentID, let path = session.document.indexPath(of: id), let index = path.last else { return false }
        if id == zoomNodeID {
            showMessage("ズーム中のルートノードは字下げできません（- でズームアウト）")
            return false
        }
        let parentPath = Array(path.dropLast())
        guard index > 0 else {
            showMessage("字下げできません（前の兄弟がありません）")
            return false
        }
        let previousPath = parentPath + [index - 1]
        guard let previous = session.document.node(at: previousPath) else { return false }
        var document = session.document
        guard let moved = document.remove(at: path) else { return false }
        document.insert(moved, at: previousPath + [previous.children.count])
        document.update(at: previousPath) { $0.isFolded = false }
        pushUndoSnapshot()
        session.setDocument(document)
        return true
    }

    @discardableResult
    private func outdentCurrent() -> Bool {
        guard let id = currentID else { return false }
        if id == zoomNodeID {
            showMessage("ズーム中のルートノードは字上げできません（- でズームアウト）")
            return false
        }
        guard let path = session.document.indexPath(of: id), path.count >= 2 else {
            showMessage("字上げできません（これ以上は上げられません）")
            return false
        }
        let parentPath = Array(path.dropLast())
        let parentIndex = parentPath.last ?? 0
        let grandParentPath = Array(parentPath.dropLast())
        var document = session.document
        guard let moved = document.remove(at: path) else { return false }
        document.insert(moved, at: grandParentPath + [parentIndex + 1])
        pushUndoSnapshot()
        session.setDocument(document)
        return true
    }

    // MARK: - Checkboxes

    private func toggleCheckboxCurrent() {
        guard let id = currentID else { return }
        if mode == .insert { exitInsertToNormal() }
        toggleCheckbox(id)
    }

    private func toggleCheckbox(_ id: UUID) {
        guard let node = session.document.node(id: id), node.isBullet else { return }
        if mode == .insert { exitInsertToNormal() }
        let newValue: Bool?
        switch node.checkbox {
        case .none: newValue = false
        case .some(false): newValue = true
        case .some(true): newValue = nil
        }
        pushUndoSnapshot()
        session.mutate { document in
            document.update(id: id) { $0.checkbox = newValue }
        }
        currentID = id
        reloadRows()
        focus()
        switch newValue {
        case .some(true): showMessage("完了にしました")
        case .some(false): showMessage("未完了にしました")
        case .none: showMessage("チェックボックスを外しました")
        }
    }

    // MARK: - Delete / yank / paste

    private func deleteNodes(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if mode == .insert { exitInsertToNormal() }
        if let zoom = zoomNodeID, ids.contains(zoom) {
            showMessage("ズーム中のルートノードは削除できません（- でズームアウト）")
            return
        }
        let oldVisibleIDs = visibleNodes.map(\.id)
        let firstIndex = oldVisibleIDs.firstIndex(where: { ids.contains($0) }) ?? 0
        let removedSet = Set(ids)

        var document = session.document
        var removed: [Node] = []
        for id in ids {
            guard let path = document.indexPath(of: id) else { continue }
            if let node = document.remove(at: path) {
                removed.append(node)
            }
        }
        guard !removed.isEmpty else { return }

        let markdown = MarkdownDocument.serialize(OutlineDocument(nodes: removed))
        registerText = markdown
        copyToClipboard(markdown)

        let newVisibleIDs = Set(document.visibleNodes(under: zoomNodeID).map(\.id))
        var nextID: UUID?
        for index in firstIndex..<oldVisibleIDs.count where !removedSet.contains(oldVisibleIDs[index]) && newVisibleIDs.contains(oldVisibleIDs[index]) {
            nextID = oldVisibleIDs[index]
            break
        }
        if nextID == nil {
            for index in stride(from: firstIndex - 1, through: 0, by: -1) where !removedSet.contains(oldVisibleIDs[index]) && newVisibleIDs.contains(oldVisibleIDs[index]) {
                nextID = oldVisibleIDs[index]
                break
            }
        }
        if nextID == nil {
            nextID = document.visibleNodes(under: zoomNodeID).first?.id
        }

        pushUndoSnapshot()
        session.setDocument(document)
        currentID = nextID
        // Keep the computed neighbour as current (resetCurrent: true would jump to the top node).
        reloadRows()
        scrollCurrentToVisible()
        focus()
        showMessage("\(removed.count) ノードを削除しました（p で貼り戻せます）")
    }

    private func yankNodes(_ ids: [UUID]) {
        let nodes = ids.compactMap { session.document.node(id: $0) }
        guard !nodes.isEmpty else { return }
        let markdown = MarkdownDocument.serialize(OutlineDocument(nodes: nodes))
        registerText = markdown
        copyToClipboard(markdown)
        showMessage("\(nodes.count) ノードを Markdown としてコピーしました")
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func paste(below: Bool) {
        if mode == .insert { exitInsertToNormal() }
        let source: String
        if !registerText.isEmpty {
            source = registerText
        } else if let clipboard = NSPasteboard.general.string(forType: .string) {
            source = clipboard
        } else {
            showMessage("貼り付ける内容がありません")
            return
        }
        let newNodes = nodesFromClipboard(source)
        guard !newNodes.isEmpty else {
            showMessage("貼り付ける内容がありません")
            return
        }
        var document = session.document
        let parentPath: [Int]
        let insertionIndex: Int
        if let id = currentID, let path = document.indexPath(of: id) {
            if id == zoomNodeID {
                // On the zoom root, paste as a child (below = last child, above = first child).
                document.update(at: path) { $0.isFolded = false }
                let childCount = document.node(at: path)?.children.count ?? 0
                parentPath = path
                insertionIndex = below ? childCount : 0
            } else {
                parentPath = Array(path.dropLast())
                insertionIndex = (path.last ?? 0) + (below ? 1 : 0)
            }
        } else {
            parentPath = []
            insertionIndex = document.nodes.count
        }
        for (offset, node) in newNodes.enumerated() {
            document.insert(node, at: parentPath + [insertionIndex + offset])
        }
        pushUndoSnapshot()
        session.setDocument(document)
        currentID = newNodes.first?.id
        reloadRows()
        setCurrent(currentID)
        focus()
        showMessage("\(newNodes.count) ノードを貼り付けました")
    }

    private func nodesFromClipboard(_ text: String) -> [Node] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let url = ImageReference.imageURL(fromClipboardString: trimmed) {
            return [Node(text: ImageReference.markdown(source: url.absoluteString, alt: "image"))]
        }
        let looksLikeList = trimmed.components(separatedBy: "\n").contains { line in
            let stripped = line.drop(while: { $0 == " " || $0 == "\t" })
            return stripped.hasPrefix("- ") || stripped.hasPrefix("* ") || stripped.hasPrefix("+ ") || stripped.hasPrefix("```")
        }
        if looksLikeList {
            let parsed = MarkdownDocument.parse(trimmed)
            if !parsed.nodes.isEmpty {
                return parsed.nodes.map { $0.withNewIDs() }
            }
        }
        return trimmed.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { Node(text: $0) }
    }

    // MARK: - VISUAL mode

    /// `v`: characterwise visual inside the current node. `V`: nodewise visual (multiple nodes).
    private func beginVisual(kind: VisualKind) {
        guard let id = currentID, let node = session.document.node(id: id) else { return }
        switch kind {
        case .node:
            mode = .visual
            visualKind = .node
            visualAnchorID = id
            setPendingKeys(nil)
            delegate?.editor(self, didChangeMode: mode)
            applyVisualSelection()
            updateRowCursors()
            showMessage("VISUAL (ノード): j/k で範囲、d 削除、y コピー、Tab/Shift+Tab 字下げ、Esc 解除")
        case .character:
            if node.isBullet {
                let mapping = InlineRenderer.renderMapping(node.text)
                guard mapping.renderedLength > 0 else {
                    showMessage("選択できる文字がありません")
                    return
                }
                cursorColumn = min(max(cursorColumn, 0), mapping.renderedLength - 1)
                visualAnchorColumn = cursorColumn
            } else if case .codeBlock(let block) = node.kind {
                let length = (block.content as NSString).length
                guard length > 0 else {
                    showMessage("選択できる文字がありません")
                    return
                }
                codeCursorColumn = min(max(codeCursorColumn, 0), length - 1)
                visualAnchorCodeColumn = codeCursorColumn
            } else {
                showMessage("文字選択できるノードではありません")
                return
            }
            mode = .visual
            visualKind = .character
            visualAnchorID = id
            setPendingKeys(nil)
            delegate?.editor(self, didChangeMode: mode)
            applyVisualSelection()
            updateRowCursors()
            showMessage("VISUAL (文字): h/l/w/b/e で範囲、y コピー、d 削除、c 変更、Esc 解除")
        }
    }

    private func cancelVisual(silent: Bool = false) {
        mode = .normal
        visualAnchorID = nil
        visualKind = .node
        setPendingKeys(nil)
        delegate?.editor(self, didChangeMode: mode)
        applyVisualSelection()
        updateRowCursors()
        if !silent { showMessage("VISUAL を解除しました") }
    }

    private func visualSelectedIDs() -> [UUID] {
        guard let anchor = visualAnchorID, let current = currentID else { return [] }
        let ids = visibleNodes.map(\.id)
        guard let a = ids.firstIndex(of: anchor), let b = ids.firstIndex(of: current) else { return [] }
        return Array(ids[min(a, b)...max(a, b)])
    }

    private func yankCharacterSelection() {
        guard let id = currentID, let node = session.document.node(id: id),
              let renderedRange = characterSelectionRange(for: id) else { return }
        if case .codeBlock(let block) = node.kind {
            let ns = block.content as NSString
            let range = NSRange(location: renderedRange.location, length: min(renderedRange.length, ns.length - renderedRange.location))
            guard range.length > 0, NSMaxRange(range) <= ns.length else { return }
            let text = ns.substring(with: range)
            copyToClipboard(text)
            codeCursorColumn = range.location
            codePreferredColumn = codeCursorColumn
            cancelVisual(silent: true)
            showMessage("\(text.count) 文字をコピーしました")
            return
        }
        guard node.isBullet else { return }
        let mapping = InlineRenderer.renderMapping(node.text)
        let lower = renderedRange.location
        let upper = NSMaxRange(renderedRange) - 1
        let rawStart = mapping.rawStart(forRenderedOffset: lower)
        let rawEnd = mapping.rawEnd(forRenderedOffset: upper)
        let ns = node.text as NSString
        guard rawEnd > rawStart, NSMaxRange(NSRange(location: rawStart, length: rawEnd - rawStart)) <= ns.length else { return }
        let text = ns.substring(with: NSRange(location: rawStart, length: rawEnd - rawStart))
        copyToClipboard(text)
        cursorColumn = lower
        preferredColumn = lower
        cancelVisual(silent: true)
        showMessage("\(text.count) 文字をコピーしました")
    }

    private func deleteCharacterSelection(change: Bool) {
        guard let id = currentID, let node = session.document.node(id: id),
              let renderedRange = characterSelectionRange(for: id) else { return }

        if case .codeBlock(let block) = node.kind {
            guard block.filePath == nil else {
                showMessage("ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）")
                return
            }
            let ns = block.content as NSString
            let start = renderedRange.location
            let end = min(NSMaxRange(renderedRange), ns.length)
            guard end > start else { return }
            let newContent = ns.replacingCharacters(in: NSRange(location: start, length: end - start), with: "")
            pushUndoSnapshot()
            var document = session.document
            document.update(id: id) { node in
                guard case .codeBlock(var block) = node.kind else { return }
                block.content = newContent
                node.kind = .codeBlock(block)
                node.text = newContent
            }
            session.setDocument(document)
            codeCursorColumn = start
            codePreferredColumn = start
            mode = .normal
            visualAnchorID = nil
            visualKind = .node
            setPendingKeys(nil)
            delegate?.editor(self, didChangeMode: mode)
            reloadRows()
            if change {
                enterCodeEditing(caret: .index(start), pushUndo: false)
            } else {
                scrollCurrentToVisible()
                focus()
                showMessage("選択した文字を削除しました")
            }
            return
        }

        guard node.isBullet else { return }
        let mapping = InlineRenderer.renderMapping(node.text)
        let lower = renderedRange.location
        let upper = NSMaxRange(renderedRange) - 1
        let rawStart = mapping.rawStart(forRenderedOffset: lower)
        let rawEnd = mapping.rawEnd(forRenderedOffset: upper)
        let ns = node.text as NSString
        guard rawEnd > rawStart, NSMaxRange(NSRange(location: rawStart, length: rawEnd - rawStart)) <= ns.length else { return }
        let newText = ns.replacingCharacters(in: NSRange(location: rawStart, length: rawEnd - rawStart), with: "")
        pushUndoSnapshot()
        var document = session.document
        document.update(id: id) { $0.text = newText }
        session.setDocument(document)
        let newMapping = InlineRenderer.renderMapping(newText)
        preferredColumn = newMapping.renderedOffset(forRawOffset: rawStart)
        cursorColumn = preferredColumn
        mode = .normal
        visualAnchorID = nil
        visualKind = .node
        setPendingKeys(nil)
        delegate?.editor(self, didChangeMode: mode)
        reloadRows()
        if change {
            enterInsert(caret: .index(rawStart), pushUndo: false)
        } else {
            scrollCurrentToVisible()
            focus()
            showMessage("選択した文字を削除しました")
        }
    }

    // MARK: - VISUAL nodewise indent

    private func indentVisualSelection(shift: Bool) {
        if shift {
            outdentSelectedNodes()
        } else {
            indentSelectedNodes()
        }
    }

    /// Selected nodes whose ancestors are not also selected (the top-level nodes of the selection).
    private func topLevelSelectedNodes(_ ids: [UUID]) -> [(id: UUID, path: [Int])] {
        let selected = Set(ids)
        let document = session.document
        var result: [(UUID, [Int])] = []
        for id in ids {
            guard let path = document.indexPath(of: id) else { continue }
            var hasSelectedAncestor = false
            if path.count > 1 {
                for length in 1..<path.count {
                    if let ancestor = document.node(at: Array(path.prefix(length))), selected.contains(ancestor.id) {
                        hasSelectedAncestor = true
                        break
                    }
                }
            }
            if !hasSelectedAncestor { result.append((id, path)) }
        }
        return result
    }

    private func indentSelectedNodes() {
        let selectedIDs = visualSelectedIDs()
        let top = topLevelSelectedNodes(selectedIDs)
        guard !top.isEmpty else { return }
        if let zoom = zoomNodeID, top.contains(where: { $0.id == zoom }) {
            showMessage("ズーム中のルートノードは字下げできません（- でズームアウト）")
            return
        }
        let selected = Set(selectedIDs)
        let original = session.document
        var targets: [(id: UUID, parentID: UUID)] = []
        for (id, path) in top {
            guard let index = path.last else { continue }
            let parentPath = Array(path.dropLast())
            var previousIndex = index - 1
            while previousIndex >= 0 {
                if let sibling = original.node(at: parentPath + [previousIndex]), !selected.contains(sibling.id) {
                    break
                }
                previousIndex -= 1
            }
            guard previousIndex >= 0, let previous = original.node(at: parentPath + [previousIndex]) else { continue }
            targets.append((id, previous.id))
        }
        guard !targets.isEmpty else {
            showMessage("字下げできません（前の兄弟がありません）")
            return
        }
        var document = session.document
        var moved = 0
        for (id, parentID) in targets {
            guard let path = document.indexPath(of: id), let parentPath = document.indexPath(of: parentID) else { continue }
            let childCount = document.node(at: parentPath)?.children.count ?? 0
            guard let node = document.remove(at: path) else { continue }
            document.insert(node, at: parentPath + [childCount])
            document.update(id: parentID) { $0.isFolded = false }
            moved += 1
        }
        guard moved > 0 else { return }
        pushUndoSnapshot()
        session.setDocument(document)
        reloadRows()
        applyVisualSelection()
        updateRowCursors()
        scrollCurrentToVisible()
        focus()
        showMessage("\(moved) ノードを字下げしました")
    }

    private func outdentSelectedNodes() {
        let selectedIDs = visualSelectedIDs()
        let top = topLevelSelectedNodes(selectedIDs)
        guard !top.isEmpty else { return }
        if let zoom = zoomNodeID, top.contains(where: { $0.id == zoom }) {
            showMessage("ズーム中のルートノードは字上げできません（- でズームアウト）")
            return
        }
        var document = session.document
        var moved = 0
        for (id, _) in top.reversed() {
            guard let path = document.indexPath(of: id), path.count >= 2 else { continue }
            let parentPath = Array(path.dropLast())
            guard let parentIndex = parentPath.last else { continue }
            let grandParentPath = Array(parentPath.dropLast())
            guard let node = document.remove(at: path) else { continue }
            document.insert(node, at: grandParentPath + [parentIndex + 1])
            moved += 1
        }
        guard moved > 0 else {
            showMessage("字上げできません（これ以上は上げられません）")
            return
        }
        pushUndoSnapshot()
        session.setDocument(document)
        reloadRows()
        applyVisualSelection()
        updateRowCursors()
        scrollCurrentToVisible()
        focus()
        showMessage("\(moved) ノードを字上げしました")
    }

    // MARK: - Zoom & FS paths

    /// Zooms into `nodeID` (nil = document root). Returns true when the zoom position changed.
    ///
    /// The zoomed node itself stays visible as the root row at the top of the view, with its
    /// descendants underneath (Dynalist / Workflowy style). Zooming into a leaf shows just that node.
    @discardableResult
    public func zoom(to nodeID: UUID?) -> Bool {
        if mode == .insert { exitInsertToNormal() }
        if mode == .visual {
            mode = .normal
            visualAnchorID = nil
            delegate?.editor(self, didChangeMode: mode)
        }
        var target = nodeID
        if let candidate = target {
            guard let node = session.document.node(id: candidate) else {
                showMessage("ノードが見つかりません")
                return false
            }
            // A folded zoom root would hide its children, so unfold it when zooming in.
            if node.isFolded {
                session.mutate { document in
                    document.update(id: candidate) { $0.isFolded = false }
                }
            }
        } else if zoomNodeID == nil {
            focus()
            return false
        } else {
            target = nil
        }

        zoomNodeID = target
        currentID = target
        cursorColumn = 0
        preferredColumn = 0
        codeCursorColumn = 0
        codePreferredColumn = 0
        setPendingKeys(nil)
        reloadRows(resetCurrent: true)
        delegate?.editor(self, didChangeZoom: zoomNodeID)
        delegate?.editor(self, didChangeMode: mode)
        focus()
        scrollCurrentToVisible()
        showMessage("pwd: \(pathString)")
        return true
    }

    public func zoomOut() {
        if mode == .insert { exitInsertToNormal() }
        guard let zoom = zoomNodeID else {
            showMessage("すでにドキュメントのルートです")
            return
        }
        let parent = session.document.parentID(of: zoom)
        // Make sure the node we zoomed out of is visible under its parent.
        if let parent, session.document.node(id: parent)?.isFolded == true {
            session.mutate { document in
                document.update(id: parent) { $0.isFolded = false }
            }
        }
        zoomNodeID = parent
        currentID = zoom
        cursorColumn = 0
        preferredColumn = 0
        codeCursorColumn = 0
        codePreferredColumn = 0
        mode = .normal
        visualAnchorID = nil
        setPendingKeys(nil)
        reloadRows()
        delegate?.editor(self, didChangeZoom: zoomNodeID)
        delegate?.editor(self, didChangeMode: mode)
        focus()
        setCurrent(zoom)
        showMessage("pwd: \(pathString)")
    }

    /// `zi`: zoom into the current node (the same as `:cd` with the current node's path).
    private func zoomToCurrentNode() {
        guard let id = currentID, session.document.node(id: id) != nil else { return }
        if zoomNodeID == id {
            showMessage("すでにこのノードにズームしています（戻るには -）")
            return
        }
        zoom(to: id)
    }

    private func resolve(_ path: String) -> ResolvedTarget? {
        PathResolver.resolve(
            path,
            workspace: workspace,
            documents: workspace.documentRefs(),
            currentDocumentURL: session.url,
            currentDocument: session.document,
            zoomNodeID: zoomNodeID
        )
    }

    private func openResolved(_ target: ResolvedTarget, zoomEvenIfSameDocument: Bool = false) {
        if target.documentURL == session.url {
            if let nodeID = target.nodeID {
                if zoom(to: nodeID) {
                    showMessage("pwd: \(pathString)")
                }
            } else if zoomEvenIfSameDocument || zoomNodeID != nil {
                if zoom(to: nil) {
                    showMessage("pwd: \(pathString)")
                }
            } else {
                focus()
            }
        } else {
            delegate?.editor(self, didRequestOpenDocument: target.documentURL, nodeID: target.nodeID, in: self)
        }
    }

    // MARK: - Command line

    private func executeCommand(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
        let command = parts[0].lowercased()
        let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

        switch command {
        case "w":
            session.saveNow()
            showMessage("保存しました: \(workspace.relativePath(for: session.url)).md")
        case "q":
            delegate?.editor(self, didRequestClosePane: self)
        case "wq":
            session.saveNow()
            delegate?.editor(self, didRequestClosePane: self)
        case "pwd":
            showMessage(pathString)
        case "cd":
            if argument.isEmpty {
                showMessage("使い方: :cd <path>（例: :cd /work/article/主張）")
                return
            }
            if argument == "-" || argument == ".." {
                zoomOut()
                return
            }
            if argument == "/" || argument == "." {
                zoom(to: nil)
                return
            }
            guard let target = resolve(argument) else {
                showMessage("パスが見つかりません: \(argument)")
                return
            }
            openResolved(target)
        case "e":
            if argument.isEmpty {
                showMessage("使い方: :e <path>（例: :e /work/article/結論）")
                return
            }
            guard let target = resolve(argument) else {
                showMessage("パスが見つかりません: \(argument)")
                return
            }
            openResolved(target, zoomEvenIfSameDocument: true)
        case "vsplit", "split":
            if argument.isEmpty {
                delegate?.editor(self, didRequestSplit: .vertical, target: nil, in: self)
            } else if let target = resolve(argument) {
                delegate?.editor(self, didRequestSplit: .vertical, target: target, in: self)
            } else {
                showMessage("パスが見つかりません: \(argument)")
            }
        case "touch":
            handleTouch(argument)
        case "mkdir":
            handleMkdir(argument)
        case "tabnew", "tabe", "tabedit":
            if argument.isEmpty {
                delegate?.editor(self, didRequestNewTab: nil)
            } else if let target = resolve(argument) {
                delegate?.editor(self, didRequestNewTab: target)
            } else {
                showMessage("パスが見つかりません: \(argument)")
            }
        case "tabclose", "tabc":
            delegate?.editorDidRequestCloseTab(self)
        case "tabnext", "tabn":
            delegate?.editor(self, didRequestSwitchTab: 1)
        case "tabprevious", "tabp":
            delegate?.editor(self, didRequestSwitchTab: -1)
        case "sidebar", "side":
            delegate?.editorDidRequestToggleSidebar(self)
        case "help":
            delegate?.editorDidRequestHelp(self)
        case "tutorial":
            showMessage("練習帳（:tutorial）は P1 で追加予定です。今は ? でキー一覧を見ながら試せます")
        default:
            showMessage("未定義のコマンド: \(command)（:help でコマンド一覧）")
        }
    }

    // MARK: - Filesystem commands (:touch / :mkdir)

    /// Validates a workspace-relative path typed after `:touch` / `:mkdir`.
    /// Returns nil for empty paths, `.` / `..`, hidden components, or the `assets/` folder.
    private func sanitizedWorkspacePath(_ argument: String) -> String? {
        var path = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        guard !path.isEmpty else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }) else { return nil }
        guard components.first != "assets" else { return nil }
        return components.joined(separator: "/")
    }

    /// `:mkdir <path>` — creates a folder (including intermediate folders) inside the workspace.
    private func handleMkdir(_ argument: String) {
        guard !argument.isEmpty else {
            showMessage("使い方: :mkdir <path>（例: :mkdir work/notes）")
            return
        }
        guard let path = sanitizedWorkspacePath(argument) else {
            showMessage("パスが不正です（.. や隠しフォルダ、assets は指定できません）: \(argument)")
            return
        }
        let url = workspace.rootURL.appendingPathComponent(path, isDirectory: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                showMessage("既に存在します: /\(path)")
            } else {
                showMessage("同じ名前のファイルがあります: /\(path)")
            }
            return
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            delegate?.editorDidChangeWorkspace(self)
            showMessage("ディレクトリを作成しました: /\(path)")
        } catch {
            showMessage("ディレクトリを作成できませんでした: \(argument)")
        }
    }

    /// `:touch <path>` — creates a new Markdown document (`- ` with one empty node) and opens it.
    /// If the document already exists it is simply opened.
    private func handleTouch(_ argument: String) {
        guard !argument.isEmpty else {
            showMessage("使い方: :touch <path>（例: :touch work/idea）")
            return
        }
        var path = argument.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        let ext = (path as NSString).pathExtension.lowercased()
        if !ext.isEmpty {
            guard ext == "md" else {
                showMessage("拡張子は .md のみ対応しています: \(argument)")
                return
            }
            path = String(path.dropLast(3))
        }
        guard let clean = sanitizedWorkspacePath(path) else {
            showMessage("パスが不正です（.. や隠しフォルダ、assets は指定できません）: \(argument)")
            return
        }
        if let existing = workspace.documentURL(forRelativePath: clean) {
            let relative = workspace.relativePath(for: existing)
            delegate?.editor(self, didRequestOpenDocument: existing, nodeID: nil, in: self)
            showMessage("既に存在します: /\(relative)（開きました）")
            return
        }
        guard let created = workspace.createDocument(relativePath: clean, content: "- \n") else {
            showMessage("ファイルを作成できませんでした: \(argument)")
            return
        }
        delegate?.editorDidChangeWorkspace(self)
        delegate?.editor(self, didRequestOpenDocument: created.url, nodeID: nil, in: self)
        showMessage("新しいドキュメントを作成して開きました: /\(created.relativePath)")
    }

    // MARK: - Search

    private func recomputeSearchMatches() {
        guard let query = searchQuery, !query.isEmpty else {
            searchMatches = []
            return
        }
        searchMatches = DocumentSearch.matchingNodeIDs(query: query, in: session.document)
    }

    private func updateSearchAppearance() {
        for row in orderedRows {
            row.refreshSearch(query: searchQuery)
        }
    }

    private func clearSearch() {
        searchQuery = nil
        searchMatches = []
        updateSearchAppearance()
        showMessage("検索ハイライトを消しました")
    }

    private func beginSearch(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if searchQuery != nil { clearSearch() }
            return
        }
        if mode == .insert { exitInsertToNormal() }
        searchQuery = trimmed
        recomputeSearchMatches()
        guard !searchMatches.isEmpty else {
            updateSearchAppearance()
            showMessage("見つかりません: \(trimmed)")
            return
        }
        let currentIndex = currentID.flatMap { searchMatches.firstIndex(of: $0) } ?? -1
        let start = currentIndex >= 0 ? (currentIndex + 1) % searchMatches.count : 0
        revealAndSelectMatch(at: start)
    }

    private func nextMatch(backward: Bool) {
        guard let query = searchQuery, !query.isEmpty else {
            showMessage("検索語がありません（/ で検索）")
            return
        }
        if searchMatches.isEmpty { recomputeSearchMatches() }
        guard !searchMatches.isEmpty else {
            showMessage("見つかりません: \(query)")
            return
        }
        let count = searchMatches.count
        let next: Int
        if let index = currentID.flatMap({ searchMatches.firstIndex(of: $0) }) {
            next = backward ? (index - 1 + count) % count : (index + 1) % count
        } else {
            next = backward ? count - 1 : 0
        }
        revealAndSelectMatch(at: next)
    }

    private func revealAndSelectMatch(at index: Int) {
        guard index >= 0, index < searchMatches.count else { return }
        let id = searchMatches[index]
        var document = session.document
        guard let path = document.indexPath(of: id) else { return }

        // Unfold ancestors so the match is visible.
        var changed = false
        for length in 1..<path.count {
            let ancestorPath = Array(path.prefix(length))
            if document.node(at: ancestorPath)?.isFolded == true {
                document.update(at: ancestorPath) { $0.isFolded = false }
                changed = true
            }
        }
        if changed { session.setDocument(document) }

        // Zoom out to the document root when the match lives outside the current zoom scope.
        if let zoom = zoomNodeID, !document.lineage(of: id).contains(where: { $0.id == zoom }) {
            zoomNodeID = nil
            delegate?.editor(self, didChangeZoom: nil)
        }
        if mode == .visual {
            mode = .normal
            visualAnchorID = nil
            delegate?.editor(self, didChangeMode: mode)
        }
        currentID = id
        reloadRows()
        setCurrent(id)
        focus()
        showMessage("\(index + 1)/\(searchMatches.count): \(searchQuery ?? "")")
    }

    // MARK: - Background clicks

    fileprivate func canvasClicked() {
        if mode == .insert {
            exitInsertToNormal()
        } else if mode == .visual {
            cancelVisual()
        } else {
            focus()
        }
    }
}

// MARK: - Canvas

private final class FlippedCanvasView: NSView {
    weak var editor: OutlineEditorView?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        editor?.canvasClicked()
    }
}

// MARK: - NSImage helper

extension NSImage {
    /// PNG representation used when saving pasted screenshots into `assets/`.
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
