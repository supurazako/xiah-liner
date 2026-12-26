import XCTest
import AppKit
@testable import XiahLinerEditor
@testable import XiahLinerCore

final class MockEditorDelegate: OutlineEditorDelegate {
    var modes: [EditorMode] = []
    var positions: [String] = []
    var pendingPrefixes: [String?] = []
    var pendingHints: [[KeyHint]] = []
    var messages: [String] = []
    var prompts: [(PromptKind, String)] = []
    var openDocumentRequests: [(URL, UUID?)] = []
    var splitRequests: [(SplitAxis, ResolvedTarget?)] = []
    var closePaneRequests = 0
    var focusPaneRequests: [PaneDirection] = []
    var helpRequests = 0
    var activeCount = 0
    var workspaceChanges = 0
    var newTabTargets: [ResolvedTarget?] = []
    var closeTabRequests = 0
    var switchTabOffsets: [Int] = []
    var sidebarToggleRequests = 0

    func editor(_ editor: OutlineEditorView, didChangeMode mode: EditorMode) { modes.append(mode) }
    func editor(_ editor: OutlineEditorView, didChangePendingKeys prefix: String?, hints: [KeyHint]) {
        pendingPrefixes.append(prefix)
        pendingHints.append(hints)
    }
    func editor(_ editor: OutlineEditorView, didChangeZoom zoomNodeID: UUID?) {}
    func editor(_ editor: OutlineEditorView, didChangePosition position: String) { positions.append(position) }
    func editor(_ editor: OutlineEditorView, didShowMessage message: String) { messages.append(message) }
    func editor(_ editor: OutlineEditorView, didRequestPrompt kind: PromptKind, initialText: String) { prompts.append((kind, initialText)) }
    func editor(_ source: OutlineEditorView, didRequestOpenDocument url: URL, nodeID: UUID?, in targetEditor: OutlineEditorView) {
        openDocumentRequests.append((url, nodeID))
    }
    func editor(_ source: OutlineEditorView, didRequestSplit axis: SplitAxis, target: ResolvedTarget?, in targetEditor: OutlineEditorView) {
        splitRequests.append((axis, target))
    }
    func editor(_ source: OutlineEditorView, didRequestClosePane targetEditor: OutlineEditorView) { closePaneRequests += 1 }
    func editor(_ editor: OutlineEditorView, didRequestFocusPane direction: PaneDirection) { focusPaneRequests.append(direction) }
    func editorDidRequestHelp(_ editor: OutlineEditorView) { helpRequests += 1 }
    func editorDidBecomeActive(_ editor: OutlineEditorView) { activeCount += 1 }
    func editorDidChangeWorkspace(_ editor: OutlineEditorView) { workspaceChanges += 1 }
    func editor(_ editor: OutlineEditorView, didRequestNewTab target: ResolvedTarget?) { newTabTargets.append(target) }
    func editorDidRequestCloseTab(_ editor: OutlineEditorView) { closeTabRequests += 1 }
    func editor(_ editor: OutlineEditorView, didRequestSwitchTab offset: Int) { switchTabOffsets.append(offset) }
    func editorDidRequestToggleSidebar(_ editor: OutlineEditorView) { sidebarToggleRequests += 1 }

    var lastMessage: String { messages.last ?? "" }
}

final class EditorKeyTests: XCTestCase {

    private var root: URL!
    private var workspace: Workspace!
    private var session: DocumentSession!
    private var editor: OutlineEditorView!
    private var window: NSWindow!
    private var delegate: MockEditorDelegate!
    private var savedClipboard: String?

