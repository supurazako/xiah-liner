import AppKit
import XiahLinerEditor

final class PromptTextField: NSTextField {
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Bottom bar of the window: which-key popup, command/search prompt, and the status line
/// (mode badge + hints + messages). It is the main surface for learning Vim keys.
final class StatusBarView: NSView, NSTextFieldDelegate {

    private let rootStack = NSStackView()
    private let whichKeyBox = NSView()
    private let whichKeyStack = NSStackView()
    private let promptContainer = NSView()
    private let promptPrefixLabel = NSTextField(labelWithString: ":")
    private let promptField = PromptTextField()
    private let statusRow = NSStackView()
    private let modeLabel = NSTextField(labelWithString: "NORMAL")
    private let positionLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")

    private var promptCommit: ((String) -> Void)?
    private var promptCancel: (() -> Void)?
    private var messageClearWorkItem: DispatchWorkItem?
    /// Called when the bar needs more or less height (which-key popup / prompt shown or hidden).
    var onContentHeightChange: (() -> Void)?
    /// Returns completion candidates for the current prompt text (used by Tab in the `:` prompt).
    var completionProvider: ((String) -> [String])?

    /// Height required by the current content (status row only, or with which-key / prompt rows).
    var preferredHeight: CGFloat {
        max(28, fittingSize.height)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.statusBackground.setFill()
        bounds.fill()
        Theme.statusBorder.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 0, y: bounds.height - 0.5))
        line.line(to: NSPoint(x: bounds.width, y: bounds.height - 0.5))
        line.lineWidth = 1
        line.stroke()
    }

    // MARK: - Setup

    private func setup() {
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        // which-key box
        whichKeyStack.orientation = .vertical
        whichKeyStack.alignment = .leading
        whichKeyStack.spacing = 3
        whichKeyStack.translatesAutoresizingMaskIntoConstraints = false
        whichKeyBox.addSubview(whichKeyStack)
        whichKeyBox.isHidden = true

        // prompt container
        promptContainer.translatesAutoresizingMaskIntoConstraints = false
        promptContainer.isHidden = true
        promptPrefixLabel.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .bold)
        promptPrefixLabel.textColor = Theme.accent
        promptPrefixLabel.alignment = .center
        promptPrefixLabel.translatesAutoresizingMaskIntoConstraints = false
        promptPrefixLabel.widthAnchor.constraint(equalToConstant: 18).isActive = true

        promptField.font = NSFont.systemFont(ofSize: 13)
        promptField.isBordered = false
        promptField.isBezeled = false
        promptField.drawsBackground = true
        promptField.backgroundColor = NSColor.textBackgroundColor
        promptField.focusRingType = .none
        promptField.lineBreakMode = .byTruncatingHead
        promptField.usesSingleLineMode = true
        promptField.cell?.wraps = false
        promptField.cell?.isScrollable = true
        promptField.delegate = self
        promptField.translatesAutoresizingMaskIntoConstraints = false
        promptField.heightAnchor.constraint(equalToConstant: 22).isActive = true
        promptField.onCancel = { [weak self] in self?.cancelPrompt() }

        let promptRow = NSStackView(views: [promptPrefixLabel, promptField])
        promptRow.orientation = .horizontal
        // Align the ":" prefix and the input text on the same text baseline.
        promptRow.alignment = .firstBaseline
        promptRow.spacing = 4
        promptRow.translatesAutoresizingMaskIntoConstraints = false
        promptContainer.addSubview(promptRow)

        // status row
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 10
        statusRow.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        modeLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        modeLabel.textColor = .white
        modeLabel.alignment = .center
        modeLabel.wantsLayer = true
        modeLabel.layer?.cornerRadius = 4
        modeLabel.layer?.masksToBounds = true
        modeLabel.translatesAutoresizingMaskIntoConstraints = false
        modeLabel.widthAnchor.constraint(equalToConstant: 62).isActive = true
        modeLabel.heightAnchor.constraint(equalToConstant: 18).isActive = true

        positionLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        positionLabel.textColor = Theme.secondaryTextColor
        positionLabel.lineBreakMode = .byClipping
        positionLabel.setContentHuggingPriority(.required, for: .horizontal)
        positionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        positionLabel.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.font = Theme.smallFont
        hintLabel.textColor = Theme.secondaryTextColor
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        hintLabel.setContentHuggingPriority(.init(250), for: .horizontal)
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        spacer.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.font = NSFont.systemFont(ofSize: 12)
        messageLabel.textColor = Theme.textColor
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.alignment = .right
        messageLabel.setContentCompressionResistancePriority(.init(750), for: .horizontal)
        messageLabel.setContentHuggingPriority(.init(750), for: .horizontal)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        statusRow.addArrangedSubview(modeLabel)
        statusRow.addArrangedSubview(positionLabel)
        statusRow.addArrangedSubview(hintLabel)
        statusRow.addArrangedSubview(spacer)
        statusRow.addArrangedSubview(messageLabel)

        rootStack.addArrangedSubview(whichKeyBox)
        rootStack.addArrangedSubview(promptContainer)
        rootStack.addArrangedSubview(statusRow)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            whichKeyBox.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            whichKeyStack.leadingAnchor.constraint(equalTo: whichKeyBox.leadingAnchor, constant: 12),
            whichKeyStack.trailingAnchor.constraint(lessThanOrEqualTo: whichKeyBox.trailingAnchor, constant: -12),
            whichKeyStack.topAnchor.constraint(equalTo: whichKeyBox.topAnchor, constant: 8),
            whichKeyStack.bottomAnchor.constraint(equalTo: whichKeyBox.bottomAnchor, constant: -2),

            promptContainer.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            promptRow.leadingAnchor.constraint(equalTo: promptContainer.leadingAnchor, constant: 10),
            promptRow.trailingAnchor.constraint(equalTo: promptContainer.trailingAnchor, constant: -10),
            promptRow.topAnchor.constraint(equalTo: promptContainer.topAnchor, constant: 6),
            promptRow.bottomAnchor.constraint(equalTo: promptContainer.bottomAnchor, constant: -6),

            statusRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            statusRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
        ])

        setMode(.normal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    // MARK: - Mode / hints / messages

    func setMode(_ mode: EditorMode) {
        modeLabel.stringValue = mode.rawValue
        let color = Theme.modeColors[mode.rawValue] ?? NSColor.systemGray
        modeLabel.layer?.backgroundColor = color.cgColor
        switch mode {
        case .normal:
            hintLabel.stringValue = "i 編集 · Enter 新規 · Tab 字下げ · : コマンド · / 検索 · ? ヘルプ"
        case .insert:
            hintLabel.stringValue = "Esc / jj NORMAL · Tab 字下げ · Shift+Enter 改行 · Cmd+Enter チェック · Cmd+V 画像"
        case .visual:
            hintLabel.stringValue = "j/k 選択 · d 削除 · y コピー · Esc 解除"
        }
    }

    /// Vim-ruler style cursor position readout (node index / total and caret column).
    func setPosition(_ text: String) {
        positionLabel.stringValue = text
    }

    func showMessage(_ text: String) {
        messageClearWorkItem?.cancel()
        messageLabel.stringValue = text
        let work = DispatchWorkItem { [weak self] in
            self?.messageLabel.stringValue = ""
        }
        messageClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: work)
    }

    // MARK: - which-key

    func showPending(prefix: String?, hints: [KeyHint]) {
        guard let prefix, !hints.isEmpty else {
            if !whichKeyBox.isHidden {
                whichKeyBox.isHidden = true
                onContentHeightChange?()
            }
            return
        }
        for view in whichKeyStack.arrangedSubviews {
            whichKeyStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let displayPrefix = prefix.lowercased() == "ctrl+w" ? "Ctrl+w" : prefix
        let header = NSTextField(labelWithString: "「\(displayPrefix)」に続けて押せるキー（Esc で取消）")
        header.font = NSFont.boldSystemFont(ofSize: 11)
        header.textColor = Theme.secondaryTextColor
        whichKeyStack.addArrangedSubview(header)

        for hint in hints {
            let keyLabel = NSTextField(labelWithString: hint.keys)
            keyLabel.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)
            keyLabel.textColor = Theme.accent
            keyLabel.translatesAutoresizingMaskIntoConstraints = false
            keyLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true

            let titleLabel = NSTextField(labelWithString: hint.title)
            titleLabel.font = NSFont.systemFont(ofSize: 12)
            titleLabel.textColor = Theme.textColor
            titleLabel.lineBreakMode = .byTruncatingTail

            let detailLabel = NSTextField(labelWithString: hint.detail)
            detailLabel.font = NSFont.systemFont(ofSize: 11)
            detailLabel.textColor = Theme.secondaryTextColor
            detailLabel.lineBreakMode = .byTruncatingTail
            detailLabel.setContentCompressionResistancePriority(.init(250), for: .horizontal)

            let row = NSStackView(views: [keyLabel, titleLabel, detailLabel])
            row.orientation = .horizontal
            row.alignment = .firstBaseline
            row.spacing = 8
            whichKeyStack.addArrangedSubview(row)
        }
        whichKeyBox.isHidden = false
        onContentHeightChange?()
    }

    // MARK: - Prompt

    func beginPrompt(
        prefix: String,
        initialText: String,
        onSubmit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        promptCommit = onSubmit
        promptCancel = onCancel
        promptPrefixLabel.stringValue = prefix
        promptField.placeholderString = prefix == ":" ? "コマンド（cd / e / pwd / vsplit / w / q / help）" : "検索語を入力して Enter"
        promptContainer.isHidden = false
        showPending(prefix: nil, hints: [])
        onContentHeightChange?()
        window?.makeFirstResponder(promptField)
        setPromptText(initialText)
        promptField.selectText(nil)
    }

    /// Cancels the prompt if it is open (e.g. when switching tabs with Cmd+1..9).
    func dismissPromptIfNeeded() {
        if !promptContainer.isHidden {
            cancelPrompt()
        }
    }

    func endPrompt() {
        let wasVisible = !promptContainer.isHidden
        if let editor = promptField.currentEditor() as? NSTextView {
            editor.string = ""
        }
        promptContainer.isHidden = true
        promptField.stringValue = ""
        promptCommit = nil
        promptCancel = nil
        if wasVisible { onContentHeightChange?() }
    }

    private var currentPromptText: String {
        if let editor = promptField.currentEditor() as? NSTextView {
            return editor.string
        }
        return promptField.stringValue
    }

    private func setPromptText(_ text: String) {
        promptField.stringValue = text
        if let editor = promptField.currentEditor() as? NSTextView {
            editor.string = text
            editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }

    private func commitPrompt() {
        let text = currentPromptText
        let commit = promptCommit
        endPrompt()
        commit?(text)
    }

    private func cancelPrompt() {
        let cancel = promptCancel
        endPrompt()
        cancel?()
    }

    private func completePrompt(backward: Bool) {
        let current = currentPromptText
        guard let candidates = completionProvider?(current), !candidates.isEmpty else {
            NSSound.beep()
            return
        }
        let next: String
        if let index = candidates.firstIndex(of: current) {
            let offset = backward ? -1 : 1
            next = candidates[(index + offset + candidates.count) % candidates.count]
        } else if candidates.count == 1 {
            next = candidates[0]
        } else {
            next = candidates.first(where: { $0.lowercased().hasPrefix(current.lowercased()) && $0 != current }) ?? candidates[0]
        }
        setPromptText(next)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitPrompt()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelPrompt()
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            completePrompt(backward: false)
            return true
        }
        if commandSelector == Selector(("insertBacktab:")) {
            completePrompt(backward: true)
            return true
        }
        return false
    }

    // MARK: - Testing accessors

    var modeTextForTesting: String { modeLabel.stringValue }
    var positionTextForTesting: String { positionLabel.stringValue }
    var messageTextForTesting: String { messageLabel.stringValue }
    var hintTextForTesting: String { hintLabel.stringValue }
    var isWhichKeyVisibleForTesting: Bool { !whichKeyBox.isHidden }
    var whichKeyTextForTesting: [String] {
        whichKeyStack.arrangedSubviews.map { view in
            if let label = view as? NSTextField { return label.stringValue }
            if let row = view as? NSStackView {
                return row.arrangedSubviews.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: " | ")
            }
            return ""
        }
    }
    var isPromptVisibleForTesting: Bool { !promptContainer.isHidden }
    var promptPrefixForTesting: String { promptPrefixLabel.stringValue }
    var promptFieldForTesting: NSTextField { promptField }
    var promptTextForTesting: String { currentPromptText }

    func typePromptForTesting(_ text: String) {
        setPromptText(text)
    }

    func completePromptForTesting() {
        _ = control(promptField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertTab(_:)))
    }

    func submitPromptForTesting(_ text: String) {
        setPromptText(text)
        commitPrompt()
    }

    func submitCurrentPromptForTesting() {
        commitPrompt()
    }

    func cancelPromptForTesting() {
        cancelPrompt()
    }
}
