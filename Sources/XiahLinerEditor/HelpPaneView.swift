import AppKit

/// Read-only cheatsheet pane opened by `?` or `:help`. It stays open while you try keys
/// in the editor, which is the main "learn Vim while using it" surface.
public final class HelpPaneView: NSView {

    private let helpTextView = HelpTextView(frame: .zero)
    public var textView: NSTextView { helpTextView }
    /// Called when Esc is pressed while the help pane has focus.
    public var onClose: (() -> Void)?
    private let scrollView = NSScrollView()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setup() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = helpTextView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 20, height: 18)
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textStorage?.setAttributedString(HelpPaneView.buildCheatsheet())
        textView.onEscape = { [weak self] in self?.onClose?() }
        scrollView.documentView = textView
        addSubview(scrollView)
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        textView.frame.size.width = scrollView.contentSize.width
    }

    public func focus() {
        window?.makeFirstResponder(textView)
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    // MARK: - Cheatsheet content

    public static func buildCheatsheet() -> NSAttributedString {
        let result = NSMutableAttributedString()

        func append(_ string: String, attributes: [NSAttributedString.Key: Any]) {
            result.append(NSAttributedString(string: string, attributes: attributes))
        }

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 4
        append("XiahLiner キー一覧\n", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 20),
            .foregroundColor: Theme.textColor,
            .paragraphStyle: titleStyle
        ])

        let introStyle = NSMutableParagraphStyle()
        introStyle.lineSpacing = 3
        introStyle.paragraphSpacing = 14
        append(
            "NORMAL モードのキーです。`z` `g` `d` `y` `Ctrl+w` などのプレフィックスを押すと、続けられるキーが画面下に表示されます。分からないキーを押しても壊れません。\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: Theme.secondaryTextColor,
                .paragraphStyle: introStyle
            ]
        )

        let headingStyle = NSMutableParagraphStyle()
        headingStyle.paragraphSpacingBefore = 12
        headingStyle.paragraphSpacing = 5
        let entryStyle = NSMutableParagraphStyle()
        entryStyle.lineSpacing = 3
        entryStyle.paragraphSpacing = 3
        entryStyle.tabStops = [NSTextTab(textAlignment: .left, location: 150)]
        entryStyle.headIndent = 150
        entryStyle.firstLineHeadIndent = 0

        for category in Keymap.categories {
            let entries = Keymap.entries(in: category)
            guard !entries.isEmpty else { continue }
            append("\(category)\n", attributes: [
                .font: NSFont.boldSystemFont(ofSize: 15),
                .foregroundColor: Theme.textColor,
                .paragraphStyle: headingStyle
            ])
            for entry in entries {
                append(entry.keys, attributes: [
                    .font: Theme.smallBoldFont,
                    .foregroundColor: Theme.accent,
                    .paragraphStyle: entryStyle
                ])
                append("\t\(entry.title)", attributes: [
                    .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: Theme.textColor,
                    .paragraphStyle: entryStyle
                ])
                if !entry.detail.isEmpty {
                    append(" — \(entry.detail)", attributes: [
                        .font: NSFont.systemFont(ofSize: 12),
                        .foregroundColor: Theme.secondaryTextColor,
                        .paragraphStyle: entryStyle
                    ])
                }
                append("\n", attributes: [.paragraphStyle: entryStyle])
            }
        }

        // Footer: command names.
        let commandStyle = entryStyle.mutableCopy() as! NSMutableParagraphStyle
        commandStyle.paragraphSpacingBefore = 12
        append("コマンド（: に続けて入力）\n", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 15),
            .foregroundColor: Theme.textColor,
            .paragraphStyle: commandStyle
        ])
        for command in Keymap.commands {
            append(":\(command.name)", attributes: [
                .font: Theme.smallBoldFont,
                .foregroundColor: Theme.accent,
                .paragraphStyle: entryStyle
            ])
            append("\t\(command.detail)\n", attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: Theme.textColor,
                .paragraphStyle: entryStyle
            ])
        }

        return result
    }
}

/// Help text view that closes the help pane on Esc (so the pane can be dismissed without the mouse).
private final class HelpTextView: NSTextView {
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}
