import XCTest
@testable import XiahLinerCore

final class ImageReferenceTests: XCTestCase {

    func testSupurazakoWebPURLIsRecognized() {
        let url = URL(string: "https://img.supurazako.com/Ar7ZL7J1.webp")!
        XCTAssertTrue(ImageReference.isLikelyImageURL(url))
        XCTAssertEqual(ImageReference.imageURL(fromClipboardString: "  https://img.supurazako.com/Ar7ZL7J1.webp\n"), url)
        XCTAssertNil(ImageReference.imageURL(fromClipboardString: "https://example.com/page"))
        XCTAssertNil(ImageReference.imageURL(fromClipboardString: "not a url"))
        XCTAssertNil(ImageReference.imageURL(fromClipboardString: "https://example.com/a.png and more text"))
    }

    func testExtractMarkdownAndHTMLImages() {
        let text = "前 ![図](https://img.supurazako.com/Ar7ZL7J1.webp) 後 <img src=\"https://img.supurazako.com/B.webp\" width=\"320\" alt=\"写真\">"
        let images = ImageReference.extract(from: text)
        XCTAssertEqual(images.count, 2)
        XCTAssertEqual(images[0].source, "https://img.supurazako.com/Ar7ZL7J1.webp")
        XCTAssertEqual(images[0].alt, "図")
        XCTAssertNil(images[0].width)
        XCTAssertFalse(images[0].isHTML)
        XCTAssertEqual(images[1].source, "https://img.supurazako.com/B.webp")
        XCTAssertEqual(images[1].alt, "写真")
        XCTAssertEqual(images[1].width, 320)
        XCTAssertTrue(images[1].isHTML)
        XCTAssertEqual(String(text[images[0].range]), "![図](https://img.supurazako.com/Ar7ZL7J1.webp)")
    }

    func testReplacingWidthRoundTrips() {
        let text = "![alt](https://img.supurazako.com/Ar7ZL7J1.webp)"
        let image = ImageReference.extract(from: text)[0]
        let resized = ImageReference.replacingWidth(of: image, with: 400, in: text)
        XCTAssertEqual(resized, "<img src=\"https://img.supurazako.com/Ar7ZL7J1.webp\" width=\"400\" alt=\"alt\">")
        let resizedImage = ImageReference.extract(from: resized)[0]
        XCTAssertEqual(resizedImage.width, 400)
        let restored = ImageReference.replacingWidth(of: resizedImage, with: nil, in: resized)
        XCTAssertEqual(restored, text)
    }

    func testImageOnlyDetection() {
        XCTAssertTrue(ImageReference.isImageOnly("![a](https://img.supurazako.com/a.webp)"))
        XCTAssertTrue(ImageReference.isImageOnly("  <img src=\"x.png\" width=\"10\"> "))
        XCTAssertFalse(ImageReference.isImageOnly("キャプション ![a](x.png)"))
        XCTAssertFalse(ImageReference.isImageOnly("plain"))
    }
}

final class PathResolverTests: XCTestCase {