    private let markdown = """
    - A
      - A1
        - A1a
      - A2
    - B
      - B1
    - C
    """

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            self.setUpOnMain()
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            Theme.resetBodyFontSize()
            if let saved = self.savedClipboard {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(saved, forType: .string)
            } else {
                NSPasteboard.general.clearContents()
            }
            self.window?.orderOut(nil)
            self.editor = nil
            self.window = nil
            self.session = nil
            if let root = self.root {
                try? FileManager.default.removeItem(at: root)
            }
        }
        try await super.tearDown()
    }

    private func setUpOnMain() {
        _ = NSApplication.shared
        Theme.resetBodyFontSize()
        savedClipboard = NSPasteboard.general.string(forType: .string)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-editor-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = Workspace.canonicalURL(root)
        let docURL = root.appendingPathComponent("doc.md")
        try? markdown.write(to: docURL, atomically: true, encoding: .utf8)
        workspace = Workspace(rootURL: root)
        session = try! DocumentSession(url: docURL, autosaveDelay: 0.05)
        delegate = MockEditorDelegate()
        editor = OutlineEditorView(session: session, workspace: workspace)
        editor.delegate = delegate
        editor.frame = NSRect(x: 0, y: 0, width: 820, height: 600)
        window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 820, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 820, height: 600))
        window.contentView = container
        container.addSubview(editor)
        window.makeFirstResponder(editor)
        editor.layoutSubtreeIfNeeded()
        editor.focus()
    }

    // MARK: - Helpers

    private func keyEvent(_ characters: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    private func press(_ characters: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags = []) {
        let event = keyEvent(characters, keyCode: keyCode, modifiers: modifiers)
        (window.firstResponder as? NSResponder)?.keyDown(with: event)
    }

    private func pressTab(shift: Bool = false) {
        press("\t", keyCode: 48, modifiers: shift ? [.shift] : [])
    }

    private func pressReturn(shift: Bool = false, command: Bool = false) {
        var mods: NSEvent.ModifierFlags = []
        if shift { mods.insert(.shift) }
        if command { mods.insert(.command) }
        press("\r", keyCode: 36, modifiers: mods)
    }

    private func pressEscape() {
        press("\u{1b}", keyCode: 53)
    }

    private func pressBackspace() {
        press("\u{7f}", keyCode: 51)
    }

    private var activeTextView: RowTextView? {
        window.firstResponder as? RowTextView
    }

    private func type(_ text: String) {
        guard let textView = activeTextView else {
            XCTFail("expected the row text view to be first responder")
            return
        }
        textView.insertText(text, replacementRange: textView.selectedRange())
    }

    private func node(_ id: UUID?) -> Node? {
        guard let id else { return nil }
        return session.document.node(id: id)
    }

    private var currentText: String? {
        node(editor.currentID)?.text
    }

    private var topLevelTexts: [String] {
        session.document.nodes.map(\.text)
    }

    private func command(_ text: String) {
        editor.handlePrompt(kind: .command, text: text)
    }

    private func search(_ text: String) {
        editor.handlePrompt(kind: .search, text: text)
    }

    // MARK: - Tests

    func testInitialStateAndNavigation() {
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(currentText, "A")
        XCTAssertEqual(editor.pathString, "/doc")
        XCTAssertEqual(delegate.modes.last, .normal)

        press("j")
        XCTAssertEqual(currentText, "A1")
        press("j")
        XCTAssertEqual(currentText, "A1a")
        press("k")
        XCTAssertEqual(currentText, "A1")
        press("G")
        XCTAssertEqual(currentText, "C")
        press("g")
        XCTAssertEqual(editor.pendingKeys, "g")
        XCTAssertEqual(delegate.pendingPrefixes.last ?? nil, "g")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["g", "t", "T"])
        press("g")
        XCTAssertNil(editor.pendingKeys)
        XCTAssertEqual(currentText, "A")

        press("}")
        XCTAssertEqual(currentText, "B")
        press("{")
        XCTAssertEqual(currentText, "A")

        // zc folds A, zo unfolds it, L moves to the first child, H returns to the parent.
        press("z"); press("c")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 4) // A, B, B1, C
        press("z"); press("o")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)
        press("L")
        XCTAssertEqual(currentText, "A1")
        press("H")
        XCTAssertEqual(currentText, "A")
        press("H")
        XCTAssertEqual(currentText, "A", "H at a top-level node stays put")
    }

    func testHorizontalCursorMovementWithHAndL() {
        loadMarkdown("- alpha beta\n  - child one\n  - child two\n- second\n")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        press("l")
        XCTAssertEqual(editor.cursorColumnForTesting, 1)
        press("l")
        XCTAssertEqual(editor.cursorColumnForTesting, 2)
        press("h")
        XCTAssertEqual(editor.cursorColumnForTesting, 1)
        press("0")
        press("h")
        XCTAssertEqual(editor.cursorColumnForTesting, 0, "h at the start of a node stays put")
        press("$")
        XCTAssertEqual(editor.cursorColumnForTesting, 9)
        press("l")
        XCTAssertEqual(editor.cursorColumnForTesting, 9, "l at the end of a node stays put")
        XCTAssertEqual(currentText, "alpha beta", "h/l never change the tree structure")

        // Moving between nodes keeps the remembered column and clamps it to the new node.
        press("L")
        XCTAssertEqual(currentText, "child one")
        XCTAssertEqual(editor.cursorColumnForTesting, 8)
        press("H")
        XCTAssertEqual(currentText, "alpha beta")
        XCTAssertEqual(editor.cursorColumnForTesting, 9)

        // h/l work on the rendered text, skipping Markdown markers: **bold** has 4 rendered characters.
        loadMarkdown("- **bold** tail\n- second\n")
        press("l"); press("l"); press("l")
        XCTAssertEqual(editor.cursorColumnForTesting, 3)
        press("i") // before 'd' -> raw offset 5
        type("X")
        pressEscape()
        XCTAssertEqual(currentText, "**bolXd** tail")
        press("h")
        XCTAssertEqual(editor.cursorColumnForTesting, 2)
        press("l")
        XCTAssertEqual(editor.cursorColumnForTesting, 3)
    }

    func testLUnfoldsAFoldedNodeBeforeMovingToTheChild() {
        press("z"); press("c") // fold A
        XCTAssertEqual(editor.visibleNodeCountForTesting, 4)
        press("L")
        XCTAssertEqual(currentText, "A", "L on a folded node only unfolds it")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)
        press("L")
        XCTAssertEqual(currentText, "A1")
    }

    func testFoldingKeysAndWhichKeyHints() {
        press("z")
        XCTAssertEqual(editor.pendingKeys, "z")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["a", "o", "c", "M", "R", "m", "r", "z", "t", "b", "i"])
        pressEscape()
        XCTAssertNil(editor.pendingKeys)

        press("z"); press("c")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 4) // A (folded), B, B1, C
        press("z"); press("o")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)

        press("z"); press("M")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 3) // A, B, C
        press("z"); press("R")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)

        // zm folds one level: deepest visible depth was 2 -> fold nodes at depth 1 (A1) => A, A1, A2, B, B1, C
        press("z"); press("m")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 6)
        // zm again: deepest visible depth is 1 -> fold nodes at depth 0 (A, B) => A, B, C
        press("z"); press("m")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 3)
        // zr unfolds one level: A and B open, A1 stays folded => A, A1, A2, B, B1, C
        press("z"); press("r")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 6)
        press("z"); press("r")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)
    }

    func testUnknownKeyShowsFeedback() {
        press("Q")
        XCTAssertTrue(delegate.lastMessage.contains("未定義"), delegate.lastMessage)
        press("z"); press("q")
        XCTAssertTrue(delegate.lastMessage.contains("未定義"), delegate.lastMessage)
    }

    func testIndentOutdentAndMove() {
        press("}") // B
        XCTAssertEqual(currentText, "B")
        pressTab()
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "B"])
        XCTAssertEqual(session.document.nodes[1].text, "C")
        XCTAssertEqual(currentText, "B")
        pressTab(shift: true)
        XCTAssertEqual(topLevelTexts, ["A", "B", "C"])
        XCTAssertEqual(currentText, "B")

        // Move B down with J, back up with K.
        press("J")
        XCTAssertEqual(topLevelTexts, ["A", "C", "B"])
        XCTAssertEqual(currentText, "B")
        press("K")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C"])

        // Alt+Shift+Down also moves nodes.
        press("J", keyCode: 125, modifiers: [.option, .shift])
        XCTAssertEqual(topLevelTexts, ["A", "C", "B"])
    }

    func testInsertModeTypingEnterAndEscape() {
        press("a") // edit A from the end
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(delegate.modes.last, .insert)
        XCTAssertNotNil(activeTextView)
        type("!")
        XCTAssertEqual(currentText, "A!")
        XCTAssertEqual(activeTextView?.string, "A!")

        // Enter creates a new sibling below the current node and keeps INSERT mode.
        pressReturn()
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(currentText, "")
        XCTAssertEqual(topLevelTexts, ["A!", "", "B", "C"])
        type("new node")
        XCTAssertEqual(currentText, "new node")

        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(topLevelTexts, ["A!", "new node", "B", "C"])

        // Undo steps back through the structural change, then the typing.
        press("u")
        XCTAssertEqual(topLevelTexts, ["A!", "B", "C"])
        press("u")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C"])
        // Redo restores both steps.
        press("r", modifiers: [.control])
        XCTAssertEqual(topLevelTexts, ["A!", "B", "C"])
        press("r", modifiers: [.control])
        XCTAssertEqual(topLevelTexts, ["A!", "new node", "B", "C"])
    }

    func testEnterAtEndCreatesNewSiblingBelow() {
        press("a") // edit A at the end
        pressReturn()
        type("tail")
        pressEscape()
        XCTAssertEqual(topLevelTexts, ["A", "tail", "B", "C"])
    }

    func testEnterInMiddleSplitsCorrectly() {
        press("a")
        type("BC") // ABC
        guard let textView = activeTextView else { return XCTFail("no text view") }
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        pressReturn()
        type("DE")
        pressEscape()
        // The right part "C" moves to the new node with the caret at its start, so typing gives "DEC".
        XCTAssertEqual(topLevelTexts.prefix(2).map { $0 }, ["AB", "DEC"])
    }

    func testShiftEnterInsertsLineBreakInsideNode() {
        press("a")
        type("1")
        pressReturn(shift: true)
        type("2")
        pressEscape()
        XCTAssertEqual(currentText, "A1\n2")
        XCTAssertEqual(session.document.nodes.count, 3)
        // Round-trips through Markdown.
        session.saveNow()
        let saved = try! String(contentsOf: session.url, encoding: .utf8)
        XCTAssertTrue(saved.contains("- A1\n  2\n"), saved)
    }

    func testDoubleJInInsertModeExitsToNormalAndSwallowsBothLetters() {
        press("a") // edit A at the end
        XCTAssertEqual(editor.mode, .insert)
        press("j", keyCode: 38)
        XCTAssertEqual(editor.mode, .insert, "a single j must stay in INSERT mode")
        XCTAssertEqual(currentText, "Aj")
        press("j", keyCode: 38)
        XCTAssertEqual(editor.mode, .normal, "jj should leave INSERT mode")
        XCTAssertEqual(currentText, "A", "both j's are swallowed")
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(delegate.modes.last, .normal)

        // Normal-mode keys work right away: j moves to the next node.
        press("j", keyCode: 38)
        XCTAssertEqual(currentText, "A1")
    }

    func testDoubleJOnlyTriggersOnConsecutivePlainJ() {
        press("a")
        press("j", keyCode: 38)          // "Aj"
        press("J", keyCode: 38, modifiers: [.shift]) // "AjJ"
        XCTAssertEqual(currentText, "AjJ")
        XCTAssertEqual(editor.mode, .insert)
        press("j", keyCode: 38)          // "AjJj" — the previous key was not a plain j
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(currentText, "AjJj")
        press("j", keyCode: 38)          // now jj -> exits, removing the previous j
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(currentText, "AjJ")
        XCTAssertTrue(window.firstResponder === editor)

        // An arrow key between two j's resets the detection.
        press("a")
        press("j", keyCode: 38)          // "AjJj"
        press("\u{f703}", keyCode: 124)  // right arrow
        press("j", keyCode: 38)          // "AjJjj"? inserted at end -> "AjJjj"? caret at end, previous char was j but flag was reset
        XCTAssertEqual(editor.mode, .insert)
        pressEscape()
    }

    func testDoubleJInTheMiddleOfText() {
        press("a")
        type("BC") // "ABC"
        guard let textView = activeTextView else { return XCTFail("no text view") }
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        press("j", keyCode: 38) // "ABjC" with caret after j
        XCTAssertEqual(currentText, "ABjC")
        press("j", keyCode: 38) // jj -> exit, first j removed
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(currentText, "ABC")
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testBackspaceAtStartMergesWithPreviousSibling() {
        press("}") // B
        press("i")
        pressBackspace()
        // B is merged into A; B's children (B1) become children of A.
        XCTAssertEqual(topLevelTexts, ["AB", "C"])
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "B1"])
        XCTAssertEqual(editor.mode, .insert)
        pressEscape()
        XCTAssertEqual(currentText, "AB")
    }

    func testTabInInsertPreservesInsertModeAndCaret() {
        press("}") // B
        press("a")
        type("!")
        pressTab()
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "B!"])
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(currentText, "B!")
    }

    func testUndoRedoStructuralOperations() {
        press("}") // B
        pressTab()
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "B"])
        press("u")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C"])
        press("r", modifiers: [.control]) // Ctrl+r redoes
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "B"])
    }

    func testYankPasteAndDelete() {
        // yy on A (subtree), then p below C.
        press("y")
        XCTAssertEqual(editor.pendingKeys, "y")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["y", "j", "k", "i", "a"])
        press("y")
        let yanked = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(yanked.contains("- A"), yanked)
        XCTAssertTrue(yanked.contains("  - A1"), yanked)

        press("G") // C
        press("p")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C", "A"])
        XCTAssertEqual(currentText, "A")
        // Pasted subtree has new IDs.
        let pastedID = editor.currentID!
        let originalID = session.document.nodes[0].id
        XCTAssertNotEqual(pastedID, originalID)
        XCTAssertEqual(session.document.nodes[3].children.map(\.text), ["A1", "A2"])

        // P inserts above the current node.
        press("P")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C", "A", "A"])
        XCTAssertEqual(editor.currentID, session.document.nodes[3].id)

        // dd removes current subtree and puts it on the clipboard.
        press("d")
        XCTAssertEqual(editor.pendingKeys, "d")
        press("d")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C", "A"])
        XCTAssertTrue((NSPasteboard.general.string(forType: .string) ?? "").contains("- A"))

        // dj removes current + next sibling.
        press("g"); press("g") // A (first)
        press("d"); press("j")
        XCTAssertEqual(topLevelTexts, ["C", "A"])
    }

    func testDeleteKeepsCursorOnNeighbourInsteadOfJumpingToTop() {
        // Visible order: A, A1, A1a, A2, B, B1, C
        press("}") // B
        XCTAssertEqual(currentText, "B")
        press("d"); press("d") // B and its child B1 are removed
        XCTAssertEqual(topLevelTexts, ["A", "C"])
        XCTAssertEqual(currentText, "C", "dd moves the cursor to the next node, not to the top")

        // Deleting the last node moves to the previous visible node.
        press("d"); press("d") // C (last) is removed
        XCTAssertEqual(topLevelTexts, ["A"])
        XCTAssertEqual(currentText, "A2", "deleting the last node selects the previous visible node")

        // Deleting the first node with children moves to the next remaining node.
        loadMarkdown("- A\n  - A1\n  - A2\n- B\n  - B1\n- C\n")
        press("d"); press("d") // A, A1, A2 are removed
        XCTAssertEqual(topLevelTexts, ["B", "C"])
        XCTAssertEqual(currentText, "B")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["B", "B1", "C"])

        // dk removes the previous sibling and the current node; the cursor lands after the range.
        press("}") // C
        press("d"); press("k") // B (with B1) and C are removed
        XCTAssertEqual(topLevelTexts, [])
        XCTAssertNil(editor.currentID)

        // Visual delete selects the node after the removed range.
        loadMarkdown("- A\n  - A1\n    - A1a\n  - A2\n- B\n")
        press("g"); press("g") // A
        press("j") // A1
        press("V"); press("j") // select A1, A1a
        press("d")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A", "A2", "B"])
        XCTAssertEqual(currentText, "A2")

        // Inside a zoom, dd also stays in the zoomed view and picks the next neighbour.
        loadMarkdown("- A\n  - A1\n    - A1a\n  - A2\n- B\n")
        press("z"); press("i") // zoom into A
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A", "A1", "A1a", "A2"])
        press("j"); press("j") // A1a
        XCTAssertEqual(currentText, "A1a")
        press("d"); press("d")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A", "A1", "A2"])
        XCTAssertEqual(currentText, "A2", "dd inside zoom picks the next visible node")
        XCTAssertEqual(editor.pathString, "/doc/A")
    }

    func testVisualModeDeleteAndYank() {
        press("V")
        XCTAssertEqual(editor.mode, .visual)
        press("j") // A..A1
        press("y")
        let yanked = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(yanked.contains("- A"), yanked)
        XCTAssertTrue(yanked.contains("  - A1"), yanked)
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)

        press("g"); press("g") // A
        press("j") // A1
        press("V")
        press("j") // select A1 and A1a
        press("d")
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(topLevelTexts, ["A", "B", "C"])
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A2"])
    }

    func testVisualCharacterSelectionYankDeleteAndChange() {
        loadMarkdown("- alpha beta gamma\n- 二行目\n")
        press("v")
        XCTAssertEqual(editor.mode, .visual)
        press("e") // select "alpha" (inclusive)
        press("y")
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "alpha")
        XCTAssertEqual(currentText, "alpha beta gamma")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        press("0"); press("l"); press("l") // 'p'
        press("v"); press("e") // select "pha"
        press("d")
        XCTAssertEqual(currentText, "al beta gamma")
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.cursorColumnForTesting, 2)
        press("u")
        XCTAssertEqual(currentText, "alpha beta gamma")

        press("0")
        press("v"); press("e") // select "alpha"
        press("c")
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(currentText, " beta gamma")
        type("ALPHA")
        pressEscape()
        XCTAssertEqual(currentText, "ALPHA beta gamma")

        // v cancels characterwise visual; V switches to nodewise visual, V again cancels.
        press("0")
        press("v")
        press("V")
        XCTAssertEqual(editor.mode, .visual)
        let id = editor.currentID!
        XCTAssertTrue(editor.bulletRowForTesting(id)?.visualSelected == true)
        press("V")
        XCTAssertEqual(editor.mode, .normal)
    }

    func testVisualCharacterSelectionInCodeBlock() {
        loadMarkdown("- Code\n  ```rust\n  let value = 1;\n  ```\n- After\n")
        press("j")
        let codeID = editor.currentID!
        press("v")
        XCTAssertEqual(editor.mode, .visual)
        press("e") // select "let"
        press("y")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "let")
        XCTAssertEqual(editor.mode, .normal)

        press("0")
        press("v"); press("e") // select "let"
        press("d")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, " value = 1;")
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = 1;")
    }

    func testVisualNodeIndentAndOutdent() {
        loadMarkdown("- A\n- B\n- C\n- D\n")
        press("j") // B
        press("V")
        press("j"); press("j") // B..D
        pressTab()
        XCTAssertEqual(editor.mode, .visual)
        XCTAssertEqual(topLevelTexts, ["A"])
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["B", "C", "D"])

        pressTab(shift: true)
        XCTAssertEqual(topLevelTexts, ["A", "B", "C", "D"])
        XCTAssertEqual(editor.mode, .visual)

        pressTab()
        XCTAssertEqual(topLevelTexts, ["A"])
        pressEscape()
        press("u")
        XCTAssertEqual(topLevelTexts, ["A", "B", "C", "D"])

        // Selecting a parent and its child indents the subtree once (top-level selected node only).
        loadMarkdown("- A\n- B\n  - B1\n- C\n")
        press("j") // B
        press("V"); press("j") // B, B1
        pressTab()
        XCTAssertEqual(topLevelTexts, ["A", "C"])
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["B"])
        XCTAssertEqual(session.document.nodes[0].children[0].children.map(\.text), ["B1"])
    }

    func testTypingPipeTableInNodeConvertsToTableOnEscape() {
        loadMarkdown("- \n- 次\n")
        let firstID = session.document.nodes[0].id
        press("i")
        type("| a | b | c |\n| - | - | - |\n| d | e | f|")
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.currentID, firstID)
        guard case .table(let table) = session.document.nodes[0].kind else { return XCTFail("expected table") }
        XCTAssertEqual(table.header, ["a", "b", "c"])
        XCTAssertEqual(table.alignments, [.left, .left, .left])
        XCTAssertEqual(table.rows, [["d", "e", "f"]])
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表: a / b / c", "次"])
        XCTAssertEqual(MarkdownDocument.serialize(session.document), "| a | b | c |\n| --- | --- | --- |\n| d | e | f |\n- 次\n")
        XCTAssertTrue(delegate.lastMessage.contains("表として表示"), delegate.lastMessage)

        press("u")
        guard case .bullet = session.document.nodes[0].kind else { return XCTFail("undo should restore the bullet") }
        XCTAssertEqual(session.document.nodes[0].text, "")
    }

    func testTypingPipeTableUnderLabelBecomesChildTable() {
        loadMarkdown("- 表\n- 次\n")
        press("A") // append at the end of "表"
        type("\n| a | b | c |\n| - | - | - |\n| d | e | f|")
        pressEscape()
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表", "表: a / b / c", "次"])
        XCTAssertEqual(session.document.nodes[0].text, "表")
        guard case .table(let table) = session.document.nodes[0].children[0].kind else { return XCTFail("expected child table") }
        XCTAssertEqual(table.rows, [["d", "e", "f"]])
        XCTAssertEqual(MarkdownDocument.serialize(session.document), "- 表\n  | a | b | c |\n  | --- | --- | --- |\n  | d | e | f |\n- 次\n")
    }

    func testCheckboxToggle() {
        pressReturn(command: true) // A -> unchecked task
        XCTAssertEqual(node(editor.currentID)?.checkbox, false)
        pressReturn(command: true)
        XCTAssertEqual(node(editor.currentID)?.checkbox, true)
        pressReturn(command: true)
        XCTAssertEqual(node(editor.currentID)?.checkbox, nil)
        XCTAssertTrue(session.document.nodes[0].text == "A")
    }

    func testZoomWithCDAndZoomOut() {
        command("cd /doc/A")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[0].id)
        XCTAssertEqual(editor.pathString, "/doc/A")
        // The zoomed node itself stays visible at the top, followed by its visible descendants.
        XCTAssertEqual(editor.visibleNodeCountForTesting, 4) // A, A1, A1a, A2
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A", "A1", "A1a", "A2"])
        XCTAssertEqual(currentText, "A")

        command("pwd")
        XCTAssertEqual(delegate.lastMessage, "/doc/A")

        // Relative cd inside the zoom scope.
        command("cd 根拠") // no such node
        XCTAssertTrue(delegate.lastMessage.contains("見つかりません"), delegate.lastMessage)
        command("cd A1")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[0].children[0].id)
        XCTAssertEqual(editor.pathString, "/doc/A/A1")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A1", "A1a"])
        XCTAssertEqual(currentText, "A1")

        press("-")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[0].id)
        XCTAssertEqual(currentText, "A1")
        press("-")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(currentText, "A")
        XCTAssertEqual(editor.pathString, "/doc")
        XCTAssertEqual(editor.visibleNodeCountForTesting, 7)

        // Zooming into a leaf shows just that node as the root row.
        command("cd /doc/B/B1")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[1].children[0].id)
        XCTAssertEqual(editor.pathString, "/doc/B/B1")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["B1"])
        XCTAssertEqual(currentText, "B1")
        XCTAssertEqual(delegate.lastMessage, "pwd: /doc/B/B1")

        press("-")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[1].id)
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["B", "B1"])
        XCTAssertEqual(currentText, "B1")
    }

    func testZIZoomsIntoCurrentNodeAndMinusReturns() {
        // Cursor starts on A (has children A1, A2).
        press("z")
        XCTAssertEqual(editor.pendingKeys, "z")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["a", "o", "c", "M", "R", "m", "r", "z", "t", "b", "i"])
        press("i")
        XCTAssertNil(editor.pendingKeys)
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[0].id)
        XCTAssertEqual(editor.pathString, "/doc/A")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A", "A1", "A1a", "A2"])
        XCTAssertEqual(currentText, "A", "the zoomed node itself is the current node")
        XCTAssertEqual(delegate.lastMessage, "pwd: /doc/A")

        // zi on the zoom root does not zoom deeper; it just says so.
        press("z"); press("i")
        XCTAssertEqual(editor.pathString, "/doc/A")
        XCTAssertTrue(delegate.lastMessage.contains("すでにこのノードにズーム"), delegate.lastMessage)

        // Move to A1 and press zi: nested zoom keeps A1 at the top with its child A1a.
        press("j")
        XCTAssertEqual(currentText, "A1")
        press("z"); press("i")
        XCTAssertEqual(editor.pathString, "/doc/A/A1")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["A1", "A1a"])
        XCTAssertEqual(currentText, "A1")

        // "-" zooms back out step by step, selecting the node that was the zoom root.
        press("-")
        XCTAssertEqual(editor.pathString, "/doc/A")
        XCTAssertEqual(currentText, "A1")
        press("-")
        XCTAssertEqual(editor.pathString, "/doc")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(currentText, "A")

        // zi on a leaf zooms into the leaf itself (no children needed).
        press("G") // C
        press("{") // B
        press("L") // B1
        XCTAssertEqual(currentText, "B1")
        press("z"); press("i")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[1].children[0].id)
        XCTAssertEqual(editor.pathString, "/doc/B/B1")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["B1"])
        XCTAssertEqual(currentText, "B1")
        XCTAssertEqual(delegate.lastMessage, "pwd: /doc/B/B1")
        press("-")
        XCTAssertEqual(editor.zoomNodeID, session.document.nodes[1].id)
        XCTAssertEqual(currentText, "B1")

        // An unknown continuation after z still gives feedback.
        press("z"); press("x")
        XCTAssertTrue(delegate.lastMessage.contains("未定義"), delegate.lastMessage)
    }

    func testZoomRootOperations() {
        press("z"); press("i") // zoom into A
        XCTAssertEqual(editor.pathString, "/doc/A")
        let aID = session.document.nodes[0].id

        // H on the zoom root zooms out to the parent view.
        press("H")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(currentText, "A")

        press("z"); press("i") // zoom into A again
        XCTAssertEqual(editor.zoomNodeID, aID)

        // Tab / Shift+Tab / J / K / dd are refused on the zoom root with a message.
        pressTab()
        XCTAssertTrue(delegate.lastMessage.contains("ルートノードは字下げできません"), delegate.lastMessage)
        pressTab(shift: true)
        XCTAssertTrue(delegate.lastMessage.contains("ルートノードは字上げできません"), delegate.lastMessage)
        press("J")
        XCTAssertTrue(delegate.lastMessage.contains("ルートノードは移動できません"), delegate.lastMessage)
        press("K")
        XCTAssertTrue(delegate.lastMessage.contains("ルートノードは移動できません"), delegate.lastMessage)
        press("d"); press("d")
        XCTAssertTrue(delegate.lastMessage.contains("ルートノードは削除できません"), delegate.lastMessage)
        XCTAssertEqual(editor.zoomNodeID, aID)
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2"])
        XCTAssertEqual(session.document.nodes.count, 3)

        // o / Enter on the zoom root adds a child at the end.
        press("o")
        XCTAssertEqual(editor.mode, .insert)
        type("tail child")
        pressEscape()
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["A1", "A2", "tail child"])
        XCTAssertEqual(editor.zoomNodeID, aID)
        XCTAssertEqual(currentText, "tail child")

        // O on the zoom root adds a child at the beginning.
        press("g"); press("g") // back to the zoom root A
        XCTAssertEqual(currentText, "A")
        press("O")
        type("head child")
        pressEscape()
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), ["head child", "A1", "A2", "tail child"])

        // L moves to the first child, H returns to the zoom root, H again zooms out.
        press("g"); press("g")
        press("L")
        XCTAssertEqual(currentText, "head child")
        press("H")
        XCTAssertEqual(currentText, "A")
        XCTAssertEqual(editor.zoomNodeID, aID)
        press("H")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(currentText, "A")

        // Enter while editing the zoom root keeps the left text on the root and moves the right
        // part into a new first child.
        press("z"); press("i") // zoom into A
        press("A") // append at the end of "A"
        type("!")
        pressReturn()
        XCTAssertEqual(editor.mode, .insert)
        type("kid")
        pressEscape()
        XCTAssertEqual(session.document.nodes[0].text, "A!")
        XCTAssertEqual(session.document.nodes[0].children.first?.text, "kid")
        XCTAssertEqual(currentText, "kid")
        XCTAssertEqual(editor.zoomNodeID, aID)

        // Backspace at the start of the zoom root does nothing (no merging outside the zoom).
        press("g"); press("g") // zoom root A!
        press("0") // cursor to the first character
        press("i") // INSERT before the first character
        pressBackspace()
        XCTAssertEqual(session.document.nodes.count, 3)
        XCTAssertEqual(session.document.nodes[0].text, "A!")
        XCTAssertEqual(editor.mode, .insert)
        pressEscape()
    }

    func testOpenDocumentDelegationAndHelpAndSplit() {
        // Another doc in the workspace.
        _ = workspace.createDocument(relativePath: "other", content: "- Other\n")
        command("e /other")
        XCTAssertEqual(delegate.openDocumentRequests.count, 1)
        XCTAssertEqual(delegate.openDocumentRequests.first?.0.lastPathComponent, "other.md")

        command("vsplit")
        XCTAssertEqual(delegate.splitRequests.count, 1)
        XCTAssertNil(delegate.splitRequests.first?.1)

        command("vsplit /doc/B")
        XCTAssertEqual(delegate.splitRequests.count, 2)
        XCTAssertEqual(delegate.splitRequests.last?.1?.nodeID, session.document.nodes[1].id)

        press(":", keyCode: 0)
        XCTAssertEqual(delegate.prompts.last?.0, .command)

        press("?")
        XCTAssertEqual(delegate.helpRequests, 1)

        // Ctrl+w then l -> focus pane right.
        press("w", keyCode: 0, modifiers: [.control])
        XCTAssertEqual(editor.pendingKeys, "ctrl+w")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["h", "j", "k", "l", "w"])
        press("l")
        XCTAssertEqual(delegate.focusPaneRequests.last, .right)

        command("q")
        XCTAssertEqual(delegate.closePaneRequests, 1)
    }

    func testMkdirAndTouchCommandsCreateFoldersAndDocuments() {
        command("mkdir work/notes")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("work/notes").path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(delegate.workspaceChanges, 1)
        XCTAssertTrue(delegate.lastMessage.contains("ディレクトリを作成しました: /work/notes"), delegate.lastMessage)

        // Existing directory: friendly message, no duplicate workspace notification.
        command("mkdir work/notes")
        XCTAssertTrue(delegate.lastMessage.contains("既に存在します"), delegate.lastMessage)
        XCTAssertEqual(delegate.workspaceChanges, 1)

        // :touch creates a .md file with one empty bullet and asks the shell to open it.
        command("touch work/notes/idea")
        let createdURL = root.appendingPathComponent("work/notes/idea.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: createdURL.path))
        XCTAssertEqual(try! String(contentsOf: createdURL, encoding: .utf8), "- \n")
        XCTAssertEqual(delegate.workspaceChanges, 2)
        XCTAssertEqual(delegate.openDocumentRequests.last?.0.lastPathComponent, "idea.md")
        XCTAssertNil(delegate.openDocumentRequests.last?.1)
        XCTAssertTrue(delegate.lastMessage.contains("新しいドキュメントを作成して開きました: /work/notes/idea"), delegate.lastMessage)

        // Leading slash and explicit .md extension are accepted.
        command("touch /work/notes/plan.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("work/notes/plan.md").path))
        XCTAssertEqual(delegate.workspaceChanges, 3)

        // :touch on an existing document just opens it.
        let openCount = delegate.openDocumentRequests.count
        command("touch work/notes/idea")
        XCTAssertEqual(delegate.openDocumentRequests.count, openCount + 1)
        XCTAssertTrue(delegate.lastMessage.contains("既に存在します: /work/notes/idea"), delegate.lastMessage)
        XCTAssertEqual(delegate.workspaceChanges, 3, "opening an existing file is not a workspace change")
    }

    func testTouchAndMkdirValidation() {
        command("touch notes.txt")
        XCTAssertTrue(delegate.lastMessage.contains(".md のみ"), delegate.lastMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes.txt.md").path))

        command("mkdir ../outside")
        XCTAssertTrue(delegate.lastMessage.contains("パスが不正"), delegate.lastMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("outside").path))

        command("touch assets/pic")
        XCTAssertTrue(delegate.lastMessage.contains("パスが不正"), delegate.lastMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/pic.md").path))

        command("mkdir")
        XCTAssertTrue(delegate.lastMessage.contains("使い方: :mkdir"), delegate.lastMessage)
        command("touch")
        XCTAssertTrue(delegate.lastMessage.contains("使い方: :touch"), delegate.lastMessage)

        // mkdir refuses to shadow an existing file with the same name.
        try! "x".write(to: root.appendingPathComponent("plain"), atomically: true, encoding: .utf8)
        command("mkdir plain")
        XCTAssertTrue(delegate.lastMessage.contains("同じ名前のファイル"), delegate.lastMessage)
        XCTAssertEqual(delegate.workspaceChanges, 0)
    }

    func testTabCommandsAndGPrefix() {
        // g is the prefix for gg, gt and gT.
        press("g")
        XCTAssertEqual(delegate.pendingHints.last?.map(\.keys), ["g", "t", "T"])
        press("t")
        XCTAssertEqual(delegate.switchTabOffsets.last, 1)
        press("g"); press("T")
        XCTAssertEqual(delegate.switchTabOffsets.last, -1)
        press("g"); press("x")
        XCTAssertTrue(delegate.lastMessage.contains("未定義"), delegate.lastMessage)

        command("tabnew")
        XCTAssertEqual(delegate.newTabTargets.count, 1)
        XCTAssertNil(delegate.newTabTargets.last!)

        command("tabnew /doc/B")
        XCTAssertEqual(delegate.newTabTargets.count, 2)
        XCTAssertEqual(delegate.newTabTargets.last!?.nodeID, session.document.nodes[1].id)

        command("tabnew /nope")
        XCTAssertTrue(delegate.lastMessage.contains("パスが見つかりません"), delegate.lastMessage)
        XCTAssertEqual(delegate.newTabTargets.count, 2)

        command("tabclose")
        XCTAssertEqual(delegate.closeTabRequests, 1)
        command("tabnext")
        XCTAssertEqual(delegate.switchTabOffsets.last, 1)
        command("tabprevious")
        XCTAssertEqual(delegate.switchTabOffsets.last, -1)

        // :sidebar toggles the file list through the shell.
        command("sidebar")
        XCTAssertEqual(delegate.sidebarToggleRequests, 1)
        command("side")
        XCTAssertEqual(delegate.sidebarToggleRequests, 2)
    }

    func testSearchAndNextPrevious() {
        search("A2")
        XCTAssertEqual(editor.searchQuery, "A2")
        XCTAssertEqual(currentText, "A2")
        XCTAssertEqual(delegate.lastMessage, "1/1: A2")

        search("B")
        XCTAssertEqual(currentText, "B")
        // "B" matches B and B1 -> n moves to B1, n wraps to B, N goes back.
        press("n")
        XCTAssertEqual(currentText, "B1")
        press("n")
        XCTAssertEqual(currentText, "B")
        press("N")
        XCTAssertEqual(currentText, "B1")
        pressEscape()
        XCTAssertNil(editor.searchQuery)

        search("存在しない")
        XCTAssertTrue(delegate.lastMessage.contains("見つかりません"), delegate.lastMessage)
    }

    func testSearchRevealsFoldedAndZoomedOutNodes() {
        // Fold A (A1 is hidden), then search for A1a.
        press("z"); press("c")
        search("A1a")
        XCTAssertEqual(currentText, "A1a")
        XCTAssertFalse(session.document.nodes[0].isFolded)
        XCTAssertEqual(delegate.lastMessage, "1/1: A1a")

        // Zoom into A, then search for C which lives outside the zoom scope.
        command("cd /doc/A")
        search("C")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(currentText, "C")
    }

    func testImageURLPasteInInsertMode() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("https://img.supurazako.com/Ar7ZL7J1.webp", forType: .string)

        press("a") // edit A
        guard let textView = activeTextView else { return XCTFail("no text view") }
        textView.paste(nil)
        pressEscape()
        XCTAssertEqual(currentText, "A![image](https://img.supurazako.com/Ar7ZL7J1.webp)")
        XCTAssertTrue(delegate.lastMessage.contains("画像 URL"), delegate.lastMessage)
    }

    func testScreenshotPasteSavesAssetAndEmbedsRelativePath() {
        // Build a tiny PNG and put it on the pasteboard as TIFF (what a screenshot paste looks like).
        let image = NSImage(size: NSSize(width: 12, height: 8))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 12, height: 8).fill()
        image.unlockFocus()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(image.tiffRepresentation!, forType: .tiff)

        press("o") // new empty node below A, INSERT mode
        guard let textView = activeTextView else { return XCTFail("no text view") }
        textView.paste(nil)
        let pastedText = textView.string
        let pasteMessage = delegate.lastMessage
        pressEscape()
        let text = currentText ?? ""
        XCTAssertTrue(text.hasPrefix("![image](assets/"), "text=\(text) pastedText=\(pastedText) message=\(pasteMessage)")
        XCTAssertTrue(text.hasSuffix(".png)"), text)
        let assetName = String(text.dropFirst("![image](assets/".count).dropLast(1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/\(assetName)").path))
        XCTAssertTrue(delegate.lastMessage.contains("assets/"), delegate.lastMessage)
    }

    func testImageResizeRewritesMarkdown() {
        let image = NSImage(size: NSSize(width: 100, height: 50))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 100, height: 50).fill()
        image.unlockFocus()
        let assetPath = workspace.saveAsset(data: image.pngData()!, fileExtension: "png")!
        let docURL = session.url
        try! "- 画像\n  - ![img](\(assetPath))\n".write(to: docURL, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()

        let imageNodeID = session.document.nodes[0].children[0].id
        let embedded = ImageReference.extract(from: session.document.node(id: imageNodeID)!.text)[0]
        editor.rowDidRequestResizeImage(imageNodeID, image: embedded, width: 240)
        let updated = session.document.node(id: imageNodeID)!.text
        XCTAssertEqual(updated, "<img src=\"\(assetPath)\" width=\"240\" alt=\"img\">")
        XCTAssertTrue(delegate.lastMessage.contains("240"), delegate.lastMessage)
    }

    func testExternalReloadRefreshesEditor() {
        let docURL = session.url
        try! "- 外部で変更\n- 二番目\n".write(to: docURL, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()
        XCTAssertEqual(currentText, "外部で変更")
        XCTAssertEqual(editor.mode, .normal)
    }

    func testLiveCodeFileReferenceRowUpdatesWhenFileChanges() {
        let docURL = session.url
        let sourceURL = root.appendingPathComponent("snippet.swift")
        try! "let a = 1\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        let markdown = """
        - Code
          ```swift file:snippet.swift
          // old snapshot
          ```
        - After
        """
        try! markdown.write(to: docURL, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()

        let codeID = session.document.nodes[0].children[0].id
        let before = editor.rowHeightForTesting(codeID)
        XCTAssertGreaterThan(before, 30, "code row should have a real height")

        // Rewrite the referenced file with many more lines.
        let newContent = (1...12).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        try! (newContent + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)

        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            if editor.rowHeightForTesting(codeID) > before + 40 { break }
        }
        let after = editor.rowHeightForTesting(codeID)
        XCTAssertGreaterThan(after, before + 40, "live code row should grow after the referenced file changes (before=\(before), after=\(after))")

        // Saving writes the fresh snapshot into the Markdown file so other tools can read it too.
        session.saveNow()
        let saved = try! String(contentsOf: docURL, encoding: .utf8)
        XCTAssertTrue(saved.contains("let value12 = 12"), saved)
    }

    func testMissingCodeFileFallsBackToSnapshot() {
        let docURL = session.url
        let markdown = """
        - Code
          ```swift file:does-not-exist.swift
          // snapshot content
          ```
        - After
        """
        try! markdown.write(to: docURL, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()
        let codeID = session.document.nodes[0].children[0].id
        XCTAssertGreaterThan(editor.rowHeightForTesting(codeID), 30)
        XCTAssertEqual(session.document.nodes[0].children[0].codeBlock?.filePath, "does-not-exist.swift")
        // Saving keeps the missing path and the old snapshot.
        session.saveNow()
        let saved = try! String(contentsOf: docURL, encoding: .utf8)
        XCTAssertTrue(saved.contains("file:does-not-exist.swift"), saved)
        XCTAssertTrue(saved.contains("// snapshot content"), saved)
    }

    // MARK: - Code block editing & copy

    private var activeCodeTextView: CodeTextView? {
        window.firstResponder as? CodeTextView
    }

    private func typeCode(_ text: String) {
        guard let view = activeCodeTextView else {
            XCTFail("expected the code text view to be first responder")
            return
        }
        view.insertText(text, replacementRange: view.selectedRange())
    }

    func testPlainCodeBlockCanBeEditedInInsertMode() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n- After\n")
        XCTAssertEqual(currentText, "Code")
        press("j") // move to the code block row
        let codeID = session.document.nodes[0].children[0].id
        XCTAssertEqual(editor.currentID, codeID)

        press("A") // edit the code block at the end of the line
        XCTAssertEqual(editor.mode, .insert)
        guard let codeView = activeCodeTextView else { return XCTFail("the code text view should take focus in INSERT mode") }
        XCTAssertEqual(codeView.string, "```swift\nlet a = 1\n```")
        XCTAssertEqual(codeView.selectedRange().location, 18)
        XCTAssertTrue(editor.positionText.contains("2行 10列"), editor.positionText)

        typeCode(" // comment")
        press("\r", keyCode: 36) // newline inside the code block
        typeCode("let b = 2")
        XCTAssertEqual(editor.mode, .insert, "Enter inside a code block must not create an outline node")
        XCTAssertTrue(editor.positionText.contains("3行 10列"), editor.positionText)
        XCTAssertEqual(session.document.nodes[0].children.count, 1)

        press("\u{1b}", keyCode: 53) // Esc -> NORMAL
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertTrue(window.firstResponder === editor)
        guard case .codeBlock(let block) = session.document.node(id: codeID)?.kind else { return XCTFail("expected code block") }
        XCTAssertEqual(block.content, "let a = 1 // comment\nlet b = 2")
        XCTAssertEqual(block.language, "swift")
        XCTAssertEqual(editor.currentID, codeID)

        // Saving writes the edited code back into the Markdown file with proper indentation.
        session.saveNow()
        let saved = try! String(contentsOf: session.url, encoding: .utf8)
        XCTAssertTrue(saved.contains("  ```swift\n  let a = 1 // comment\n  let b = 2\n  ```"), saved)
    }

    func testCodeEditingAutoIndentTabShiftTabAndUndo() {
        loadMarkdown("- Code\n  ```python\n      def f():\n          pass\n  ```\n")
        press("j")
        let codeID = session.document.nodes[0].children[0].id
        // Word motions work inside code blocks and cross lines: w x4 lands on "pass" on line 2.
        for _ in 0..<4 { press("w") }
        XCTAssertEqual(editor.codeCursorColumnForTesting, 21, "w should cross the newline to 'pass'")
        press("$") // end of the current (second) line
        XCTAssertEqual(editor.codeCursorColumnForTesting, 24)
        press("A") // edit at the end of the current line
        guard activeCodeTextView != nil else { return XCTFail("no code text view") }

        press("\r", keyCode: 36) // keeps the 8 leading spaces of the current line
        typeCode("return 1")
        press("\t", keyCode: 48, modifiers: [.shift]) // removes 4 leading spaces -> 4 spaces remain
        typeCode("!")
        press("\t", keyCode: 48) // inserts 4 spaces at the caret
        typeCode("# done")
        press("\u{1b}", keyCode: 53)

        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "    def f():\n        pass\n    return 1!    # done")

        // Undo reverts the whole code editing session in one step.
        press("u")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "    def f():\n        pass")
        press("r", modifiers: [.control]) // redo brings the edit back
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "    def f():\n        pass\n    return 1!    # done")
    }

    func testCodeBlockDoubleClickEntersEditingAtPosition() {
        loadMarkdown("- Code\n  ```swift\n  let value = 1\n  ```\n")
        let codeID = session.document.nodes[0].children[0].id
        editor.rowDidRequestEnterInsert(codeID, caretIndex: 4) // after "let "
        XCTAssertEqual(editor.mode, .insert)
        guard let codeView = activeCodeTextView else { return XCTFail("no code text view") }
        XCTAssertEqual(codeView.selectedRange().location, 13)
        typeCode("old")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let oldvalue = 1")
    }

    func testFileReferencedCodeBlockStaysReadOnly() {
        let sourceURL = root.appendingPathComponent("snippet.swift")
        try! "let a = 1\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        loadMarkdown("- Code\n  ```swift file:snippet.swift\n  // old\n  ```\n")
        press("j")
        let codeID = session.document.nodes[0].children[0].id
        XCTAssertEqual(editor.currentID, codeID)

        press("i")
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertTrue(delegate.lastMessage.contains("読み取り専用"), delegate.lastMessage)

        editor.rowDidRequestEnterInsert(codeID, caretIndex: 0)
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertTrue(delegate.lastMessage.contains("読み取り専用"), delegate.lastMessage)

        // The live content still comes from the referenced file, not the snapshot.
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.filePath, "snippet.swift")
    }

    func testCodeBlockCopyButtonCopiesContentToPasteboard() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  print(a)\n  ```\n")
        let codeID = session.document.nodes[0].children[0].id
        let row = editor.codeRowForTesting(codeID)!
        XCTAssertTrue(row.isEditableCodeBlock)
        let center = row.convert(NSPoint(x: row.copyButtonRectForTesting.midX, y: row.copyButtonRectForTesting.midY), to: nil)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: center,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
        row.mouseDown(with: event)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "let a = 1\nprint(a)")
        XCTAssertTrue(row.isShowingCopiedForTesting)
        XCTAssertEqual(editor.currentID, session.document.nodes[0].id, "clicking copy does not change the current node")
    }

    func testCodeBlockCopyButtonCopiesLiveFileContent() {
        let sourceURL = root.appendingPathComponent("snippet.swift")
        try! "let live = 42\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        loadMarkdown("- Code\n  ```swift file:snippet.swift\n  // old snapshot\n  ```\n")
        let codeID = session.document.nodes[0].children[0].id
        let row = editor.codeRowForTesting(codeID)!
        XCTAssertFalse(row.isEditableCodeBlock)
        row.performCopy()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "let live = 42")
    }

    func testDoubleJInCodeEditingExitsToNormal() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n- After\n")
        press("j")
        let codeID = session.document.nodes[0].children[0].id
        press("A") // edit at the end of the line
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertNotNil(activeCodeTextView)

        press("j", keyCode: 38)
        XCTAssertEqual(editor.mode, .insert, "a single j stays in code editing")
        XCTAssertEqual(activeCodeTextView?.string, "```swift\nlet a = 1j\n```")
        press("j", keyCode: 38)
        XCTAssertEqual(editor.mode, .normal, "jj leaves code editing")
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let a = 1", "both j's are swallowed")

        // Normal-mode keys work right away.
        press("j")
        XCTAssertEqual(currentText, "After")
    }

    func testCodeTextSelectionInNormalModeAndForwardedKeys() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  print(a)\n  ```\n- After\n")
        let codeID = session.document.nodes[0].children[0].id
        let row = editor.codeRowForTesting(codeID)!
        let textView = row.codeTextViewForTesting
        XCTAssertTrue(textView.isSelectable, "code text must be selectable in NORMAL mode")
        XCTAssertFalse(textView.isEditable)
        XCTAssertFalse(textView.isEditingMode)

        // Simulate a click inside the code text: the node becomes current, the text view keeps focus
        // so a drag selection can follow, and a selection range can be set.
        row.codeTextViewDidClick(textView)
        XCTAssertEqual(editor.currentID, codeID)
        window.makeFirstResponder(textView)
        XCTAssertTrue(window.firstResponder === textView)
        textView.setSelectedRange(NSRange(location: 4, length: 3))
        XCTAssertEqual((textView.string as NSString).substring(with: textView.selectedRange()), "a =")
        XCTAssertEqual(editor.mode, .normal)

        // A NORMAL-mode key typed while the read-only code view has focus is forwarded to the editor.
        (window.firstResponder as? NSResponder)?.keyDown(with: keyEvent("j", keyCode: 38))
        XCTAssertEqual(currentText, "After")
        XCTAssertTrue(window.firstResponder === editor)

        // Pressing i again from NORMAL enters code editing at the start.
        press("k") // back to the code block
        XCTAssertEqual(editor.currentID, codeID)
        press("i")
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(activeCodeTextView?.selectedRange().location, 9)
    }

    func testCodeTextDoubleClickEntersEditingAtClickedOffset() {
        loadMarkdown("- Code\n  ```swift\n  let value = 1\n  ```\n")
        let codeID = session.document.nodes[0].children[0].id
        let row = editor.codeRowForTesting(codeID)!
        let textView = row.codeTextViewForTesting
        let location = textView.convert(NSPoint(x: 2, y: 8), to: nil)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: location,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 2,
            pressure: 1
        )!
        textView.mouseDown(with: event)
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(editor.currentID, codeID)
        guard let codeView = activeCodeTextView else { return XCTFail("double-click should focus the code text view") }
        XCTAssertEqual(codeView.selectedRange().location, 9)
        typeCode("old")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "oldlet value = 1")
    }

    func testVisualModeOnCodeBlockShowsSelectionAndYanks() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n- After\n")
        press("j")
        let codeID = session.document.nodes[0].children[0].id
        XCTAssertEqual(editor.currentID, codeID)
        press("V")
        XCTAssertEqual(editor.mode, .visual)
        XCTAssertTrue(editor.codeRowForTesting(codeID)?.visualSelected == true, "the code block row is highlighted in VISUAL mode")
        press("y")
        let yanked = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(yanked.contains("```swift"), yanked)
        XCTAssertTrue(yanked.contains("let a = 1"), yanked)
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.visibleNodeCountForTesting, 3)
    }

    func testCodeBlockCursorWordMovementAndCursorAwareInsert() {
        loadMarkdown("- Code\n  ```swift\n  let value = 1\n  print(value)\n  ```\n- After\n")
        press("j")
        let codeID = session.document.nodes[0].children[0].id
        XCTAssertEqual(editor.currentID, codeID)
        XCTAssertEqual(editor.codeCursorColumnForTesting, 0)
        XCTAssertTrue(editor.isCodeCursorVisibleForTesting, "NORMAL mode shows a block cursor inside the code block")
        XCTAssertTrue(editor.positionText.contains("1行 1列"), editor.positionText)

        // w / e / b word motions, including across lines (newline is whitespace).
        press("w")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 4, "w -> 'value'")
        press("w")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 10, "w -> '='")
        press("w")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 12, "w -> '1'")
        press("w")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14, "w crosses the newline to 'print'")
        XCTAssertTrue(editor.positionText.contains("2行 1列"), editor.positionText)
        press("e")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 18, "e -> end of 'print'")
        press("b")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14, "b -> start of 'print'")

        // 0 / ^ / $ work on the current code line.
        press("$")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 25, "$ -> end of 'print(value)'")
        press("0")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14)
        press("^")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14)

        // Moving to a bullet node hides the code cursor; coming back restores the remembered column.
        press("j")
        XCTAssertEqual(currentText, "After")
        XCTAssertFalse(editor.isCodeCursorVisibleForTesting)
        press("k")
        XCTAssertEqual(editor.currentID, codeID)
        XCTAssertTrue(editor.isCodeCursorVisibleForTesting)
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14)

        // i inserts before the character under the code cursor.
        press("i")
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(activeCodeTextView?.selectedRange().location, 23)
        typeCode("X")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = 1\nXprint(value)")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14, "cursor sits on the typed 'X'")

        // a inserts after the character under the cursor.
        press("a")
        typeCode("!")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = 1\nX!print(value)")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 15, "cursor sits on '!'")

        // A appends at the end of the current line, I inserts at the first non-blank of the line.
        press("A")
        typeCode(";")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = 1\nX!print(value);")
        press("0")
        press("I")
        typeCode(">")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = 1\n>X!print(value);")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 14)

        // Indented lines: I skips the leading whitespace, A goes to the end of the line.
        loadMarkdown("- Code\n  ```python\n      def f():\n          pass\n  ```\n")
        press("j")
        press("0")
        press("I")
        typeCode("# ")
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(session.document.node(id: session.document.nodes[0].children[0].id)?.codeBlock?.content, "    # def f():\n        pass")
    }

    func testEmptyNodeEditingShowsVisibleCaretInsteadOfOnlyRowHighlight() {
        // New node via o: the text view used to stay hidden until the first character was typed,
        // so an empty node in INSERT showed only the row highlight (no caret at all).
        press("o")
        XCTAssertEqual(editor.mode, .insert)
        let newID = editor.currentID!
        XCTAssertEqual(currentText, "")
        let row = editor.bulletRowForTesting(newID)!
        XCTAssertFalse(row.isTextViewHiddenForTesting, "empty node being edited must show its text view (and caret)")
        XCTAssertGreaterThan(row.textViewHeightForTesting, 14)
        XCTAssertNotNil(activeTextView)
        XCTAssertFalse(editor.isCursorVisibleForTesting, "the NORMAL block cursor is replaced by the text caret in INSERT")

        type("hello")
        XCTAssertEqual(currentText, "hello")
        XCTAssertFalse(row.isTextViewHiddenForTesting)
        pressEscape()
        XCTAssertTrue(editor.isCursorVisibleForTesting)

        // An existing empty node opened with i also shows the caret right away.
        loadMarkdown("- \n- B\n")
        XCTAssertEqual(currentText, "")
        XCTAssertTrue(editor.isCursorVisibleForTesting)
        press("i")
        XCTAssertEqual(editor.mode, .insert)
        let emptyRow = editor.bulletRowForTesting(editor.currentID!)!
        XCTAssertFalse(emptyRow.isTextViewHiddenForTesting)
        XCTAssertGreaterThan(emptyRow.textViewHeightForTesting, 14)
        XCTAssertNotNil(activeTextView)
        type("first")
        XCTAssertEqual(currentText, "first")
        pressEscape()
        XCTAssertEqual(session.document.nodes[0].text, "first")
        XCTAssertEqual(session.document.nodes[1].text, "B")
    }

    func testTableNodeRendersAndSupportsNodeOperations() {
        let markdown = """
        - 表
          | 項目 | Basic | Tab5 |
          | --- | ---: | ---: |
          | 遅延 | 66.61 ms | 10.42 ms |
        - 次
        """
        loadMarkdown(markdown)
        let tableID = session.document.nodes[0].children[0].id
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表", "表: 項目 / Basic / Tab5", "次"])
        XCTAssertGreaterThan(editor.rowHeightForTesting(tableID), 50, "table row should be sized by its rows")

        press("j") // move to the table row
        XCTAssertEqual(editor.currentID, tableID)
        press("j")
        XCTAssertEqual(currentText, "次")
        press("k")
        XCTAssertEqual(editor.currentID, tableID)

        // yy copies the table as Markdown.
        press("y"); press("y")
        let yanked = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(yanked.contains("| 項目 | Basic | Tab5 |"), yanked)
        XCTAssertTrue(yanked.contains("| 遅延 | 66.61 ms | 10.42 ms |"), yanked)

        // dd deletes the table and moves to the next node; undo restores it.
        press("d"); press("d")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表", "次"])
        XCTAssertEqual(currentText, "次")
        press("u")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表", "表: 項目 / Basic / Tab5", "次"])
    }

    func testEscFromMiddleOfListAndCodeKeepsCursor() {
        loadMarkdown("- alpha beta\n- 次\n")
        press("l"); press("l")
        press("a")
        type("X")
        pressEscape()
        XCTAssertEqual(currentText, "alpXha beta")
        XCTAssertEqual(editor.cursorColumnForTesting, 3)

        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n- After\n")
        press("j")
        let codeID = editor.currentID!
        press("i")
        guard let codeView = activeCodeTextView else { return XCTFail("expected code text view") }
        XCTAssertEqual(codeView.string, "```swift\nlet a = 1\n```")
        // Edit in the middle of the code (not at the start/end) and leave with Esc.
        codeView.setSelectedRange(NSRange(location: 14, length: 0)) // after "let a"
        typeCode("X")
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let aX = 1")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 5)
    }

    func testCodeBlockEditingValidatesFenceAndRevertsOnFocusLoss() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n- After\n")
        press("j")
        let codeID = editor.currentID!
        press("i")
        guard var codeView = activeCodeTextView else { return XCTFail("expected code text view") }
        XCTAssertEqual(codeView.string, "```swift\nlet a = 1\n```")
        // While editing, the fenced Markdown is shown as list-like text (body font).
        let font = codeView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.pointSize ?? 0, Theme.bodyFont.pointSize, accuracy: 0.01)

        // Removing the closing fence keeps INSERT active with a message.
        codeView.string = "```swift\nlet a = 1"
        pressEscape()
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertTrue(delegate.lastMessage.contains("解釈できません"), delegate.lastMessage)

        // Fixing the fence commits the new content.
        codeView = activeCodeTextView ?? codeView
        codeView.string = "```swift\nlet a = 2\n```"
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let a = 2")

        // An invalid draft reverts to the original code when focus leaves the row.
        press("i")
        let invalidView = activeCodeTextView!
        invalidView.string = "```swift\nbroken"
        editor.rowDidRequestSelect(session.document.nodes[1].id)
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let a = 2")
        XCTAssertTrue(delegate.lastMessage.contains("元のコードに戻しました"), delegate.lastMessage)
    }

    func testTypingCodeFenceInNodeConvertsToCodeBlockOnEscape() {
        loadMarkdown("- \n- 次\n")
        let firstID = session.document.nodes[0].id
        press("i")
        type("```swift\nlet x = 1\nprint(x)\n```")
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.currentID, firstID)
        guard case .codeBlock(let block) = session.document.nodes[0].kind else { return XCTFail("expected code block") }
        XCTAssertEqual(block.language, "swift")
        XCTAssertEqual(block.content, "let x = 1\nprint(x)")
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["code: swift", "次"])
        XCTAssertEqual(MarkdownDocument.serialize(session.document), "```swift\nlet x = 1\nprint(x)\n```\n- 次\n")
        XCTAssertTrue(delegate.lastMessage.contains("コードブロックとして表示"), delegate.lastMessage)

        press("u")
        guard case .bullet = session.document.nodes[0].kind else { return XCTFail("undo should restore the bullet") }
        XCTAssertEqual(session.document.nodes[0].text, "")
    }

    func testTypingCodeFenceUnderLabelBecomesChildCodeBlock() {
        loadMarkdown("- コード\n- 次\n")
        press("A")
        type("\n```rust\nfn main() {}\n```")
        pressEscape()
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["コード", "code: rust", "次"])
        XCTAssertEqual(session.document.nodes[0].text, "コード")
        guard case .codeBlock(let block) = session.document.nodes[0].children[0].kind else { return XCTFail("expected child code block") }
        XCTAssertEqual(block.language, "rust")
        XCTAssertEqual(block.content, "fn main() {}")
        XCTAssertEqual(MarkdownDocument.serialize(session.document), "- コード\n  ```rust\n  fn main() {}\n  ```\n- 次\n")
    }

    func testTableCanBeEditedInPlaceAndUpdatesGrid() {
        let markdown = """
        - 表
          | 項目 | Basic |
          | --- | ---: |
          | 遅延 | 66.61 ms |
        - 次
        """
        loadMarkdown(markdown)
        let tableID = session.document.nodes[0].children[0].id
        press("j")
        XCTAssertEqual(editor.currentID, tableID)

        press("i")
        XCTAssertEqual(editor.mode, .insert)
        let row = editor.tableRowForTesting(tableID)!
        XCTAssertTrue(row.isEditingForTesting)
        let textView = row.tableTextViewForTesting
        XCTAssertTrue(window.firstResponder === textView, "the table text view should take focus in INSERT mode")
        XCTAssertEqual(textView.string, "| 項目 | Basic |\n| --- | ---: |\n| 遅延 | 66.61 ms |")

        textView.string = "| 項目 | Basic |\n| --- | ---: |\n| 遅延 | 10.42 ms |\n| 受信 | 100/100 |"
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        XCTAssertEqual(editor.currentID, tableID)
        guard case .table(let table) = session.document.node(id: tableID)?.kind else { return XCTFail("expected table") }
        XCTAssertEqual(table.rows, [["遅延", "10.42 ms"], ["受信", "100/100"]])
        XCTAssertEqual(table.alignments, [.left, .right])
        XCTAssertEqual(editor.visibleNodeTitlesForTesting, ["表", "表: 項目 / Basic", "次"])
        XCTAssertEqual(MarkdownDocument.serialize(session.document), "- 表\n  | 項目 | Basic |\n  | --- | ---: |\n  | 遅延 | 10.42 ms |\n  | 受信 | 100/100 |\n- 次\n")

        // Undo restores the previous table in one step.
        press("u")
        guard case .table(let restored) = session.document.node(id: tableID)?.kind else { return XCTFail("expected table") }
        XCTAssertEqual(restored.rows, [["遅延", "66.61 ms"]])

        // Double-click / rowDidRequestEnterInsert enters editing; an invalid draft stays in editing.
        editor.rowDidRequestEnterInsert(tableID, caretIndex: nil)
        XCTAssertEqual(editor.mode, .insert)
        let editRow = editor.tableRowForTesting(tableID)!
        XCTAssertTrue(editRow.isEditingForTesting)
        editRow.tableTextViewForTesting.string = "| broken |"
        pressEscape()
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertTrue(delegate.lastMessage.contains("表として解釈できません"), delegate.lastMessage)

        // Fixing the draft and pressing Esc commits it.
        editRow.tableTextViewForTesting.string = "| A | B |\n| - | - |\n| 1 | 2 |"
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
        guard case .table(let fixed) = session.document.node(id: tableID)?.kind else { return XCTFail("expected table") }
        XCTAssertEqual(fixed.header, ["A", "B"])
        XCTAssertEqual(fixed.rows, [["1", "2"]])
    }

    // MARK: - Japanese IME composition (marked text)

    func testIMEMarkedTextEnterAndTabAreNotTreatedAsOutlineCommands() {
        // Move to B (second top-level node) so Tab would normally indent it under A.
        press("}")
        XCTAssertEqual(currentText, "B")
        press("a")
        XCTAssertEqual(editor.mode, .insert)
        guard let textView = activeTextView else { return XCTFail("expected RowTextView") }
        let topCount = session.document.nodes.count
        let aChildren = session.document.nodes[0].children.map(\.text)

        // Simulate the Japanese IME composing text (marked text).
        textView.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(textView.hasMarkedText())

        // Tab during composition must not indent the node.
        press("\t", keyCode: 48)
        XCTAssertEqual(editor.mode, .insert, "Tab during IME composition must not leave INSERT")
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), aChildren, "Tab during IME composition must not indent the node")
        XCTAssertEqual(session.document.nodes.count, topCount)

        // Enter during composition must not create a new node.
        if !textView.hasMarkedText() {
            textView.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        XCTAssertTrue(textView.hasMarkedText())
        press("\r", keyCode: 36)
        XCTAssertEqual(editor.mode, .insert, "Enter during IME composition must not leave INSERT")
        XCTAssertEqual(session.document.nodes.count, topCount, "Enter during IME composition must not create a node")
        XCTAssertEqual(session.document.nodes[0].children.map(\.text), aChildren)

        // End the composition; Enter now creates a node as usual.
        if textView.hasMarkedText() { textView.unmarkText() }
        XCTAssertFalse(textView.hasMarkedText())
        press("\r", keyCode: 36)
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(session.document.nodes.count, topCount + 1, "Enter after composition ends creates a new node")
        pressEscape()
        XCTAssertEqual(editor.mode, .normal)
    }

    func testIMEMarkedTextEnterInCodeEditingDoesNotGoThroughOutlineHandlers() {
        loadMarkdown("- Code\n  ```swift\n  let a = 1\n  ```\n")
        press("j")
        press("A") // end of the code line
        guard let codeView = activeCodeTextView else { return XCTFail("no code view") }
        codeView.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(codeView.hasMarkedText())
        press("\r", keyCode: 36)
        XCTAssertEqual(editor.mode, .insert, "Enter during IME composition must stay in code editing")
        if codeView.hasMarkedText() { codeView.unmarkText() }
        press("\u{1b}", keyCode: 53)
        XCTAssertEqual(editor.mode, .normal)
    }

    // MARK: - NORMAL-mode cursor position

    private func loadMarkdown(_ markdown: String) {
        try! markdown.write(to: session.url, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()
    }

    func testNormalModeCursorStartsAtFirstCharacterAndIsVisible() {
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        XCTAssertTrue(editor.isCursorVisibleForTesting, "NORMAL mode should show a block cursor on the current row")
        press("v")
        XCTAssertFalse(editor.isCursorVisibleForTesting, "the block cursor is hidden in VISUAL mode")
        pressEscape()
        XCTAssertTrue(editor.isCursorVisibleForTesting)
    }

    func testWordMotionsAndLineEdgesWithinNode() {
        loadMarkdown("- alpha beta gamma\n- short\n")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        press("w")
        XCTAssertEqual(editor.cursorColumnForTesting, 6, "w moves to the start of 'beta'")
        press("w")
        XCTAssertEqual(editor.cursorColumnForTesting, 11, "w moves to the start of 'gamma'")
        press("w")
        XCTAssertEqual(editor.cursorColumnForTesting, 15, "w at the last word stops on the last character")

        press("b")
        XCTAssertEqual(editor.cursorColumnForTesting, 11)
        press("b")
        XCTAssertEqual(editor.cursorColumnForTesting, 6)
        press("b")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        press("b")
        XCTAssertEqual(editor.cursorColumnForTesting, 0, "b at the start stays put")

        press("e")
        XCTAssertEqual(editor.cursorColumnForTesting, 4, "e moves to the end of 'alpha'")
        press("e")
        XCTAssertEqual(editor.cursorColumnForTesting, 9, "e moves to the end of 'beta'")
        press("e")
        XCTAssertEqual(editor.cursorColumnForTesting, 15, "e moves to the end of 'gamma'")

        press("$")
        XCTAssertEqual(editor.cursorColumnForTesting, 15)
        press("0")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        // Desired column is remembered while moving vertically between nodes of different lengths.
        press("$")
        XCTAssertEqual(editor.cursorColumnForTesting, 15)
        press("j") // "short" has 5 characters
        XCTAssertEqual(currentText, "short")
        XCTAssertEqual(editor.cursorColumnForTesting, 4, "clamped to the last character of the shorter node")
        press("k")
        XCTAssertEqual(currentText, "alpha beta gamma")
        XCTAssertEqual(editor.cursorColumnForTesting, 15, "the preferred column is restored on the longer node")
    }

    func testFirstNonBlankMotion() {
        // Rendered text is "  indented" (10 characters, first two are spaces).
        loadMarkdown("- `  indented`\n- next\n")
        press("$")
        XCTAssertEqual(editor.cursorColumnForTesting, 9)
        press("^")
        XCTAssertEqual(editor.cursorColumnForTesting, 2, "^ moves to the first non-blank character")
        press("0")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        // I inserts at the first non-blank rendered character, inside the code span in raw Markdown.
        press("I")
        type(">")
        pressEscape()
        XCTAssertEqual(currentText, "`  >indented`")
        XCTAssertEqual(editor.cursorColumnForTesting, 2, "the cursor sits on the inserted character")
    }

    func testInsertAtCursorUsesRawMarkdownOffsets() {
        loadMarkdown("- **bold** text\n")
        // Rendered text is "bold text"; cursor starts on 'b'.
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        press("i") // before 'b' -> raw offset 2 (after "**")
        XCTAssertEqual(editor.mode, .insert)
        type("X")
        pressEscape()
        XCTAssertEqual(currentText, "**Xbold** text")
        // After leaving INSERT the block cursor sits on the last typed character ('X').
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        XCTAssertTrue(editor.isCursorVisibleForTesting)

        // A always appends at the end of the raw text.
        press("A")
        type("!")
        pressEscape()
        XCTAssertEqual(currentText, "**Xbold** text!")
        XCTAssertEqual(editor.cursorColumnForTesting, ("Xbold text!" as NSString).length - 1)

        // I inserts at the first non-blank rendered character.
        press("0")
        press("I")
        type(">")
        pressEscape()
        XCTAssertEqual(currentText, "**>Xbold** text!")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)

        // a inserts after the character under the cursor, keeping Markdown markers intact.
        loadMarkdown("- a **bold**\n- b\n")
        press("w") // start of the rendered word "bold" (rendered index 2)
        XCTAssertEqual(editor.cursorColumnForTesting, 2)
        press("a") // after 'b' -> raw offset 5 (before 'o')
        type("Y")
        pressEscape()
        XCTAssertEqual(currentText, "a **bYold**")
        XCTAssertEqual(editor.cursorColumnForTesting, 3, "the cursor sits on 'Y'")
    }

    func testInsertAtCursorOnPlainTextAndMidWord() {
        loadMarkdown("- alpha beta gamma\n- short\n")
        press("w") // start of "beta" (6)
        press("w") // start of "gamma" (11)
        press("i")
        type("X")
        pressEscape()
        XCTAssertEqual(currentText, "alpha beta Xgamma")
        XCTAssertEqual(editor.cursorColumnForTesting, 11, "cursor sits on the last typed character 'X'")

        press("0")
        press("a") // after 'a' of "alpha"
        type("!")
        pressEscape()
        XCTAssertEqual(currentText, "a!lpha beta Xgamma")
        XCTAssertEqual(editor.cursorColumnForTesting, 1)

        press("A")
        type("?")
        pressEscape()
        XCTAssertEqual(currentText, "a!lpha beta Xgamma?")
    }

    func testDoubleClickInsertionIndexMapsToRawOffset() {
        loadMarkdown("- **bold** text\n")
        // Clicking after the 4th rendered character ("bold|") maps to raw offset 6 (after "**bold").
        editor.rowDidRequestEnterInsert(session.document.nodes[0].id, caretIndex: 4)
        XCTAssertEqual(editor.mode, .insert)
        type("Z")
        pressEscape()
        XCTAssertEqual(currentText, "**bold**Z text")

        // Clicking inside the bold text (rendered offset 2, between 'o' and 'l') inserts in raw Markdown.
        loadMarkdown("- **bold** text\n")
        editor.rowDidRequestEnterInsert(session.document.nodes[0].id, caretIndex: 2)
        type("Z")
        pressEscape()
        XCTAssertEqual(currentText, "**boZld** text")
    }

    func testPositionTextShowsNodeIndexAndCaretColumn() {
        // Initial document: 7 visible nodes (A, A1, A1a, A2, B, B1, C).
        XCTAssertEqual(editor.positionText, "1/7 (14%)")
        XCTAssertEqual(delegate.positions.last, "1/7 (14%)")
        press("j")
        XCTAssertEqual(editor.positionText, "2/7 (29%)")
        press("G")
        XCTAssertEqual(editor.positionText, "7/7 (100%)")
        press("g"); press("g")
        press("a") // end of "A": caret at column 2 (1-based)
        XCTAssertEqual(editor.positionText, "1/7 (14%) · 2列")
        XCTAssertEqual(delegate.positions.last, "1/7 (14%) · 2列")
        type("!")
        pressEscape()
        XCTAssertEqual(editor.positionText, "1/7 (14%)")
        XCTAssertFalse(editor.positionText.contains("列"))
    }

    func testEmptyNodeHasTheSameRowHeightAsTextNodes() {
        loadMarkdown("- \n- hello\n- 二行目\n")
        let emptyID = session.document.nodes[0].id
        let textID = session.document.nodes[1].id
        XCTAssertEqual(editor.rowHeightForTesting(emptyID), editor.rowHeightForTesting(textID), accuracy: 0.5, "an empty node should be as tall as a one-line text node")
        XCTAssertGreaterThan(editor.rowHeightForTesting(emptyID), 26)
        // The block cursor is visible on the empty node in NORMAL mode.
        XCTAssertEqual(editor.currentID, emptyID)
        XCTAssertTrue(editor.isCursorVisibleForTesting)

        // Same height while editing the empty node in INSERT mode.
        press("i")
        XCTAssertEqual(editor.rowHeightForTesting(emptyID), editor.rowHeightForTesting(textID), accuracy: 6.0)
        pressEscape()

        // Image-only nodes keep their compact layout (image in place of the text line).
        let image = NSImage(size: NSSize(width: 120, height: 60))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 120, height: 60).fill()
        image.unlockFocus()
        let assetPath = workspace.saveAsset(data: image.pngData()!, fileExtension: "png")!
        loadMarkdown("- ![img](\(assetPath))\n- hello\n")
        let imageID = session.document.nodes[0].id
        let imageRowHeight = editor.rowHeightForTesting(imageID)
        XCTAssertGreaterThan(imageRowHeight, 50, "the image row should be sized by the image")
        XCTAssertLessThan(imageRowHeight, 100, "no extra empty text line above an image-only node")
    }

    func testXDeletesCharacterUnderCursorInNormalMode() {
        loadMarkdown("- abc\n- 二行目\n")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        press("x")
        XCTAssertEqual(currentText, "bc")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        press("l")
        press("x")
        XCTAssertEqual(currentText, "b")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        press("x")
        XCTAssertEqual(currentText, "")
        XCTAssertEqual(editor.mode, .normal)
        // Deleting on an empty node is a no-op and never crashes.
        press("x")
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(currentText, "b")
        press("u")
        XCTAssertEqual(currentText, "bc")
    }

    func testXDeletesRawMarkdownCharInsideInlineFormattingAndEmoji() {
        loadMarkdown("- **abc**\n- a😀b\n")
        press("l") // rendered "abc": cursor on 'b'
        XCTAssertEqual(editor.cursorColumnForTesting, 1)
        press("x")
        XCTAssertEqual(currentText, "**ac**")
        XCTAssertEqual(editor.cursorColumnForTesting, 1)

        press("j") // move to "a😀b"
        press("0")
        press("l") // cursor on the emoji (surrogate pair)
        press("x")
        XCTAssertEqual(currentText, "ab")
        XCTAssertEqual(editor.cursorColumnForTesting, 1)
    }

    func testXDeletesCharacterInsideCodeBlockAndUndoRestoresIt() {
        loadMarkdown("""
        - code
          ```rust
          let x = 1;
          ```
        - next
        """)
        press("j")
        let codeID = editor.currentID!
        XCTAssertEqual(editor.codeCursorColumnForTesting, 0)
        press("l")
        press("x")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "lt x = 1;")
        XCTAssertEqual(editor.codeCursorColumnForTesting, 1)
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let x = 1;")
    }

    func testZZCentersCurrentRowAndZTZBScrollToEdges() {
        let lines = (1...80).map { "- node \($0)" }.joined(separator: "\n") + "\n"
        loadMarkdown(lines)
        for _ in 0..<40 { press("j") }
        let id = editor.currentID!
        let row = editor.rowFrameForTesting(id)
        let visibleHeight = editor.visibleHeightForTesting
        XCTAssertGreaterThan(visibleHeight, 100)

        press("z"); press("z")
        XCTAssertEqual(row.midY - editor.scrollOffsetForTesting, visibleHeight / 2, accuracy: 2.0)
        XCTAssertEqual(editor.currentID, id)
        XCTAssertNil(editor.zoomNodeID, "zz must not zoom")

        press("z"); press("t")
        XCTAssertEqual(row.minY - editor.scrollOffsetForTesting, 0, accuracy: 2.0)

        press("z"); press("b")
        XCTAssertEqual(row.maxY - editor.scrollOffsetForTesting, visibleHeight, accuracy: 2.0)

        press("z"); press("i")
        XCTAssertEqual(editor.zoomNodeID, id)
    }

    func testZTScrollsLastRowToTopEvenWhenContentIsShort() {
        loadMarkdown("- one\n- two\n- three\n")
        press("G") // last node
        let id = editor.currentID!
        let row = editor.rowFrameForTesting(id)
        XCTAssertGreaterThan(editor.visibleHeightForTesting, 100)
        XCTAssertGreaterThan(row.minY, 0)

        press("z"); press("t")
        XCTAssertEqual(editor.scrollOffsetForTesting, row.minY, accuracy: 2.0,
                       "the last row should reach the top; blank space below is scrollable")
        XCTAssertEqual(editor.currentID, id)
        XCTAssertNil(editor.zoomNodeID)

        // Scrolling back to the top still works and shows the first node.
        press("g"); press("g")
        XCTAssertEqual(editor.scrollOffsetForTesting, 0, accuracy: 2.0)
        XCTAssertEqual(currentText, "one")
    }

    func testTextObjectsWordOperationsOnBullet() {
        loadMarkdown("- alpha beta gamma\n")
        press("d"); press("i"); press("w")
        XCTAssertEqual(currentText, " beta gamma")
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(currentText, "alpha beta gamma")

        // `daw` also removes the trailing whitespace.
        press("d"); press("a"); press("w")
        XCTAssertEqual(currentText, "beta gamma")
        press("u")
        XCTAssertEqual(currentText, "alpha beta gamma")

        // `ciw` deletes the word and enters INSERT at the deletion point.
        press("w")
        press("c"); press("i"); press("w")
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(currentText, "alpha  gamma")
        type("BETA")
        pressEscape()
        XCTAssertEqual(currentText, "alpha BETA gamma")

        // `yiw` copies the word under the cursor to the clipboard.
        press("0")
        press("w")
        press("y"); press("i"); press("w")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "BETA")

        // `caw` replaces the word together with its trailing space.
        loadMarkdown("- one two three\n")
        press("w")
        press("c"); press("a"); press("w")
        XCTAssertEqual(currentText, "one three")
        type("2 ")
        pressEscape()
        XCTAssertEqual(currentText, "one 2 three")
    }

    func testTextObjectsQuotesAndBrackets() {
        loadMarkdown("- say \"hello world\" now\n- call(a, (b + c), d)\n")
        press("0")
        for _ in 0..<4 { press("l") }
        press("d"); press("i"); press("\"")
        XCTAssertEqual(currentText, "say \"\" now")
        press("u")
        XCTAssertEqual(currentText, "say \"hello world\" now")

        press("0")
        for _ in 0..<4 { press("l") }
        press("d"); press("a"); press("\"")
        XCTAssertEqual(currentText, "say  now")
        press("u")
        XCTAssertEqual(currentText, "say \"hello world\" now")

        press("j")
        press("0")
        for _ in 0..<5 { press("l") }
        press("d"); press("i"); press("(")
        XCTAssertEqual(currentText, "call()")
        press("u")
        XCTAssertEqual(currentText, "call(a, (b + c), d)")

        press("0")
        for _ in 0..<9 { press("l") }
        press("d"); press("i"); press("(")
        XCTAssertEqual(currentText, "call(a, (), d)")
    }

    func testTextObjectsAndReplaceInCodeBlock() {
        loadMarkdown("""
        - code
          ```rust
          let value = "hello world";
          ```
        - next
        """)
        press("j")
        let codeID = editor.currentID!
        press("d"); press("i"); press("w")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, " value = \"hello world\";")
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = \"hello world\";")

        // `r` replaces the character under the cursor and stays in NORMAL.
        press("r"); press("L")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "Let value = \"hello world\";")
        XCTAssertEqual(editor.mode, .normal)
        press("u")
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let value = \"hello world\";")

        // `ciw` inside a code block enters INSERT on the changed content.
        press("w")
        press("c"); press("i"); press("w")
        XCTAssertEqual(editor.mode, .insert)
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let  = \"hello world\";")
        typeCode("x")
        pressEscape()
        XCTAssertEqual(session.document.node(id: codeID)?.codeBlock?.content, "let x = \"hello world\";")
    }

    func testRReplacesCharacterUnderCursorInBullet() {
        loadMarkdown("- abc\n- a😀b\n")
        press("r"); press("X")
        XCTAssertEqual(currentText, "Xbc")
        XCTAssertEqual(editor.cursorColumnForTesting, 0)
        press("u")
        XCTAssertEqual(currentText, "abc")

        press("j")
        press("0")
        press("l") // emoji
        press("r"); press("Z")
        XCTAssertEqual(currentText, "aZb")
        XCTAssertEqual(editor.mode, .normal)
    }

    func testFontSizeChangeRelayoutsRowsWithoutChangingDocument() {
        loadMarkdown("""
        - 大きい文字
          ```rust
          fn main() {
              println!("hi");
          }
          ```
          | A | B |
          | --- | --- |
          | 1 | 2 |
        - 次
        """)
        let docBefore = MarkdownDocument.serialize(session.document)
        let bulletID = session.document.nodes[0].id
        let codeID = session.document.nodes[0].children[0].id
        let tableID = session.document.nodes[0].children[1].id
        let bulletHeight = editor.rowHeightForTesting(bulletID)
        let codeHeight = editor.rowHeightForTesting(codeID)
        let tableHeight = editor.rowHeightForTesting(tableID)
        defer {
            Theme.resetBodyFontSize()
            editor.fontSizeDidChange()
        }

        Theme.setBodyFontSize(30)
        editor.fontSizeDidChange()

        XCTAssertEqual(editor.currentID, bulletID)
        XCTAssertEqual(MarkdownDocument.serialize(session.document), docBefore, "changing the font size must not touch the document")
        XCTAssertEqual(editor.rowHeightForTesting(bulletID), 8 + Theme.bodyLineHeight, accuracy: 0.5)
        XCTAssertGreaterThan(editor.rowHeightForTesting(bulletID), bulletHeight + 10)
        XCTAssertGreaterThan(editor.rowHeightForTesting(codeID), codeHeight + 10)
        XCTAssertGreaterThan(editor.rowHeightForTesting(tableID), tableHeight + 10)
        let codeRow = editor.codeRowForTesting(codeID)
        let font = codeRow?.codeTextViewForTesting.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.pointSize ?? 0, Theme.codeFont.pointSize, accuracy: 0.01)
        XCTAssertGreaterThan(font?.pointSize ?? 0, 20)
    }

    func testLongTextRowHeightIsMeasured() {
        let docURL = session.url
        let longText = String(repeating: "長いテキスト ", count: 40)
        try! "- \(longText)\n- 次\n".write(to: docURL, atomically: true, encoding: .utf8)
        session.reloadFromDisk()
        editor.reloadFromSession()
        editor.layoutSubtreeIfNeeded()
        let height = editor.rowHeightForTesting(session.document.nodes[0].id)
        XCTAssertGreaterThan(height, 60, "wrapped text should make the row taller than one line")
        XCTAssertEqual(editor.rowHeightForTesting(session.document.nodes[1].id), 30, accuracy: 6)
    }
}

private extension OutlineEditorView {
    var visibleNodeCountForTesting: Int {
        session.document.visibleNodes(under: zoomNodeID).count
    }
}
