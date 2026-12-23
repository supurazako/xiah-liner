import XCTest
import AppKit
@testable import XiahLinerEditor

final class ThemeTests: XCTestCase {

    override func tearDown() {
        Theme.resetBodyFontSize()
        super.tearDown()
    }

    func testFontSizeStepsScaleFontsAndClamp() {
        Theme.resetBodyFontSize()
        XCTAssertEqual(Theme.bodyFontSize, 15)
        XCTAssertEqual(Theme.bodyFont.pointSize, 15, accuracy: 0.01)
        XCTAssertEqual(Theme.bodyBoldFont.pointSize, 15, accuracy: 0.01)
        XCTAssertEqual(Theme.codeFont.pointSize, 13, accuracy: 0.01)
        XCTAssertEqual(Theme.tableFont.pointSize, 12.5, accuracy: 0.01)
        XCTAssertEqual(Theme.tableHeaderFont.pointSize, 12.5, accuracy: 0.01)
        XCTAssertEqual(Theme.bodyLineHeight, 22, accuracy: 0.01)

        XCTAssertEqual(Theme.increaseBodyFontSize(), 16)
        XCTAssertEqual(Theme.bodyFont.pointSize, 16, accuracy: 0.01)
        XCTAssertEqual(Theme.codeFont.pointSize, 14, accuracy: 0.01)
        XCTAssertEqual(Theme.tableFont.pointSize, 16 * 12.5 / 15, accuracy: 0.01)
        XCTAssertGreaterThan(Theme.bodyLineHeight, 22)

        XCTAssertEqual(Theme.increaseBodyFontSize(), 18)
        XCTAssertEqual(Theme.decreaseBodyFontSize(), 16)
        XCTAssertEqual(Theme.decreaseBodyFontSize(), 15)
        XCTAssertEqual(Theme.resetBodyFontSize(), 15)

        // Clamping and non-preset saved sizes.
        XCTAssertEqual(Theme.setBodyFontSize(100), 40)
        XCTAssertEqual(Theme.increaseBodyFontSize(), 40)
        XCTAssertEqual(Theme.setBodyFontSize(1), 11)
        XCTAssertEqual(Theme.decreaseBodyFontSize(), 11)
        XCTAssertEqual(Theme.setBodyFontSize(17), 17)
        XCTAssertEqual(Theme.increaseBodyFontSize(), 18)
        XCTAssertEqual(Theme.decreaseBodyFontSize(), 16)
        XCTAssertEqual(Theme.resetBodyFontSize(), 15)
        XCTAssertEqual(Theme.bodyLineHeight, 22, accuracy: 0.01)
    }
}