    private var root: URL!
    private var workspace: Workspace!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = Workspace.canonicalURL(root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("work"), withIntermediateDirectories: true)
        try """
        - 主張
          - 根拠1
          - 根拠2
        - 結論
        """.write(to: root.appendingPathComponent("work/article.md"), atomically: true, encoding: .utf8)
        try "- メモ\n".write(to: root.appendingPathComponent("memo.md"), atomically: true, encoding: .utf8)
        workspace = Workspace(rootURL: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testDisplayPath() {
        let doc = MarkdownDocument.parse(try! String(contentsOf: root.appendingPathComponent("work/article.md"), encoding: .utf8))
        let id = doc.nodes[0].children[1].id
        XCTAssertEqual(PathResolver.displayPath(documentRelativePath: "work/article", document: doc, nodeID: id), "/work/article/主張/根拠2")
        XCTAssertEqual(PathResolver.displayPath(documentRelativePath: "work/article", document: doc, nodeID: nil), "/work/article")
    }

    func testResolveAbsoluteDocumentAndNode() {
        let docs = workspace.documentRefs()
        XCTAssertEqual(docs.map(\.relativePath), ["memo", "work/article"])
        let docURL = workspace.documentURL(forRelativePath: "work/article")!
        let doc = MarkdownDocument.parse(try! String(contentsOf: docURL, encoding: .utf8))
        let target = PathResolver.resolve("/work/article/主張/根拠1", workspace: workspace, documents: docs, currentDocumentURL: docURL, currentDocument: doc, zoomNodeID: nil)
        XCTAssertEqual(target?.documentURL, docURL)
        XCTAssertEqual(target?.nodeID, doc.nodes[0].children[0].id)
    }

    func testResolveDocumentOnlyAndRoot() {
        let docs = workspace.documentRefs()
        let docURL = workspace.documentURL(forRelativePath: "work/article")!
        let doc = MarkdownDocument.parse(try! String(contentsOf: docURL, encoding: .utf8))
        let docTarget = PathResolver.resolve("/work/article", workspace: workspace, documents: docs, currentDocumentURL: nil, currentDocument: nil, zoomNodeID: nil)
        XCTAssertEqual(docTarget, ResolvedTarget(documentURL: docURL, nodeID: nil))
        let rootTarget = PathResolver.resolve("/", workspace: workspace, documents: docs, currentDocumentURL: docURL, currentDocument: doc, zoomNodeID: doc.nodes[0].children[0].id)
        XCTAssertEqual(rootTarget, ResolvedTarget(documentURL: docURL, nodeID: nil))
    }

    func testResolveRelativeFromZoomScope() {
        let docs = workspace.documentRefs()
        let docURL = root.appendingPathComponent("work/article.md")
        let doc = MarkdownDocument.parse(try! String(contentsOf: docURL, encoding: .utf8))
        let claimID = doc.nodes[0].id
        // From zoom root "主張", "根拠2" resolves inside it.
        let target = PathResolver.resolve("根拠2", workspace: workspace, documents: docs, currentDocumentURL: docURL, currentDocument: doc, zoomNodeID: claimID)
        XCTAssertEqual(target?.nodeID, doc.nodes[0].children[1].id)
        // Unique prefix works too.
        let prefixTarget = PathResolver.resolve("結", workspace: workspace, documents: docs, currentDocumentURL: docURL, currentDocument: doc, zoomNodeID: claimID)
        XCTAssertEqual(prefixTarget?.nodeID, doc.nodes[1].id)
        // Unknown path fails.
        XCTAssertNil(PathResolver.resolve("存在しない", workspace: workspace, documents: docs, currentDocumentURL: docURL, currentDocument: doc, zoomNodeID: claimID))
    }

    func testResolveDocumentByName() {
        let docs = workspace.documentRefs()
        let target = PathResolver.resolve("/article/結論", workspace: workspace, documents: docs, currentDocumentURL: nil, currentDocument: nil, zoomNodeID: nil)
        XCTAssertEqual(target?.documentURL.lastPathComponent, "article.md")
        XCTAssertNotNil(target?.nodeID)
    }
}

final class SearchTests: XCTestCase {

