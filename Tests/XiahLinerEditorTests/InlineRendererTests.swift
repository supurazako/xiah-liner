import XCTest
import AppKit
@testable import XiahLinerEditor

final class InlineRendererTests: XCTestCase {

    func testPlainTextMapsOneToOne() {
        let mapping = InlineRenderer.renderMapping("Hello 世界")
        XCTAssertEqual(mapping.renderedText, "Hello 世界")
        XCTAssertEqual(mapping.renderedLength, mapping.rawLength)
        for offset in 0..<mapping.renderedLength {
            XCTAssertEqual(mapping.rawStart(forRenderedOffset: offset), offset)
            XCTAssertEqual(mapping.rawEnd(forRenderedOffset: offset), offset + 1)
            XCTAssertEqual(mapping.renderedOffset(forRawOffset: offset), offset)
        }
        XCTAssertEqual(mapping.rawOffsetForInsertion(beforeRenderedOffset: 0), 0)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 2), 3)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: mapping.rawLength), mapping.renderedLength)
    }

    func testBoldMarkersAreSkippedInMapping() {
        let raw = "**bold**"
        let mapping = InlineRenderer.renderMapping(raw)
        XCTAssertEqual(mapping.renderedText, "bold")
        XCTAssertEqual(mapping.rawLength, 8)
        // 'b' is at raw 2..3, 'd' at raw 5..6.
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: 0), 2)
        XCTAssertEqual(mapping.rawEnd(forRenderedOffset: 0), 3)
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: 3), 5)
        XCTAssertEqual(mapping.rawEnd(forRenderedOffset: 3), 6)
        // i before 'b' -> raw 2; a after 'b' -> raw 3; a after 'd' -> raw 6 (before closing **).
        XCTAssertEqual(mapping.rawOffsetForInsertion(beforeRenderedOffset: 0), 2)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 0), 3)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 3), 6)
        // Caret at raw 6 (after 'd', before closing **) maps back to rendered offset 4 (end).
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: 6), 4)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: 2), 0)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: 3), 1)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: 8), 4)
    }

    func testInlineCodeAndItalicAndStrike() {
        let raw = "a `code` *it* ~~del~~ b"
        let mapping = InlineRenderer.renderMapping(raw)
        XCTAssertEqual(mapping.renderedText, "a code it del b")
        let ns = mapping.renderedText as NSString
        let codeRange = ns.range(of: "code")
        let expectedRawStart = (raw as NSString).range(of: "code").location
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: codeRange.location), expectedRawStart)
        XCTAssertEqual(mapping.rawEnd(forRenderedOffset: codeRange.location + codeRange.length - 1), expectedRawStart + codeRange.length)
        let itRange = ns.range(of: "it")
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: itRange.location), (raw as NSString).range(of: "*it*").location + 1)
        let delRange = ns.range(of: "del")
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: delRange.location), (raw as NSString).range(of: "~~del~~").location + 2)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: mapping.rawLength), mapping.renderedLength)
    }

    func testLinkLabelIsMappedAndURLIsSkipped() {
        let raw = "[リンク](https://example.com) と **太字**"
        let mapping = InlineRenderer.renderMapping(raw)
        XCTAssertEqual(mapping.renderedText, "リンク と 太字")
        // "リンク" starts at raw 1 (after '[').
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: 0), 1)
        XCTAssertEqual(mapping.rawOffsetForInsertion(beforeRenderedOffset: 0), 1)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 2), 4)
        // The URL is skipped: rendered offset after "リンク" maps to raw 4 (end of label).
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: 4), 3)
        // Raw offset at the end of the URL still maps to rendered offset 3 (before " と ").
        let urlEnd = ("[リンク](https://example.com)" as NSString).length
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: urlEnd), 3)
        // "太字" is bold at the end.
        let renderedNS = mapping.renderedText as NSString
        let boldRange = renderedNS.range(of: "太字")
        let rawNS = raw as NSString
        let boldRawStart = rawNS.range(of: "**太字**").location + 2
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: boldRange.location), boldRawStart)
        XCTAssertEqual(mapping.rawEnd(forRenderedOffset: boldRange.location + 1), boldRawStart + 2)
    }

    func testImageOnlyNodeHasEmptyRendering() {
        let raw = "![alt](https://img.supurazako.com/Ar7ZL7J1.webp)"
        let mapping = InlineRenderer.renderMapping(raw)
        XCTAssertEqual(mapping.renderedLength, 0)
        XCTAssertEqual(mapping.rawLength, (raw as NSString).length)
        XCTAssertEqual(mapping.rawOffsetForInsertion(beforeRenderedOffset: 0), 0)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 0), mapping.rawLength)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: mapping.rawLength), 0)
    }

    func testTextAroundImageKeepsRawOffsets() {
        let raw = "前 ![a](x.png) 後"
        let mapping = InlineRenderer.renderMapping(raw)
        XCTAssertEqual(mapping.renderedText, "前  後")
        let imageEnd = ("前 ![a](x.png)" as NSString).length
        // The space after the image starts right at imageEnd in raw text.
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: 2), imageEnd)
        XCTAssertEqual(mapping.rawStart(forRenderedOffset: 3), imageEnd + 1)
        XCTAssertEqual(mapping.renderedOffset(forRawOffset: imageEnd), 2)
        XCTAssertEqual(mapping.rawOffsetForInsertion(afterRenderedOffset: 0), 1)
    }

    func testRenderedAttributedStringStillMatchesRender() {
        let raw = "**太字** と [リンク](https://example.com) と `code`"
        let mapping = InlineRenderer.renderMapping(raw)
        let rendered = InlineRenderer.render(raw)
        XCTAssertEqual(mapping.attributed.string, rendered.string)
        XCTAssertEqual(mapping.attributed, rendered)
    }
}
