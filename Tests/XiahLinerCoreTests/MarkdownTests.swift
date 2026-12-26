import XCTest
@testable import XiahLinerCore

final class MarkdownTests: XCTestCase {

    func testParseSimpleOutline() {
        let markdown = """
        - タイトル
          - 主張
            - **重要** な点
            - [ ] 未完了
            - [x] 完了
          - 結論
        - 次のトップレベル
        """
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertEqual(doc.nodes.count, 2)
        XCTAssertEqual(doc.nodes[0].text, "タイトル")
        XCTAssertEqual(doc.nodes[0].children.count, 2)
        XCTAssertEqual(doc.nodes[0].children[0].text, "主張")
        XCTAssertEqual(doc.nodes[0].children[0].children.map(\.text), ["**重要** な点", "未完了", "完了"])
        XCTAssertEqual(doc.nodes[0].children[0].children[0].checkbox, nil)
        XCTAssertEqual(doc.nodes[0].children[0].children[1].checkbox, false)
        XCTAssertEqual(doc.nodes[0].children[0].children[2].checkbox, true)
        XCTAssertEqual(doc.nodes[1].text, "次のトップレベル")
    }

    func testRoundTripIsStable() {
        let markdown = """
        - タイトル
          - 子ノード
            - 孫
          - 兄弟
            ```swift file:../src/main.swift
            let x = 1
                let indented = 2
            ```
            - コードの後の子
          - 画像
            <img src="https://img.supurazako.com/Ar7ZL7J1.webp" width="360" alt="図">
        - 二番目
          - [ ] タスク
            - タスクの子
        """
        let doc = MarkdownDocument.parse(markdown)
        let serialized = MarkdownDocument.serialize(doc)
        XCTAssertEqual(serialized, markdown + "\n")
        let reparsed = MarkdownDocument.parse(serialized)
        XCTAssertEqual(MarkdownDocument.serialize(reparsed), serialized)
    }

    func testCodeBlockWithFileReference() {
        let markdown = """
        - コード
          ```swift file:../src/main.swift
          let value = 42
          ```
        """
        let doc = MarkdownDocument.parse(markdown)
        let code = doc.nodes[0].children[0]
        guard case .codeBlock(let block) = code.kind else {
            return XCTFail("expected code block")
        }
        XCTAssertEqual(block.language, "swift")
        XCTAssertEqual(block.filePath, "../src/main.swift")
        XCTAssertEqual(block.content, "let value = 42")
        XCTAssertEqual(MarkdownDocument.serialize(doc), markdown + "\n")
    }

    func testContinuationLineBecomesNodeLineBreak() {
        let markdown = """
        - 一行目
          二行目
        - 次のノード
        """
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertEqual(doc.nodes[0].text, "一行目\n二行目")
        XCTAssertEqual(MarkdownDocument.serialize(doc), markdown + "\n")
    }

    func testRawContentIsPreserved() {
        let markdown = """
        # 見出し

        ただの段落

        - ノード
        """
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertEqual(doc.nodes.count, 2)
        guard case .raw(let raw) = doc.nodes[0].kind else { return XCTFail("expected raw") }
        XCTAssertEqual(raw, "# 見出し\n\nただの段落")
        XCTAssertEqual(doc.nodes[1].text, "ノード")
        XCTAssertEqual(MarkdownDocument.serialize(doc), markdown + "\n")
    }

    func testTabsAndAsteriskMarkersAreNormalized() {
        let markdown = "\t* 親\n\t\t+ 子\n"
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertEqual(doc.nodes.count, 1)
        XCTAssertEqual(doc.nodes[0].text, "親")
        XCTAssertEqual(doc.nodes[0].children[0].text, "子")
        XCTAssertEqual(MarkdownDocument.serialize(doc), "- 親\n  - 子\n")
    }

    func testEmptyDocument() {
        XCTAssertEqual(MarkdownDocument.serialize(MarkdownDocument.parse("")), "")
    }