    func testMatchingNodeIDsAreCaseInsensitiveAndSupportJapanese() {
        let doc = OutlineDocument(nodes: [
            Node(text: "Hello **World**", children: [Node(text: "さぶツリー")]),
            Node(text: "world 2"),
            Node(kind: .codeBlock(.init(language: "swift", content: "let world = 1")), text: "")
        ])
        XCTAssertEqual(DocumentSearch.matchingNodeIDs(query: "world", in: doc).count, 3)
        XCTAssertEqual(DocumentSearch.matchingNodeIDs(query: "さぶ", in: doc).map { doc.node(id: $0)?.text }, ["さぶツリー"])
        XCTAssertTrue(DocumentSearch.matchingNodeIDs(query: "   ", in: doc).isEmpty)
    }
}

final class WorkspaceTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-ws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = Workspace.canonicalURL(root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testFolderTreeAndAssets() throws {
        let workspace = Workspace(rootURL: root)
        XCTAssertNotNil(workspace.createDocument(relativePath: "work/article", content: "- 記事\n"))
        XCTAssertNotNil(workspace.createDocument(relativePath: "memo", content: "- メモ\n"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("work/notes"), withIntermediateDirectories: true)
        let tree = workspace.folderTree()
        XCTAssertEqual(tree.documents.map(\.relativePath), ["memo"])
        // Empty folders are listed too (so `:mkdir` results show up in the sidebar).
        XCTAssertEqual(tree.folders.map(\.name), ["empty", "work"])
        XCTAssertTrue(tree.folders[0].folders.isEmpty && tree.folders[0].documents.isEmpty)
        XCTAssertEqual(tree.folders[1].documents.map(\.relativePath), ["work/article"])
        XCTAssertEqual(tree.folders[1].folders.map(\.name), ["notes"])

        let asset = workspace.saveAsset(data: Data([0x89, 0x50]), fileExtension: "png")
        XCTAssertNotNil(asset)
        XCTAssertTrue(asset!.hasPrefix("assets/"))
        XCTAssertTrue(asset!.hasSuffix(".png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(asset!).path))
        // assets/ is hidden from the document tree and from directory completion.
        XCTAssertTrue(workspace.documentRefs().allSatisfy { !$0.relativePath.hasPrefix("assets") })
        XCTAssertEqual(workspace.directoryPaths(), ["empty", "work", "work/notes"])
    }

    func testRelativePathHelper() {
        let base = URL(fileURLWithPath: "/tmp/ws/work")
        let asset = URL(fileURLWithPath: "/tmp/ws/assets/a.png")
        XCTAssertEqual(Workspace.relativePath(from: base, to: asset), "../assets/a.png")
        XCTAssertEqual(Workspace.relativePath(from: URL(fileURLWithPath: "/tmp/ws"), to: asset), "assets/a.png")
    }

    func testDocumentSessionSavesAtomically() throws {
        let url = root.appendingPathComponent("doc.md")
        try "- 最初\n".write(to: url, atomically: true, encoding: .utf8)
        let session = try DocumentSession(url: url, autosaveDelay: 0.05)
        XCTAssertEqual(session.document.nodes.map(\.text), ["最初"])
        session.mutate { doc in
            doc.nodes[0].text = "変更済み"
            doc.nodes.append(Node(text: "追加"))
        }
        session.saveNow()
        let saved = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(saved, "- 変更済み\n- 追加\n")
        XCTAssertEqual(session.lastSavedText, saved)
    }

    /// Development helper: set XIAH_VALIDATE_MARKDOWN=/path/to/moqumoqu.md to verify that a real
    /// workspace document is already in canonical XiahLiner Markdown and that /moqumoqu/クリスマス resolves.
    func testValidateExternalMarkdownWhenRequested() throws {
        guard let path = ProcessInfo.processInfo.environment["XIAH_VALIDATE_MARKDOWN"], !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        let text = try String(contentsOf: url, encoding: .utf8)
        let document = MarkdownDocument.parse(text)
        let serialized = MarkdownDocument.serialize(document)
        XCTAssertEqual(serialized, text, "the file should already be in canonical XiahLiner Markdown")
        XCTAssertEqual(MarkdownDocument.serialize(MarkdownDocument.parse(serialized)), serialized)

        let workspace = Workspace(rootURL: url.deletingLastPathComponent())
        let target = PathResolver.resolve(
            "/moqumoqu/クリスマス",
            workspace: workspace,
            documents: workspace.documentRefs(),
            currentDocumentURL: nil,
            currentDocument: nil,
            zoomNodeID: nil
        )
        XCTAssertNotNil(target, "/moqumoqu/クリスマス should resolve")
        XCTAssertEqual(target?.documentURL.lastPathComponent, "moqumoqu.md")
        XCTAssertNotNil(target?.nodeID, "the target should point at the クリスマス node")
        let christmas = document.nodes.first(where: { $0.text == "クリスマス" })
        XCTAssertNotNil(christmas, "a top-level クリスマス node should exist")
        XCTAssertGreaterThan(christmas?.subtreeCount ?? 0, 50, "the Christmas outline should be structured as a tree")
        let all = document.allNodes()
        let tableCount = all.filter { $0.table != nil }.count
        let codeBlockCount = all.filter { $0.codeBlock != nil }.count
        print("XIAH_VALIDATE nodes=\(all.count) tables=\(tableCount) codeBlocks=\(codeBlockCount) christmasSubtree=\(christmas?.subtreeCount ?? 0)")
    }

    func testWorkspaceStateStoreRoundTrip() throws {
        let stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("xiahliner-state-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: stateDir) }
        let store = WorkspaceStateStore(directory: stateDir)
        let workspace = Workspace(rootURL: root)
        XCTAssertNil(store.load(for: workspace))

        let state = WorkspaceState(
            tabs: [
                SavedTabState(
                    panes: [SavedPaneState(document: "welcome", zoomPath: ["A"], zoomIndices: [0], currentPath: ["A", "A1"], currentIndices: [0, 0])],
                    activePaneIndex: 0
                ),
                SavedTabState(
                    panes: [
                        SavedPaneState(document: "work/note", zoomPath: ["ノート"], zoomIndices: [0], currentPath: ["ノート"], currentIndices: [0]),
                        SavedPaneState(document: "welcome")
                    ],
                    activePaneIndex: 1
                )
            ],
            activeTabIndex: 1,
            sidebarWidth: 300,
            sidebarCollapsed: true,
            windowFrame: [10, 20, 1240, 800]
        )
        store.save(state, for: workspace)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.stateURL(for: workspace).path))
        XCTAssertEqual(store.load(for: workspace), state)

        // A different workspace path gets its own state file.
        let other = Workspace(rootURL: root.appendingPathComponent("other"))
        XCTAssertNotEqual(store.stateURL(for: other), store.stateURL(for: workspace))
        XCTAssertNil(store.load(for: other))

        // Corrupted JSON returns nil instead of crashing.
        try Data("{ not json".utf8).write(to: store.stateURL(for: workspace))
        XCTAssertNil(store.load(for: workspace))

        store.delete(for: workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.stateURL(for: workspace).path))
    }

    func testDocumentSessionAutosavesAfterDelay() throws {
        let url = root.appendingPathComponent("auto.md")
        try "- 最初\n".write(to: url, atomically: true, encoding: .utf8)
        let session = try DocumentSession(url: url, autosaveDelay: 0.05)
        session.mutate { document in
            document.nodes[0].text = "自動保存"
        }
        // Nothing is written synchronously; the debounced save runs on the main run loop.
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "- 最初\n")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "- 自動保存\n")
        XCTAssertEqual(session.lastSavedText, "- 自動保存\n")
    }

    func testDocumentSessionRefreshesLiveCodeSnapshots() throws {
        let sourceURL = root.appendingPathComponent("main.swift")
        try "let a = 1\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        let docURL = root.appendingPathComponent("doc.md")
        let markdown = """
        - コード
          ```swift file:main.swift
          let a = 0
          ```
        """
        try markdown.write(to: docURL, atomically: true, encoding: .utf8)
        try "let a = 2\nlet b = 3\n".write(to: sourceURL, atomically: true, encoding: .utf8)
        let session = try DocumentSession(url: docURL)
        session.saveNow()
        let saved = try String(contentsOf: docURL, encoding: .utf8)
        XCTAssertTrue(saved.contains("let a = 2\n  let b = 3"))
    }
}
