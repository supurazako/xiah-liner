import AppKit
import XiahLinerEditor

/// One window-level tab: its own split-view layout of panes, active pane, and help pane.
final class TabState {
    let splitView = NSSplitView()
    var panes: [PaneController] = []
    var activePane: PaneController?
    var helpPane: PaneController?

    init() {
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.autoresizingMask = [.width, .height]
    }
}

/// Right-hand side of the window: the tab bar on top and the pane container below it.
final class RightAreaView: NSView {
    let tabBar = TabBarView(frame: .zero)
    let paneContainer = NSView(frame: .zero)

    static let tabBarHeight: CGFloat = 30

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(paneContainer)
        addSubview(tabBar)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        let barHeight = min(RightAreaView.tabBarHeight, bounds.height)
        let contentHeight = max(0, bounds.height - barHeight)
        paneContainer.frame = NSRect(x: 0, y: 0, width: bounds.width, height: contentHeight)
        tabBar.frame = NSRect(x: 0, y: contentHeight, width: bounds.width, height: barHeight)
    }
}

/// Tab strip with one tab per open tab, a close "×" on each tab, and a "+" button to add a tab.
/// Clicking a tab selects it; keyboard shortcuts (Cmd+1..9, Cmd+T, Cmd+W, gt/gT) go through the menu.
final class TabBarView: NSView {

    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?

    private(set) var items: [String] = []
    private(set) var selectedIndex: Int = 0
    private(set) var tabRects: [NSRect] = []
    private(set) var closeRects: [NSRect] = []
    private(set) var newButtonRect: NSRect = .zero

    private let minTabWidth: CGFloat = 88
    private let maxTabWidth: CGFloat = 220
    private let closeWidth: CGFloat = 20

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func update(items: [String], selectedIndex: Int) {
        self.items = items
        self.selectedIndex = selectedIndex
        recomputeLayout()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func layout() {
        super.layout()
        recomputeLayout()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        recomputeLayout()
        needsDisplay = true
    }

    private func titleFont(selected: Bool) -> NSFont {
        NSFont.systemFont(ofSize: 12, weight: selected ? .semibold : .regular)
    }

    private func recomputeLayout() {
        tabRects = []
        closeRects = []
        guard bounds.width > 0 else {
            newButtonRect = .zero
            return
        }
        var widths: [CGFloat] = items.map { title in
            let textWidth = (title as NSString).size(withAttributes: [.font: titleFont(selected: true)]).width
            return min(max(textWidth + 26 + closeWidth, minTabWidth), maxTabWidth)
        }
        let available = max(bounds.width - 36, 60) // reserve room for the "+" button
        let total = widths.reduce(0, +)
        if total > available, total > 0 {
            let scale = max(available / total, 0.4)
            widths = widths.map { max(56, $0 * scale) }
        }
        var x: CGFloat = 6
        for index in items.indices {
            let width = widths[index]
            let rect = NSRect(x: x, y: 3, width: width, height: max(bounds.height - 4, 0))
            tabRects.append(rect)
            closeRects.append(NSRect(x: rect.maxX - closeWidth - 2, y: rect.minY + 4, width: closeWidth, height: max(rect.height - 8, 0)))
            x += width + 2
        }
        newButtonRect = NSRect(x: min(x + 2, max(bounds.width - 28, 0)), y: 4, width: 24, height: max(bounds.height - 8, 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.statusBackground.setFill()
        bounds.fill()

        Theme.statusBorder.setStroke()
        let separator = NSBezierPath()
        separator.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        separator.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        separator.lineWidth = 1
        separator.stroke()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        for (index, title) in items.enumerated() where index < tabRects.count {
            let rect = tabRects[index]
            let selected = index == selectedIndex
            if selected {
                Theme.currentRowBackground.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
                Theme.accent.setFill()
                let underline = NSRect(x: rect.minX + 10, y: rect.maxY - 3, width: max(rect.width - 20, 0), height: 2)
                NSBezierPath(roundedRect: underline, xRadius: 1, yRadius: 1).fill()
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: titleFont(selected: selected),
                .foregroundColor: selected ? Theme.textColor : Theme.secondaryTextColor,
                .paragraphStyle: paragraph
            ]
            let textRect = NSRect(x: rect.minX + 10, y: rect.midY - 8, width: max(rect.width - 20 - closeWidth, 0), height: 16)
            (title as NSString).draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)

            let closeRect = closeRects[index]
            let closeText = "×" as NSString
            let closeAttributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: Theme.secondaryTextColor
            ]
            let closeSize = closeText.size(withAttributes: closeAttributes)
            closeText.draw(at: NSPoint(x: closeRect.midX - closeSize.width / 2, y: closeRect.midY - closeSize.height / 2), withAttributes: closeAttributes)
        }

        if !newButtonRect.isEmpty {
            let plus = "+" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 17, weight: .regular),
                .foregroundColor: Theme.secondaryTextColor
            ]
            let size = plus.size(withAttributes: attributes)
            plus.draw(at: NSPoint(x: newButtonRect.midX - size.width / 2, y: newButtonRect.midY - size.height / 2), withAttributes: attributes)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for index in tabRects.indices {
            addCursorRect(tabRects[index], cursor: .pointingHand)
            addCursorRect(closeRects[index], cursor: .pointingHand)
        }
        if !newButtonRect.isEmpty {
            addCursorRect(newButtonRect, cursor: .pointingHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        handleClick(at: convert(event.locationInWindow, from: nil))
    }

    /// Shared by mouse clicks and tests.
    func handleClick(at point: NSPoint) {
        for index in tabRects.indices where tabRects[index].contains(point) {
            if closeRects[index].contains(point) {
                onClose?(index)
            } else {
                onSelect?(index)
            }
            return
        }
        if !newButtonRect.isEmpty, newButtonRect.contains(point) {
            onNew?()
        }
    }

    // MARK: - Testing helpers

    var selectedIndexForTesting: Int { selectedIndex }
    var itemsForTesting: [String] { items }

    func tabCenterForTesting(_ index: Int) -> NSPoint {
        guard index >= 0, index < tabRects.count else { return .zero }
        return NSPoint(x: tabRects[index].minX + 16, y: tabRects[index].midY)
    }

    func closeCenterForTesting(_ index: Int) -> NSPoint {
        guard index >= 0, index < closeRects.count else { return .zero }
        return NSPoint(x: closeRects[index].midX, y: closeRects[index].midY)
    }

    var newButtonCenterForTesting: NSPoint {
        NSPoint(x: newButtonRect.midX, y: newButtonRect.midY)
    }
}