    func testTableInsideBulletRoundTrip() {
        let markdown = """
        - 表
          | 項目 | Basic | Tab5 |
          | --- | ---: | :---: |
          | 遅延 | 66.61 ms | 10.42 ms |
          | 受信 | 35/100 | 100/100 |
        - 次
        """
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertEqual(doc.nodes.count, 2)
        XCTAssertTrue(doc.nodes[0].children.count == 1)
        guard case .table(let table) = doc.nodes[0].children[0].kind else { return XCTFail("expected table") }
        XCTAssertEqual(table.header, ["項目", "Basic", "Tab5"])
        XCTAssertEqual(table.alignments, [.left, .right, .center])
        XCTAssertEqual(table.rows, [["遅延", "66.61 ms", "10.42 ms"], ["受信", "35/100", "100/100"]])
        XCTAssertEqual(MarkdownDocument.serialize(doc), markdown + "\n")
        XCTAssertEqual(doc.nodes[0].children[0].displayTitle, "表: 項目 / Basic / Tab5")
        XCTAssertEqual(DocumentSearch.matchingNodeIDs(query: "66.61", in: doc).count, 1)
    }

    func testTableEscapedPipesPaddedRowsAndTopLevel() {
        let markdown = """
        | A | B |
        | :---: | --- |
        | x \\| y | z |
        | only one |  |
        """
        let doc = MarkdownDocument.parse(markdown)
        guard case .table(let table) = doc.nodes[0].kind else { return XCTFail("expected top-level table") }
        XCTAssertEqual(table.header, ["A", "B"])
        XCTAssertEqual(table.alignments, [.center, .left])
        XCTAssertEqual(table.rows, [["x | y", "z"], ["only one", ""]])
        let serialized = MarkdownDocument.serialize(doc)
        XCTAssertEqual(serialized, markdown + "\n")
        XCTAssertEqual(MarkdownDocument.serialize(MarkdownDocument.parse(serialized)), serialized)
        XCTAssertTrue(serialized.contains("| x \\| y | z |"), serialized)
    }

    func testParseFencedCodeBlock() {
        let block = MarkdownDocument.parseFencedCodeBlock(["```swift", "let x = 1", "", "print(x)", "```"])
        XCTAssertEqual(block?.language, "swift")
        XCTAssertNil(block?.filePath)
        XCTAssertEqual(block?.content, "let x = 1\n\nprint(x)")

        let fileBlock = MarkdownDocument.parseFencedCodeBlock(["```rust file:../src/main.rs", "fn main() {}", "```"])
        XCTAssertEqual(fileBlock?.language, "rust")
        XCTAssertEqual(fileBlock?.filePath, "../src/main.rs")

        XCTAssertNil(MarkdownDocument.parseFencedCodeBlock(["```swift", "let x = 1"]))
        XCTAssertNil(MarkdownDocument.parseFencedCodeBlock(["```swift", "x", "```", "tail"]))
        XCTAssertNil(MarkdownDocument.parseFencedCodeBlock(["text", "```swift", "x", "```"]))
    }

    func testParseTableBlock() {
        let table = MarkdownDocument.parseTableBlock(["| a | b | c |", "| - | - | - |", "| d | e | f|"])
        XCTAssertEqual(table?.header, ["a", "b", "c"])
        XCTAssertEqual(table?.alignments, [.left, .left, .left])
        XCTAssertEqual(table?.rows, [["d", "e", "f"]])
        XCTAssertNil(MarkdownDocument.parseTableBlock(["| a | b |", "not a separator"]))
        XCTAssertNil(MarkdownDocument.parseTableBlock(["| a | b |", "| - | - |", "trailing text"]))
    }

    func testMalformedTableIsKeptAsText() {
        let markdown = """
        - メモ
          | これは表ではない
          | ただの行
        """
        let doc = MarkdownDocument.parse(markdown)
        XCTAssertTrue(doc.nodes[0].children.isEmpty)
        XCTAssertEqual(doc.nodes[0].text, "メモ\n| これは表ではない\n| ただの行")
        XCTAssertEqual(MarkdownDocument.serialize(doc), markdown + "\n")
    }

