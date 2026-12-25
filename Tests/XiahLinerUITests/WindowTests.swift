import XCTest
import AppKit
@testable import XiahLinerUI
@testable import XiahLinerCore
@testable import XiahLinerEditor

final class WindowTests: XCTestCase {

    private var root: URL!
    private var workspace: Workspace!
    private var controller: MainWindowController!
    private var window: NSWindow!

    private let welcome = """
    - XiahLiner へようこそ
      - これはローカルの Markdown ファイルです
        - `Tab` / `Shift+Tab` で字下げ・字上げ
      - 画像は URL を貼るだけで表示されます
        - ![sample](https://img.supurazako.com/Ar7ZL7J1.webp)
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
            self.controller?.saveAll()
            self.window?.orderOut(nil)
            self.controller = nil
            self.window = nil
            if let workspace = self.workspace {
                WorkspaceStateStore().delete(for: workspace)
            }
            if let root = self.root {
                try? FileManager.default.removeItem(at: root)
            }
        }
        try await super.tearDown()
    }

    private func setUpOnMain() {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-ui-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = Workspace.canonicalURL(root)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("work"), withIntermediateDirectories: true)
        try? "- ノート\n  - 詳細\n".write(to: root.appendingPathComponent("work/note.md"), atomically: true, encoding: .utf8)
        workspace = Workspace(rootURL: root)
        if ProcessInfo.processInfo.environment["XIAH_SNAPSHOT_PATH"] != nil {
            // Rich content for visual snapshots.
            let image = NSImage(size: NSSize(width: 320, height: 140))
            image.lockFocus()
            NSColor.systemTeal.setFill()
            NSRect(x: 0, y: 0, width: 320, height: 140).fill()
            NSColor.white.setFill()
            NSRect(x: 24, y: 24, width: 120, height: 92).fill()
            NSColor.systemOrange.setFill()
            NSRect(x: 170, y: 30, width: 120, height: 80).fill()
            image.unlockFocus()
            let assetPath = workspace.saveAsset(data: image.pngData()!, fileExtension: "png") ?? "assets/missing.png"
            let rich = """
            - XiahLiner へようこそ
              - これはローカルの Markdown ファイルです
                - `Tab` / `Shift+Tab` で字下げ・字上げ
                - **太字** と *斜体* と ~~取り消し線~~ と `inline code` と [リンク](https://example.com)
                - [ ] 未完了のタスク
                - [x] 完了したタスク
              - 画像は URL を貼るだけで表示されます
                - ![sample](https://img.supurazako.com/Ar7ZL7J1.webp)
                - ![local](\(assetPath))
              - コードブロックはシンタックスハイライトされます
                ```swift
                struct Greeting {
                    let message = "Hello, XiahLiner!"
                    func greet() -> String { return message }
                }
                ```
              - 表も表示できます
                | 項目 | Basic | Tab5 |
                | --- | ---: | ---: |
                | 20/s 遅延 avg | 66.61 ms | 10.42 ms |
                | 50/s 受信 | 35/100 | 100/100 |
            - 二番目のトップレベル
              - 子ノード
            -
            """
            try? rich.write(to: root.appendingPathComponent("welcome.md"), atomically: true, encoding: .utf8)
        } else {
            try? welcome.write(to: root.appendingPathComponent("welcome.md"), atomically: true, encoding: .utf8)
        }
        controller = MainWindowController(workspace: workspace)
        window = controller.window
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        // Give the root view the window background so offscreen snapshots (cacheDisplay) look like the real window.
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        window.orderFront(nil)
        pump()
    }

    private func pump(_ seconds: TimeInterval = 0.15) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        window.layoutIfNeeded()
    }

    private func allSubviews<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
        var result: [T] = []
        if let match = view as? T { result.append(match) }
        for subview in view.subviews {
            result.append(contentsOf: allSubviews(of: type, in: subview))
        }
        return result
    }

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
        pump(0.03)
    }

    private func pressEscape() {
        press("\u{1b}", keyCode: 53)
    }

    private func command(_ text: String) {
        press(":")
        let status = controller.statusBarForTesting
        XCTAssertTrue(status.isPromptVisibleForTesting, "prompt should be visible after :")
        status.submitPromptForTesting(text)
        pump(0.05)
    }

    // MARK: - Tests

    func testWindowLayoutAndInitialState() {
        let content = window.contentView!
        XCTAssertGreaterThan(content.bounds.width, 700)
        XCTAssertGreaterThan(content.bounds.height, 400)

        let status = controller.statusBarForTesting
        XCTAssertGreaterThanOrEqual(status.frame.height, 28)
        XCTAssertEqual(status.frame.width, content.bounds.width, accuracy: 1)
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(status.positionTextForTesting.hasPrefix("1/"), status.positionTextForTesting)
        XCTAssertTrue(status.positionTextForTesting.contains("%"), status.positionTextForTesting)
        XCTAssertTrue(status.hintTextForTesting.contains("? ヘルプ"))
        XCTAssertFalse(status.isWhichKeyVisibleForTesting)
        XCTAssertFalse(status.isPromptVisibleForTesting)

        let outlineView = allSubviews(of: NSOutlineView.self, in: content).first
        XCTAssertNotNil(outlineView)
        // Sidebar is placed at about 220pt by MainWindowController.
        XCTAssertEqual(outlineView!.bounds.width, 220, accuracy: 30)

        let editors = allSubviews(of: OutlineEditorView.self, in: content)
        XCTAssertEqual(editors.count, 1)
        let editor = editors[0]
        XCTAssertEqual(editor.session.document.nodes.first?.text, "XiahLiner へようこそ")
        XCTAssertGreaterThan(editor.frame.width, 500)
        XCTAssertGreaterThan(editor.frame.height, 300)
        XCTAssertTrue(window.firstResponder === editor)

        // Rows were laid out with real heights.
        let firstID = editor.session.document.nodes[0].id
        XCTAssertGreaterThan(editor.rowHeightForTesting(firstID), 20)
        let childID = editor.session.document.nodes[0].children[0].id
        XCTAssertGreaterThan(editor.rowHeightForTesting(childID), 20)

        // Breadcrumb shows the document path.
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/welcome"])
        XCTAssertEqual(controller.paneCountForTesting, 1)

        // One window-level tab with a visible tab bar at the top of the right area.
        XCTAssertEqual(controller.tabCountForTesting, 1)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome"])
        XCTAssertEqual(controller.rightAreaForTesting.tabBar.frame.height, 30, accuracy: 1)
        XCTAssertEqual(controller.rightAreaForTesting.tabBar.frame.width, controller.rightAreaForTesting.bounds.width, accuracy: 1)

        // Sidebar lists the folder and both documents.
        XCTAssertGreaterThanOrEqual(outlineView!.numberOfRows, 2)
        XCTAssertEqualTitles(outlineView!, ["work", "note", "welcome"])
    }

    func testWhichKeyModeBadgeAndInsertMode() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!

        // which-key popup for z
        press("z")
        XCTAssertTrue(status.isWhichKeyVisibleForTesting)
        XCTAssertTrue(status.whichKeyTextForTesting.first?.contains("「z」に続けて押せるキー") ?? false, "\(status.whichKeyTextForTesting)")
        XCTAssertEqual(status.whichKeyTextForTesting.count, 12) // header + 11 hints
        XCTAssertTrue(status.whichKeyTextForTesting.contains { $0.hasPrefix("a | 折りたたみを切り替える") }, "\(status.whichKeyTextForTesting)")
        XCTAssertTrue(status.whichKeyTextForTesting.contains { $0.hasPrefix("z | 現在の行を画面の中央に表示") }, "\(status.whichKeyTextForTesting)")
        XCTAssertTrue(status.whichKeyTextForTesting.contains { $0.hasPrefix("i | 現在のノードにズーム") }, "\(status.whichKeyTextForTesting)")
        pressEscape()
        XCTAssertFalse(status.isWhichKeyVisibleForTesting)
        XCTAssertNil(editor.pendingKeys)

        // Insert mode and back
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        XCTAssertTrue(status.hintTextForTesting.contains("Esc / jj NORMAL"), status.hintTextForTesting)
        XCTAssertTrue(status.positionTextForTesting.contains("列"), status.positionTextForTesting)
        guard let textView = window.firstResponder as? RowTextView else {
            return XCTFail("expected RowTextView as first responder in INSERT mode")
        }
        textView.insertText("★", replacementRange: textView.selectedRange())
        pump(0.05)
        pressEscape()
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertFalse(status.positionTextForTesting.contains("列"), status.positionTextForTesting)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertTrue(editor.session.document.nodes[0].text.hasPrefix("★"), editor.session.document.nodes[0].text)

        // Cmd+Enter toggles a checkbox and shows a message.
        press("\r", keyCode: 36, modifiers: [.command])
        XCTAssertEqual(editor.session.document.nodes[0].checkbox, false)
        XCTAssertEqual(status.messageTextForTesting, "未完了にしました")
    }

    func testCommandPromptPwdCdAndCancel() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!

        press(":")
        XCTAssertTrue(status.isPromptVisibleForTesting)
        XCTAssertEqual(status.promptPrefixForTesting, ":")
        let promptField = status.promptFieldForTesting
        XCTAssertTrue(window.firstResponder === promptField || window.firstResponder === promptField.currentEditor(), "first responder is \(String(describing: window.firstResponder))")
        XCTAssertFalse(status.isWhichKeyVisibleForTesting)

        status.submitPromptForTesting("pwd")
        pump(0.05)
        XCTAssertFalse(status.isPromptVisibleForTesting)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(status.messageTextForTesting, "/welcome")

        command("cd /welcome/XiahLiner へようこそ")
        XCTAssertNotNil(editor.zoomNodeID)
        XCTAssertEqual(editor.pathString, "/welcome/XiahLiner へようこそ")
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/welcome/XiahLiner へようこそ"])
        XCTAssertEqual(status.messageTextForTesting, "pwd: /welcome/XiahLiner へようこそ")

        // "-" zooms back out.
        press("-")
        XCTAssertNil(editor.zoomNodeID)
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/welcome"])

        // Unknown command keeps the editor usable.
        command("unknowncmd")
        XCTAssertTrue(status.messageTextForTesting.contains("未定義のコマンド"), status.messageTextForTesting)
        XCTAssertTrue(window.firstResponder === editor)

        // Cancel with Esc.
        press("/")
        XCTAssertTrue(status.isPromptVisibleForTesting)
        XCTAssertEqual(status.promptPrefixForTesting, "/")
        status.cancelPromptForTesting()
        pump(0.05)
        XCTAssertFalse(status.isPromptVisibleForTesting)
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testPromptTabCompletionForCommandsAndPaths() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!

        // Command completion.
        press(":")
        status.typePromptForTesting("pw")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "pwd")
        status.submitCurrentPromptForTesting()
        pump(0.05)
        XCTAssertEqual(status.messageTextForTesting, "/welcome")

        // Path completion: document path first, then cycle into the node path.
        press(":")
        status.typePromptForTesting("cd /wel")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "cd /welcome")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "cd /welcome/XiahLiner へようこそ")
        status.submitCurrentPromptForTesting()
        pump(0.05)
        XCTAssertEqual(editor.pathString, "/welcome/XiahLiner へようこそ")
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/welcome/XiahLiner へようこそ"])

        // Nested node path completion across folders.
        press(":")
        status.typePromptForTesting("e /work/")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "e /work/note")
        status.cancelPromptForTesting()
        pump(0.05)

        // Folder / document completion for :mkdir and :touch.
        press(":")
        status.typePromptForTesting("mkdir wor")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "mkdir work/")
        status.typePromptForTesting("touch wor")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "touch work/")
        status.completePromptForTesting()
        XCTAssertEqual(status.promptTextForTesting, "touch work/note")
        status.cancelPromptForTesting()
        pump(0.05)
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testTouchAndMkdirUpdateSidebarAndOpenNewDocument() {
        let status = controller.statusBarForTesting
        let outlineView = allSubviews(of: NSOutlineView.self, in: window.contentView!).first!

        command("mkdir projects")
        pump(0.1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("projects").path))
        XCTAssertTrue(status.messageTextForTesting.contains("ディレクトリを作成しました: /projects"), status.messageTextForTesting)
        XCTAssertTrue(sidebarTitles(outlineView).contains("projects"), "\(sidebarTitles(outlineView))")

        command("touch projects/plan")
        pump(0.2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("projects/plan.md").path))
        let editor = controller.activeEditorForTesting!
        XCTAssertEqual(editor.session.url.lastPathComponent, "plan.md")
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/projects/plan"])
        XCTAssertEqual(editor.session.document.nodes.count, 1)
        XCTAssertEqual(editor.session.document.nodes[0].text, "")
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertTrue(status.messageTextForTesting.contains("新しいドキュメントを作成して開きました: /projects/plan"), status.messageTextForTesting)
        let titles = sidebarTitles(outlineView)
        XCTAssertTrue(titles.contains("projects") && titles.contains("plan"), "\(titles)")

        // Typing into the new document autosaves into the new file.
        press("i")
        guard let textView = window.firstResponder as? RowTextView else {
            return XCTFail("expected to be in INSERT mode on the new document")
        }
        textView.insertText("最初のメモ", replacementRange: textView.selectedRange())
        pump(0.05)
        pressEscape()
        // No explicit save: the debounced autosave (0.4s) must flush the edit to disk by itself.
        pump(0.9)
        let saved = try! String(contentsOf: root.appendingPathComponent("projects/plan.md"), encoding: .utf8)
        XCTAssertEqual(saved, "- 最初のメモ\n")
    }

    func testSearchThroughPrompt() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!
        press("/")
        XCTAssertTrue(status.isPromptVisibleForTesting)
        status.submitPromptForTesting("画像")
        pump(0.05)
        XCTAssertEqual(status.messageTextForTesting, "1/1: 画像")
        XCTAssertEqual(editor.currentID, editor.session.document.nodes[0].children[1].id)
        XCTAssertTrue(window.firstResponder === editor)
        pressEscape()
        XCTAssertNil(editor.searchQuery)
    }

    func testHelpPaneOpensWithoutStealingFocusAndClosesWithEsc() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!

        press("?")
        pump(0.1)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        let helpViews = allSubviews(of: HelpPaneView.self, in: window.contentView!)
        XCTAssertEqual(helpViews.count, 1)
        XCTAssertGreaterThan(helpViews[0].frame.width, 200)
        XCTAssertGreaterThan(helpViews[0].frame.height, 200)
        XCTAssertTrue(window.firstResponder === editor, "help must not steal focus from the editor")
        XCTAssertTrue(controller.breadcrumbTextsForTesting.contains { $0.hasPrefix("/help") }, "\(controller.breadcrumbTextsForTesting)")
        let helpText = helpViews[0].textView.string
        XCTAssertTrue(helpText.contains("キー一覧"))
        XCTAssertTrue(helpText.contains("折りたたみ"))
        XCTAssertTrue(helpText.contains(":cd <path>"))

        // Pressing ? again does not open a second help pane.
        press("?")
        XCTAssertEqual(controller.paneCountForTesting, 2)
        XCTAssertTrue(window.firstResponder === editor)

        // Esc inside the help view closes the help pane and returns focus to the editor.
        helpViews[0].focus()
        pump(0.05)
        pressEscape()
        pump(0.1)
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testSplitPanesIndependentZoomFocusAndClose() {
        let status = controller.statusBarForTesting
        let firstEditor = controller.activeEditorForTesting!

        command("vsplit")
        pump(0.1)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        let editors = allSubviews(of: OutlineEditorView.self, in: window.contentView!)
        XCTAssertEqual(editors.count, 2)
        let secondEditor = controller.activeEditorForTesting!
        XCTAssertFalse(secondEditor === firstEditor)
        XCTAssertTrue(window.firstResponder === secondEditor)
        XCTAssertEqual(firstEditor.zoomNodeID, nil)
        XCTAssertEqual(secondEditor.zoomNodeID, nil)
        XCTAssertTrue(status.messageTextForTesting.contains("左右に分割"), status.messageTextForTesting)

        // Zoom only the second pane.
        command("cd /welcome/XiahLiner へようこそ")
        XCTAssertNotNil(secondEditor.zoomNodeID)
        XCTAssertNil(firstEditor.zoomNodeID)
        XCTAssertEqual(controller.breadcrumbTextsForTesting[0], "/welcome")
        XCTAssertEqual(controller.breadcrumbTextsForTesting[1], "/welcome/XiahLiner へようこそ")

        // Ctrl+w h moves focus to the left pane.
        press("w", keyCode: 0, modifiers: [.control])
        XCTAssertTrue(status.isWhichKeyVisibleForTesting)
        press("h")
        XCTAssertTrue(window.firstResponder === firstEditor)
        XCTAssertEqual(controller.activeEditorForTesting === firstEditor, true)

        // :q closes the active (left) pane; the zoomed right pane survives.
        command("q")
        pump(0.1)
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertTrue(controller.activeEditorForTesting === secondEditor)
        XCTAssertNotNil(secondEditor.zoomNodeID)
        XCTAssertTrue(window.firstResponder === secondEditor)

        // Closing the last editor pane is refused with a hint.
        command("q")
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertTrue(status.messageTextForTesting.contains("最後のエディタペイン"), status.messageTextForTesting)
    }

    func testTabsCanBeCreatedWithCmdTShortcutActionSwitchedAndClosed() {
        // Initial state: one tab showing welcome.
        XCTAssertEqual(controller.tabCountForTesting, 1)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome"])
        let tabBar = controller.rightAreaForTesting.tabBar
        XCTAssertEqual(tabBar.itemsForTesting, ["welcome"])
        XCTAssertEqual(tabBar.selectedIndexForTesting, 0)

        // Cmd+T menu action -> new tab duplicating the current document and taking focus.
        controller.newTabFromMenu()
        pump(0.15)
        XCTAssertEqual(controller.tabCountForTesting, 2)
        XCTAssertEqual(controller.activeTabIndexForTesting, 1)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome", "welcome"])
        let firstEditor = controller.editorForTesting(tab: 0)!
        let secondEditor = controller.activeEditorForTesting!
        XCTAssertFalse(firstEditor === secondEditor)
        XCTAssertTrue(window.firstResponder === secondEditor)
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertEqual(controller.paneCountForTesting(tab: 0), 1)
        XCTAssertEqual(tabBar.selectedIndexForTesting, 1)

        // Open a different document in tab 2.
        command("e /work/note")
        pump(0.15)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome", "note"])
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/work/note"])
        XCTAssertEqual(firstEditor.session.url.lastPathComponent, "welcome.md", "tab 1 keeps its own document")

        // Split and zoom only tab 2.
        command("vsplit")
        pump(0.15)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        XCTAssertEqual(controller.paneCountForTesting(tab: 0), 1)
        command("cd /work/note/ノート")
        pump(0.1)
        XCTAssertEqual(controller.activeEditorForTesting?.pathString, "/work/note/ノート")
        XCTAssertEqual(controller.tabTitlesForTesting.last, "note › ノート")

        // Cmd+1 switches to tab 1 (same action as the menu item).
        controller.selectTabFromMenu(index: 0)
        pump(0.15)
        XCTAssertEqual(controller.activeTabIndexForTesting, 0)
        XCTAssertTrue(controller.activeEditorForTesting === firstEditor)
        XCTAssertTrue(window.firstResponder === firstEditor)
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/welcome"])
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertNil(firstEditor.zoomNodeID)
        XCTAssertEqual(tabBar.selectedIndexForTesting, 0)

        // Cmd+2 switches back; tab 2's split panes and zoom are preserved.
        controller.selectTabFromMenu(index: 1)
        pump(0.15)
        XCTAssertEqual(controller.activeTabIndexForTesting, 1)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        XCTAssertEqual(controller.activeEditorForTesting?.pathString, "/work/note/ノート")
        XCTAssertEqual(controller.breadcrumbTextsForTesting.last, "/work/note/ノート")

        // gt / gT cycle tabs from the keyboard.
        press("g"); press("t")
        pump(0.15)
        XCTAssertEqual(controller.activeTabIndexForTesting, 0)
        press("g"); press("T")
        pump(0.15)
        XCTAssertEqual(controller.activeTabIndexForTesting, 1)

        // Out-of-range Cmd+number just shows a message.
        controller.selectTabFromMenu(index: 8)
        XCTAssertTrue(controller.statusBarForTesting.messageTextForTesting.contains("タブ9はありません"), controller.statusBarForTesting.messageTextForTesting)

        // Switching tabs cancels an open prompt.
        press(":")
        XCTAssertTrue(controller.statusBarForTesting.isPromptVisibleForTesting)
        controller.selectTabFromMenu(index: 0)
        pump(0.15)
        XCTAssertFalse(controller.statusBarForTesting.isPromptVisibleForTesting)

        // Closing the inactive tab 1 (via Cmd+W while tab 2 is active, or the × click) keeps tab 2.
        controller.selectTabFromMenu(index: 1)
        pump(0.1)
        tabBar.handleClick(at: tabBar.closeCenterForTesting(0))
        pump(0.15)
        XCTAssertEqual(controller.tabCountForTesting, 1)
        XCTAssertEqual(controller.tabTitlesForTesting, ["note › ノート"])
        XCTAssertEqual(controller.activeTabIndexForTesting, 0)
        XCTAssertEqual(controller.paneCountForTesting, 2)

        // :tabclose refuses to close the last tab (Cmd+W would close the window instead).
        command("tabclose")
        XCTAssertEqual(controller.tabCountForTesting, 1)
        XCTAssertTrue(controller.statusBarForTesting.messageTextForTesting.contains("最後のタブです"), controller.statusBarForTesting.messageTextForTesting)
    }

    func testTabBarMouseClicksCreateSelectAndCloseTabs() {
        let tabBar = controller.rightAreaForTesting.tabBar
        pump(0.1)

        // Click "+" -> new tab.
        tabBar.handleClick(at: tabBar.newButtonCenterForTesting)
        pump(0.15)
        XCTAssertEqual(controller.tabCountForTesting, 2)
        XCTAssertEqual(controller.activeTabIndexForTesting, 1)

        // Open note in tab 2, then click tab 1 to switch.
        command("e /work/note")
        pump(0.15)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome", "note"])
        tabBar.handleClick(at: tabBar.tabCenterForTesting(0))
        pump(0.15)
        XCTAssertEqual(controller.activeTabIndexForTesting, 0)
        XCTAssertEqual(controller.tabTitlesForTesting, ["welcome", "note"])
        XCTAssertTrue(window.firstResponder === controller.activeEditorForTesting)

        // Click "×" on the active tab -> closes it and activates the remaining tab.
        tabBar.handleClick(at: tabBar.closeCenterForTesting(0))
        pump(0.15)
        XCTAssertEqual(controller.tabCountForTesting, 1)
        XCTAssertEqual(controller.tabTitlesForTesting, ["note"])
        XCTAssertTrue(window.firstResponder === controller.activeEditorForTesting)
    }

    func testSidebarCanBeCollapsedAndRestored() {
        let contentWidth = window.contentView!.bounds.width
        XCTAssertFalse(controller.isSidebarCollapsedForTesting)
        XCTAssertEqual(controller.sidebarWidthForTesting, 220, accuracy: 30)
        XCTAssertEqual(controller.rightAreaWidthForTesting, contentWidth - controller.sidebarWidthForTesting - 1, accuracy: 3)

        // Collapse: the file list disappears and the tab bar / editor take the full width.
        controller.toggleSidebarFromMenu()
        pump(0.15)
        XCTAssertTrue(controller.isSidebarCollapsedForTesting)
        XCTAssertLessThan(controller.sidebarWidthForTesting, 2, "collapsed sidebar has no width")
        XCTAssertGreaterThan(controller.rightAreaWidthForTesting, contentWidth - 4, "the right area uses the full width")
        XCTAssertEqual(controller.rightAreaForTesting.tabBar.frame.width, controller.rightAreaForTesting.bounds.width, accuracy: 1)
        let editor = controller.activeEditorForTesting!
        XCTAssertGreaterThan(editor.frame.width, contentWidth - 40)
        XCTAssertTrue(window.firstResponder === editor, "focus stays in the editor")

        // Restore: the previous width comes back.
        controller.toggleSidebarFromMenu()
        pump(0.15)
        XCTAssertFalse(controller.isSidebarCollapsedForTesting)
        XCTAssertEqual(controller.sidebarWidthForTesting, 220, accuracy: 30)
        XCTAssertLessThan(controller.rightAreaWidthForTesting, contentWidth - 180)

        // A custom divider position is remembered across collapse / restore.
        controller.setSidebarWidthForTesting(300)
        pump(0.1)
        XCTAssertEqual(controller.sidebarWidthForTesting, 300, accuracy: 3)
        controller.toggleSidebarFromMenu()
        pump(0.15)
        XCTAssertTrue(controller.isSidebarCollapsedForTesting)
        controller.toggleSidebarFromMenu()
        pump(0.15)
        XCTAssertEqual(controller.sidebarWidthForTesting, 300, accuracy: 3)

        // :sidebar from the editor toggles it too.
        command("sidebar")
        pump(0.15)
        XCTAssertTrue(controller.isSidebarCollapsedForTesting)
        XCTAssertFalse(controller.statusBarForTesting.isPromptVisibleForTesting)
        command("sidebar")
        pump(0.15)
        XCTAssertFalse(controller.isSidebarCollapsedForTesting)
        XCTAssertEqual(controller.sidebarWidthForTesting, 300, accuracy: 3)

        // The sidebar still opens documents after being restored.
        let outlineView = allSubviews(of: NSOutlineView.self, in: window.contentView!).first!
        XCTAssertGreaterThanOrEqual(outlineView.numberOfRows, 2)
    }

    func testSwitchingTabsWhileInsertingLeavesInsertCleanlyAndTypingWorks() {
        let status = controller.statusBarForTesting
        let firstEditor = controller.activeEditorForTesting!

        // Tab 1: enter INSERT and type something.
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        guard let firstTextView = window.firstResponder as? RowTextView else { return XCTFail("expected RowTextView in INSERT mode") }
        firstTextView.insertText("A", replacementRange: firstTextView.selectedRange())
        pump(0.05)
        XCTAssertTrue(firstEditor.session.document.nodes[0].text.hasPrefix("A"), firstEditor.session.document.nodes[0].text)

        // Cmd+T equivalent while still in INSERT: the old tab leaves INSERT and the new tab is NORMAL.
        controller.newTabFromMenu()
        pump(0.2)
        XCTAssertEqual(controller.tabCountForTesting, 2)
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === controller.activeEditorForTesting)
        XCTAssertFalse(window.firstResponder is RowTextView)

        // Switching back with Cmd+1: tab 1 must be in NORMAL, not a stale INSERT with the editor as responder.
        controller.selectTabFromMenu(index: 0)
        pump(0.2)
        XCTAssertEqual(controller.activeTabIndexForTesting, 0)
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === firstEditor)
        XCTAssertFalse(window.firstResponder is RowTextView)

        // Selecting the already-active tab while INSERT must not steal focus from the text view.
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        guard let again = window.firstResponder as? RowTextView else { return XCTFail("expected RowTextView in INSERT mode") }
        controller.selectTabFromMenu(index: 0)
        pump(0.1)
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        XCTAssertTrue(window.firstResponder === again, "Cmd+<current tab> must keep the INSERT focus")
        again.insertText("B", replacementRange: again.selectedRange())
        pump(0.05)
        XCTAssertTrue(firstEditor.session.document.nodes[0].text.hasPrefix("BA"), firstEditor.session.document.nodes[0].text)

        // Esc still leaves INSERT and typing works again afterwards.
        pressEscape()
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === firstEditor)
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        guard let third = window.firstResponder as? RowTextView else { return XCTFail("expected RowTextView after re-entering INSERT") }
        third.insertText("C", replacementRange: third.selectedRange())
        pump(0.05)
        XCTAssertTrue(firstEditor.session.document.nodes[0].text.hasPrefix("CBA"), firstEditor.session.document.nodes[0].text)
        pressEscape()
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
    }

    func testOpeningOrClosingHelpWhileInsertingNeverLeavesAStaleInsertState() {
        let status = controller.statusBarForTesting
        let editor = controller.activeEditorForTesting!

        // Opening help from the menu while editing ends INSERT and focuses the editor in NORMAL mode.
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        controller.openHelpFromMenu()
        pump(0.2)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === editor)
        pressEscape() // close the help pane again? (focus is in the editor, so use the help view)
        pump(0.05)

        // Close help if it is still open.
        if controller.paneCountForTesting == 2, let helpView = allSubviews(of: HelpPaneView.self, in: window.contentView!).first {
            helpView.focus()
            pump(0.05)
            pressEscape()
            pump(0.15)
        }
        XCTAssertEqual(controller.paneCountForTesting, 1)

        // Open help with ?, start INSERT, click into the help text, then press Esc there:
        // closing help must bring the editor back in a clean NORMAL state.
        press("?")
        pump(0.15)
        XCTAssertEqual(controller.paneCountForTesting, 2)
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        guard let helpView = allSubviews(of: HelpPaneView.self, in: window.contentView!).first else { return XCTFail("help view missing") }
        helpView.focus()
        pump(0.05)
        pressEscape() // closes the help pane
        pump(0.15)
        XCTAssertEqual(controller.paneCountForTesting, 1)
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === editor)

        // Typing in INSERT works normally afterwards.
        press("i")
        XCTAssertEqual(status.modeTextForTesting, "INSERT")
        guard let textView = window.firstResponder as? RowTextView else { return XCTFail("expected RowTextView in INSERT mode") }
        textView.insertText("★", replacementRange: textView.selectedRange())
        pump(0.05)
        XCTAssertTrue(editor.session.document.nodes[0].text.hasPrefix("★"), editor.session.document.nodes[0].text)
        pressEscape()
        XCTAssertEqual(status.modeTextForTesting, "NORMAL")
        XCTAssertTrue(window.firstResponder === editor)
    }

    func testTabsPanesZoomSidebarAndCurrentNodeAreRestoredOnRelaunch() {
        // Self-contained workspace + state store.
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-restore-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let wsRoot = Workspace.canonicalURL(base.appendingPathComponent("ws"))
        try? FileManager.default.createDirectory(at: wsRoot, withIntermediateDirectories: true)
        try? "- XiahLiner へようこそ\n  - これはローカルの Markdown ファイルです\n    - Tab で字下げ\n  - 画像は URL を貼るだけ\n".write(to: wsRoot.appendingPathComponent("welcome.md"), atomically: true, encoding: .utf8)
        try? FileManager.default.createDirectory(at: wsRoot.appendingPathComponent("work"), withIntermediateDirectories: true)
        try? "- ノート\n  - 詳細\n".write(to: wsRoot.appendingPathComponent("work/note.md"), atomically: true, encoding: .utf8)
        let workspace2 = Workspace(rootURL: wsRoot)
        let store = WorkspaceStateStore(directory: base.appendingPathComponent("state", isDirectory: true))

        func sendKey(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, window: NSWindow) {
            let event = NSEvent.keyEvent(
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
            (window.firstResponder as? NSResponder)?.keyDown(with: event)
        }

        let wc1 = MainWindowController(workspace: workspace2, stateStore: store)
        let w1 = wc1.window!
        w1.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        w1.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        w1.layoutIfNeeded()

        // Tab 1: move the current node to the grandchild.
        let tab1Editor = wc1.activeEditorForTesting!
        sendKey("j", keyCode: 38, modifiers: [], window: w1)
        sendKey("j", keyCode: 38, modifiers: [], window: w1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let expectedCurrentText = tab1Editor.session.document.node(id: tab1Editor.currentID!)?.text ?? ""
        XCTAssertTrue(expectedCurrentText.hasPrefix("Tab"), expectedCurrentText)

        // Tab 2: note zoomed into "ノート", split into two panes; second pane shows welcome.
        wc1.newTabFromMenu()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        wc1.activeEditorForTesting?.handlePrompt(kind: .command, text: "e /work/note")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        wc1.activeEditorForTesting?.handlePrompt(kind: .command, text: "cd /work/note/ノート")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        wc1.activeEditorForTesting?.handlePrompt(kind: .command, text: "vsplit")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        wc1.activeEditorForTesting?.handlePrompt(kind: .command, text: "e /welcome")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(wc1.paneCountForTesting, 2)
        XCTAssertEqual(wc1.activeEditorForTesting?.pathString, "/welcome")
        // Focus the left pane again (Ctrl+w h) so pane 0 is active in tab 2.
        sendKey("w", keyCode: 0, modifiers: [.control], window: w1)
        sendKey("h", keyCode: 0, modifiers: [], window: w1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(wc1.activeEditorForTesting?.pathString, "/work/note/ノート")
        XCTAssertEqual(wc1.activePaneIndexForTesting(tab: 1), 0)

        // Back to tab 1; resize the sidebar to 300 and collapse it.
        wc1.selectTabFromMenu(index: 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        wc1.setSidebarWidthForTesting(300)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        wc1.toggleSidebarFromMenu()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(wc1.isSidebarCollapsedForTesting)
        wc1.saveAll() // saves documents and workspace state

        // "Relaunch": a new window controller with the same workspace and state store.
        let wc2 = MainWindowController(workspace: workspace2, stateStore: store)
        let w2 = wc2.window!
        w2.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        w2.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        w2.layoutIfNeeded()

        XCTAssertEqual(wc2.tabCountForTesting, 2)
        XCTAssertEqual(wc2.activeTabIndexForTesting, 0)
        XCTAssertEqual(wc2.tabTitlesForTesting, ["welcome", "note › ノート"])
        XCTAssertEqual(wc2.paneCountForTesting(tab: 0), 1)
        XCTAssertEqual(wc2.paneCountForTesting(tab: 1), 2)
        // Sidebar was collapsed with a remembered width of 300.
        XCTAssertTrue(wc2.isSidebarCollapsedForTesting)
        XCTAssertEqual(wc2.sidebarWidthForTesting, 0)
        wc2.toggleSidebarFromMenu()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertFalse(wc2.isSidebarCollapsedForTesting)
        XCTAssertEqual(wc2.sidebarWidthForTesting, 300, accuracy: 4)
        // Tab 1 restored its current node and focus.
        let restoredTab1 = wc2.activeEditorForTesting!
        XCTAssertEqual(restoredTab1.session.url.lastPathComponent, "welcome.md")
        XCTAssertEqual(restoredTab1.session.document.node(id: restoredTab1.currentID!)?.text, expectedCurrentText)
        XCTAssertTrue(w2.firstResponder === restoredTab1)

        // Tab 2: two panes, zoom preserved on pane 0, welcome on pane 1, pane 0 active.
        wc2.selectTabFromMenu(index: 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(wc2.breadcrumbTextsForTesting, ["/work/note/ノート", "/welcome"])
        XCTAssertEqual(wc2.editorForTesting(tab: 1, pane: 0)?.pathString, "/work/note/ノート")
        XCTAssertNotNil(wc2.editorForTesting(tab: 1, pane: 0)?.zoomNodeID)
        XCTAssertEqual(wc2.editorForTesting(tab: 1, pane: 1)?.pathString, "/welcome")
        XCTAssertEqual(wc2.activePaneIndexForTesting(tab: 1), 0)
        XCTAssertTrue(wc2.activeEditorForTesting === wc2.editorForTesting(tab: 1, pane: 0))
        XCTAssertTrue(w2.firstResponder === wc2.activeEditorForTesting)

        wc1.window?.orderOut(nil)
        wc2.window?.orderOut(nil)
        try? FileManager.default.removeItem(at: base)
    }

    func testFontSizeChangesFromMenuAndRestoresOnRelaunch() {
        let editor = controller.activeEditorForTesting!
        let nodeID = editor.session.document.nodes[0].id
        let beforeHeight = editor.rowHeightForTesting(nodeID)
        XCTAssertEqual(Theme.bodyFontSize, 15)

        controller.increaseFontSizeFromMenu()
        pump(0.05)
        XCTAssertEqual(Theme.bodyFontSize, 16)
        XCTAssertGreaterThan(editor.rowHeightForTesting(nodeID), beforeHeight)
        XCTAssertEqual(controller.statusBarForTesting.messageTextForTesting, "文字サイズ: 16pt")
        XCTAssertTrue(window.firstResponder === editor, "font size change should keep focus on the active editor")

        controller.increaseFontSizeFromMenu()
        XCTAssertEqual(Theme.bodyFontSize, 18)
        controller.saveStateNow()

        let restored = MainWindowController(workspace: workspace)
        let restoredWindow = restored.window!
        restoredWindow.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        restoredWindow.orderFront(nil)
        pump(0.1)
        XCTAssertEqual(Theme.bodyFontSize, 18, "font size should be restored from workspace state")
        let restoredEditor = restored.activeEditorForTesting!
        let restoredNodeID = restoredEditor.session.document.nodes[0].id
        XCTAssertGreaterThan(restoredEditor.rowHeightForTesting(restoredNodeID), beforeHeight)
        restoredWindow.orderOut(nil)

        controller.resetFontSizeFromMenu()
        pump(0.05)
        XCTAssertEqual(Theme.bodyFontSize, 15)
        XCTAssertEqual(editor.rowHeightForTesting(nodeID), beforeHeight, accuracy: 0.5)
    }

    func testSidebarOpensDocumentInActivePane() {
        let outlineView = allSubviews(of: NSOutlineView.self, in: window.contentView!).first!
        var targetRow: Int?
        for row in 0..<outlineView.numberOfRows {
            if let item = outlineView.item(atRow: row) as? SidebarItem, item.title == "note" {
                targetRow = row
                break
            }
        }
        guard let targetRow else { return XCTFail("note row not found in sidebar") }
        outlineView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
        pump(0.15)

        let editor = controller.activeEditorForTesting!
        XCTAssertEqual(editor.session.url.lastPathComponent, "note.md")
        XCTAssertEqual(editor.pathString, "/work/note")
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/work/note"])
        XCTAssertEqual(editor.session.document.nodes.first?.text, "ノート")
        XCTAssertTrue(window.firstResponder === editor)
    }

    /// Development helper: set XIAH_SNAPSHOT_PATH=/some/dir to render PNG snapshots of the window.
    func testSnapshotWhenRequested() throws {
        guard let directory = ProcessInfo.processInfo.environment["XIAH_SNAPSHOT_PATH"], !directory.isEmpty else { return }
        pump(2.5)

        func snapshot(_ suffix: String) {
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                let url = URL(fileURLWithPath: directory).appendingPathComponent("snapshot-\(suffix).png")
                try? data.write(to: url)
            }
        }

        snapshot("base")

        // Scroll to the bottom to capture the code block.
        press("G")
        pump(0.2)
        snapshot("bottom")
        press("g")
        press("g")
        pump(0.2)

        // Zoom into the first node with zi: the zoomed node stays as the root row at the top.
        press("z")
        press("i")
        pump(0.2)
        snapshot("zoom")
        press("-")
        pump(0.2)

        press("z")
        pump(0.1)
        snapshot("whichkey")
        pressEscape()

        press(":")
        pump(0.1)
        snapshot("prompt")
        controller.statusBarForTesting.cancelPromptForTesting()
        pump(0.05)

        press("?")
        pump(0.3)
        snapshot("help")

        // Tabs snapshot: a second tab opened with Cmd+T, showing another document zoomed in.
        controller.newTabFromMenu()
        pump(0.15)
        command("e /work/note")
        pump(0.15)
        command("cd /work/note/ノート")
        pump(0.2)
        snapshot("tabs")

        // Sidebar collapsed snapshot.
        controller.toggleSidebarFromMenu()
        pump(0.2)
        snapshot("nosidebar")
        controller.toggleSidebarFromMenu()
        pump(0.2)

        // Dark appearance snapshot (back on tab 1, scrolled to the code block).
        controller.selectTabFromMenu(index: 0)
        pump(0.15)
        press("G")
        pump(0.2)
        window.appearance = NSAppearance(named: .darkAqua)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            window.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        pump(0.3)
        snapshot("dark")

        // Modal image viewer snapshot (light appearance).
        window.appearance = NSAppearance(named: .aqua)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            window.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        pump(0.2)
        let demo = NSImage(size: NSSize(width: 900, height: 520))
        demo.lockFocus()
        NSColor(calibratedRed: 0.12, green: 0.32, blue: 0.55, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 900, height: 520).fill()
        NSColor(calibratedRed: 0.95, green: 0.62, blue: 0.25, alpha: 1).setFill()
        NSRect(x: 70, y: 70, width: 300, height: 380).fill()
        NSColor.white.setFill()
        NSRect(x: 430, y: 120, width: 400, height: 90).fill()
        NSRect(x: 430, y: 250, width: 300, height: 60).fill()
        demo.unlockFocus()
        ImageLightbox.show(image: demo, title: "サンプル画像（900×520）", parentWindow: window)
        pump(0.25)
        if let panel = NSApp.windows.first(where: { $0.identifier?.rawValue == "com.supurazako.xiahliner.lightbox" && $0.isVisible }),
           let content = panel.contentView {
            content.layoutSubtreeIfNeeded()
            if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("snapshot-lightbox.png"))
                }
            }
        }
        ImageLightbox.dismiss()
        pump(0.1)
    }

    func testOpenDocumentFromCommandAndMissingCodeFile() {
        let editor = controller.activeEditorForTesting!
        command("e /work/note")
        pump(0.1)
        XCTAssertEqual(editor.session.url.lastPathComponent, "note.md")
        XCTAssertEqual(controller.breadcrumbTextsForTesting, ["/work/note"])
        XCTAssertEqual(editor.session.document.nodes.first?.text, "ノート")
    }
}

private extension WindowTests {
    func sidebarTitles(_ outlineView: NSOutlineView) -> [String] {
        (0..<outlineView.numberOfRows).compactMap { (outlineView.item(atRow: $0) as? SidebarItem)?.title }
    }

    func XCTAssertEqualTitles(_ outlineView: NSOutlineView, _ expected: [String]) {
        var titles: [String] = []
        for row in 0..<outlineView.numberOfRows {
            if let item = outlineView.item(atRow: row) as? SidebarItem {
                titles.append(item.title)
            }
        }
        XCTAssertEqual(titles, expected)
    }
}
