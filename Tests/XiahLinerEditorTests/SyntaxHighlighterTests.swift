import XCTest
import AppKit
@testable import XiahLinerEditor

final class SyntaxHighlighterTests: XCTestCase {

    private func resolved(_ color: NSColor) -> NSColor {
        color.usingColorSpace(.sRGB) ?? color
    }

    private func assertToken(
        _ token: String,
        in code: String,
        language: String,
        equals expected: NSColor,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let attributed = SyntaxHighlighter.highlight(code: code, language: language)
        let range = (code as NSString).range(of: token)
        XCTAssertNotEqual(range.location, NSNotFound, "token \(token) not found", file: file, line: line)
        guard range.location != NSNotFound,
              let color = attributed.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor else {
            XCTFail("no color for \(token)", file: file, line: line)
            return
        }
        let lhs = resolved(color)
        let rhs = resolved(expected)
        XCTAssertEqual(lhs.redComponent, rhs.redComponent, accuracy: 0.01, "\(token) red", file: file, line: line)
        XCTAssertEqual(lhs.greenComponent, rhs.greenComponent, accuracy: 0.01, "\(token) green", file: file, line: line)
        XCTAssertEqual(lhs.blueComponent, rhs.blueComponent, accuracy: 0.01, "\(token) blue", file: file, line: line)
    }

    func testRustUsesTreeSitterHighlighting() {
        XCTAssertTrue(TreeSitterHighlighter.supports(language: "rust"))
        XCTAssertTrue(TreeSitterHighlighter.supports(language: "rs"))
        let code = """
        // say hello
        #[derive(Debug)]
        fn greet<'a>(name: &'a str) -> String {
            let count: usize = 42;
            let raw = r#"quoted "text""#;
            println!("hello {name}");
            "done".to_string()
        }
        """
        assertToken("// say hello", in: code, language: "rust", equals: Theme.codeCommentColor)
        assertToken("fn", in: code, language: "rust", equals: Theme.codeKeywordColor)
        assertToken("let", in: code, language: "rust", equals: Theme.codeKeywordColor)
        assertToken("#[derive(Debug)]", in: code, language: "rust", equals: Theme.codeFunctionColor)
        assertToken("greet", in: code, language: "rust", equals: Theme.codeFunctionColor)
        assertToken("usize", in: code, language: "rust", equals: Theme.codeTypeColor)
        assertToken("'a", in: code, language: "rust", equals: Theme.codeTypeColor)
        assertToken("42", in: code, language: "rust", equals: Theme.codeNumberColor)
        assertToken("r#\"quoted \"text\"\"#", in: code, language: "rust", equals: Theme.codeStringColor)
        assertToken("\"hello {name}\"", in: code, language: "rust", equals: Theme.codeStringColor)
        assertToken("println", in: code, language: "rust", equals: Theme.codeFunctionColor)
    }

    func testRustCharLiteralIsStringNotLifetime() {
        let code = "let c = 'x'; let s = \"a // not comment\"; // real comment"
        assertToken("'x'", in: code, language: "rust", equals: Theme.codeStringColor)
        assertToken("\"a // not comment\"", in: code, language: "rust", equals: Theme.codeStringColor)
        assertToken("// real comment", in: code, language: "rust", equals: Theme.codeCommentColor)
    }

    func testCppUsesTreeSitterHighlighting() {
        XCTAssertTrue(TreeSitterHighlighter.supports(language: "cpp"))
        XCTAssertTrue(TreeSitterHighlighter.supports(language: "c++"))
        XCTAssertTrue(TreeSitterHighlighter.supports(language: "ino"))
        let code = """
        #include <Moqumoqu.h>
        // update loop
        static void onMessage(const uint8_t *data, size_t len) {
            const char *msg = "hi";
            auto n = 42;
            if (n > 0) { M5.Display.write(msg); }
        }
        """
        assertToken("#include <Moqumoqu.h>", in: code, language: "cpp", equals: Theme.codeKeywordColor)
        assertToken("Moqumoqu.h", in: code, language: "cpp", equals: Theme.codeStringColor)
        assertToken("// update loop", in: code, language: "cpp", equals: Theme.codeCommentColor)
        assertToken("static", in: code, language: "cpp", equals: Theme.codeKeywordColor)
        assertToken("void", in: code, language: "cpp", equals: Theme.codeTypeColor)
        assertToken("uint8_t", in: code, language: "cpp", equals: Theme.codeTypeColor)
        assertToken("onMessage", in: code, language: "cpp", equals: Theme.codeFunctionColor)
        assertToken("\"hi\"", in: code, language: "cpp", equals: Theme.codeStringColor)
        assertToken("42", in: code, language: "cpp", equals: Theme.codeNumberColor)
        assertToken("if", in: code, language: "cpp", equals: Theme.codeKeywordColor)
        assertToken("write", in: code, language: "cpp", equals: Theme.codeFunctionColor)
    }

    func testOtherLanguagesKeepRegexHighlighter() {
        XCTAssertFalse(TreeSitterHighlighter.supports(language: "swift"))
        let code = "// comment\nfunc greet() -> String { \"hi\" }"
        assertToken("// comment", in: code, language: "swift", equals: Theme.codeCommentColor)
        assertToken("func", in: code, language: "swift", equals: Theme.codeKeywordColor)
        assertToken("\"hi\"", in: code, language: "swift", equals: Theme.codeStringColor)
    }
}