    func testDisplayTitleStripsInlineMarkup() {
        let node = Node(text: "**太字** と [リンク](https://example.com) と `code`")
        XCTAssertEqual(node.displayTitle, "太字 と リンク と code")
        XCTAssertEqual(Node(text: "").displayTitle, "(無題)")
        XCTAssertEqual(Node(text: "![alt](https://img.supurazako.com/a.webp)").displayTitle, "alt")
    }
}

final class NodeTreeTests: XCTestCase {

    private func sample() -> OutlineDocument {
        let a = Node(text: "A", children: [
            Node(text: "A1", children: [Node(text: "A1a")]),
            Node(text: "A2")
        ])
        let b = Node(text: "B")
        return OutlineDocument(nodes: [a, b])
    }

    func testLookupByIDAndLineage() {
        let doc = sample()
        let a1a = doc.nodes[0].children[0].children[0]
        XCTAssertEqual(doc.indexPath(of: a1a.id), [0, 0, 0])
        XCTAssertEqual(doc.lineage(of: a1a.id).map(\.text), ["A", "A1", "A1a"])
        XCTAssertEqual(doc.parentID(of: a1a.id), doc.nodes[0].children[0].id)
        XCTAssertEqual(doc.count, 5)
    }

    func testVisibleNodesRespectFoldingAndZoom() {
        var doc = sample()
        XCTAssertEqual(doc.visibleNodes().map(\.node.text), ["A", "A1", "A1a", "A2", "B"])
        XCTAssertEqual(doc.visibleNodes().map(\.depth), [0, 1, 2, 1, 0])

        let aID = doc.nodes[0].id
        doc.update(id: aID) { $0.isFolded = true }
        XCTAssertEqual(doc.visibleNodes().map(\.node.text), ["A", "B"])

        // Zoom into A: A itself is the root row. While A is folded only A is visible.
        let foldedZoom = doc.visibleNodes(under: aID)
        XCTAssertEqual(foldedZoom.map(\.node.text), ["A"])
        XCTAssertEqual(foldedZoom.map(\.depth), [0])

        // Unfolded: A followed by its visible descendants.
        doc.update(id: aID) { $0.isFolded = false }
        let zoomed = doc.visibleNodes(under: aID)
        XCTAssertEqual(zoomed.map(\.node.text), ["A", "A1", "A1a", "A2"])
        XCTAssertEqual(zoomed.map(\.depth), [0, 1, 2, 1])
        XCTAssertNil(zoomed[0].parentID)

        // Zooming into a leaf shows just that leaf as the root row.
        let leafID = doc.nodes[0].children[0].children[0].id
        let leafZoom = doc.visibleNodes(under: leafID)
        XCTAssertEqual(leafZoom.map(\.node.text), ["A1a"])
        XCTAssertEqual(leafZoom.map(\.depth), [0])
        XCTAssertFalse(leafZoom[0].hasChildren)
    }

    func testInsertRemoveAndMove() {
        var doc = sample()
        let aID = doc.nodes[0].id
        let a1ID = doc.nodes[0].children[0].id

        // Insert as first child of A.
        let inserted = Node(text: "A0")
        doc.insert(inserted, asChildOf: aID, atEnd: false)
        XCTAssertEqual(doc.nodes[0].children.map(\.text), ["A0", "A1", "A2"])

        // Remove a subtree and insert it elsewhere.
        let removed = doc.remove(id: a1ID)
        XCTAssertEqual(removed?.text, "A1")
        XCTAssertEqual(removed?.children.count, 1)
        doc.insert(removed!, asChildOf: doc.nodes[1].id)
        XCTAssertEqual(doc.nodes[1].children.map(\.text), ["A1"])
        XCTAssertEqual(doc.nodes[0].children.map(\.text), ["A0", "A2"])
    }

    func testAllNodesPreorder() {
        let doc = sample()
        XCTAssertEqual(doc.allNodes().map(\.text), ["A", "A1", "A1a", "A2", "B"])
        XCTAssertEqual(doc.allNodes(under: doc.nodes[0].id).map(\.text), ["A1", "A1a", "A2"])
    }
}
