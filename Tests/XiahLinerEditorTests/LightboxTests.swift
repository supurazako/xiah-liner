import XCTest
import AppKit
@testable import XiahLinerEditor

private final class DummyResponderView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

final class LightboxTests: XCTestCase {

    private var parentWindow: NSWindow!
    private var dummyResponder: DummyResponderView!
    private var image: NSImage!

    private let panelIdentifier = NSUserInterfaceItemIdentifier("com.supurazako.xiahliner.lightbox")

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run {
            _ = NSApplication.shared
            self.image = NSImage(size: NSSize(width: 400, height: 200))
            self.image.lockFocus()
            NSColor.systemTeal.setFill()
            NSRect(x: 0, y: 0, width: 400, height: 200).fill()
            self.image.unlockFocus()

            self.parentWindow = NSWindow(
                contentRect: NSRect(x: -20000, y: -20000, width: 800, height: 600),
                styleMask: [.titled, .resizable],
                backing: .buffered,
                defer: false
            )
            self.parentWindow.animationBehavior = .none
            self.parentWindow.isReleasedWhenClosed = false
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            self.parentWindow.contentView = container
            self.dummyResponder = DummyResponderView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            container.addSubview(self.dummyResponder)
            self.parentWindow.makeFirstResponder(self.dummyResponder)
            self.parentWindow.orderFront(nil)
            self.pump(0.05)
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            ImageLightbox.dismiss()
            self.pump(0.05)
            self.parentWindow?.orderOut(nil)
            self.parentWindow?.close()
            self.parentWindow = nil
            self.dummyResponder = nil
            self.image = nil
        }
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private var panel: NSWindow? {
        NSApp.windows.first { $0.identifier == panelIdentifier && $0.isVisible }
    }

    @discardableResult
    private func show() -> (panel: NSWindow, content: LightboxContentView) {
        ImageLightbox.show(image: image, title: "テスト画像", parentWindow: parentWindow)
        pump(0.1)
        let panel = self.panel!
        let content = panel.contentView as! LightboxContentView
        return (panel, content)
    }

    private func keyEvent(_ characters: String, keyCode: UInt16, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
    }

    // MARK: - Tests

    func testOpensAsBorderlessModalViewerWithoutCloseButton() {
        let (panel, content) = show()
        XCTAssertTrue(ImageLightbox.isPresented)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.styleMask.contains(.titled), "the viewer must not have a title bar with a close button")
        XCTAssertNil(panel.standardWindowButton(.closeButton))
        XCTAssertEqual(panel.level, .modalPanel)
        XCTAssertTrue(panel.isKeyWindow || panel.firstResponder === content, "the viewer should receive keyboard input")
        XCTAssertTrue(panel.firstResponder === content)
        XCTAssertEqual(content.currentScale, content.fitScale, accuracy: 0.0001)
        XCTAssertEqual(content.fitScale, 1.0, accuracy: 0.0001, "a small image opens at 100%")
        XCTAssertEqual(content.offset.x, 0, accuracy: 0.0001)
        XCTAssertEqual(content.offset.y, 0, accuracy: 0.0001)
        XCTAssertTrue(panel.parent === parentWindow, "the viewer is attached to the parent window")
    }

    func testZoomAroundPointerAndClamping() {
        let (_, content) = show()
        let center = NSPoint(x: content.bounds.midX, y: content.bounds.midY)

        content.zoom(by: 1.5, around: NSPoint(x: center.x + 20, y: center.y))
        XCTAssertEqual(content.currentScale, 1.5, accuracy: 0.0001)
        // The image point under the pointer stays put: offset.x = 20 - 20 * 1.5 = -10.
        XCTAssertEqual(content.offset.x, -10, accuracy: 0.001)
        XCTAssertEqual(content.offset.y, 0, accuracy: 0.001)

        content.zoom(by: 1000)
        XCTAssertEqual(content.currentScale, 16, accuracy: 0.0001, "zoom is capped")
        content.zoom(by: 0.00001)
        XCTAssertEqual(content.currentScale, 0.5, accuracy: 0.0001, "zoom out is capped at half of fit")

        content.fitToBounds()
        XCTAssertEqual(content.currentScale, content.fitScale, accuracy: 0.0001)
        XCTAssertEqual(content.offset.x, 0, accuracy: 0.0001)
        XCTAssertEqual(content.offset.y, 0, accuracy: 0.0001)
    }

    func testEscapeClosesAndRestoresPreviousFocus() {
        let (panel, content) = show()
        (panel.firstResponder as? NSResponder)?.keyDown(with: keyEvent("\u{1b}", keyCode: 53, window: panel))
        pump(0.05)
        XCTAssertFalse(ImageLightbox.isPresented)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(parentWindow.firstResponder === dummyResponder, "focus returns to whatever was focused before")
    }

    func testReturnAndSpaceAlsoClose() {
        for (characters, keyCode) in [("\r", UInt16(36)), (" ", UInt16(49))] {
            let (panel, content) = show()
            (panel.firstResponder as? NSResponder)?.keyDown(with: keyEvent(characters, keyCode: keyCode, window: panel))
            pump(0.05)
            XCTAssertFalse(ImageLightbox.isPresented, "key \(keyCode) should close the viewer")
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testSingleClickAnywhereClosesViewer() {
        let (panel, content) = show()
        let point = NSPoint(x: 320, y: 260)
        content.mouseDown(with: mouseEvent(.leftMouseDown, at: point, window: panel))
        content.mouseUp(with: mouseEvent(.leftMouseUp, at: point, window: panel))
        pump(0.05)
        XCTAssertFalse(ImageLightbox.isPresented, "a plain click must dismiss the viewer without any close button")
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(parentWindow.firstResponder === dummyResponder)
    }

    func testDragPansWithoutClosingAndThenClickCloses() {
        let (panel, content) = show()
        // Zoom in enough that the image is larger than the screen, so panning is not clamped at the edges.
        content.zoom(by: 6)
        content.mouseDown(with: mouseEvent(.leftMouseDown, at: NSPoint(x: 400, y: 300), window: panel))
        content.mouseDragged(with: mouseEvent(.leftMouseDragged, at: NSPoint(x: 460, y: 340), window: panel))
        content.mouseUp(with: mouseEvent(.leftMouseUp, at: NSPoint(x: 460, y: 340), window: panel))
        pump(0.05)
        XCTAssertTrue(ImageLightbox.isPresented, "dragging pans the image and must not close the viewer")
        XCTAssertEqual(content.offset.x, 60, accuracy: 0.001)
        XCTAssertEqual(content.offset.y, 40, accuracy: 0.001)

        // A click without movement closes.
        let point = NSPoint(x: 300, y: 300)
        content.mouseDown(with: mouseEvent(.leftMouseDown, at: point, window: panel))
        content.mouseUp(with: mouseEvent(.leftMouseUp, at: point, window: panel))
        pump(0.05)
        XCTAssertFalse(ImageLightbox.isPresented)
    }

    func testPlusMinusAndZeroKeysControlZoom() {
        let (panel, content) = show()
        let firstResponder = panel.firstResponder as? NSResponder
        firstResponder?.keyDown(with: keyEvent("+", keyCode: 24, window: panel))
        XCTAssertEqual(content.currentScale, 1.25, accuracy: 0.0001)
        firstResponder?.keyDown(with: keyEvent("-", keyCode: 27, window: panel))
        XCTAssertEqual(content.currentScale, 1.0, accuracy: 0.0001)
        firstResponder?.keyDown(with: keyEvent("+", keyCode: 24, window: panel))
        firstResponder?.keyDown(with: keyEvent("0", keyCode: 29, window: panel))
        XCTAssertEqual(content.currentScale, content.fitScale, accuracy: 0.0001)
    }

    func testShowingAgainReusesTheSingleViewerAndDismissWorks() {
        let (firstPanel, firstContent) = show()
        firstContent.zoom(by: 3)
        XCTAssertGreaterThan(firstContent.currentScale, firstContent.fitScale)

        let (secondPanel, secondContent) = show()
        XCTAssertTrue(firstPanel === secondPanel, "the borderless viewer panel is reused")
        XCTAssertEqual(secondContent.currentScale, secondContent.fitScale, accuracy: 0.0001, "showing again resets the zoom")
        let visiblePanels = NSApp.windows.filter { $0.identifier == panelIdentifier && $0.isVisible }
        XCTAssertEqual(visiblePanels.count, 1)

        ImageLightbox.dismiss()
        pump(0.05)
        XCTAssertFalse(ImageLightbox.isPresented)
        XCTAssertFalse(secondPanel.isVisible)
        XCTAssertTrue(parentWindow.firstResponder === dummyResponder)
    }
}
