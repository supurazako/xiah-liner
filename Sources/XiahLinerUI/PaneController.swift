import AppKit
import XiahLinerCore
import XiahLinerEditor

/// One split pane: a breadcrumb bar on top and either an outline editor or the help cheatsheet.
final class PaneController: NSViewController {

    let breadcrumbLabel = NSTextField(labelWithString: "")
    private let breadcrumbBar = NSView()
    private let contentContainer = NSView()
    private(set) var editor: OutlineEditorView?
    private(set) var helpView: HelpPaneView?

    init(editor: OutlineEditorView) {
        self.editor = editor
        super.init(nibName: nil, bundle: nil)
    }

    init(helpView: HelpPaneView) {
        self.helpView = helpView
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))
        self.view = root

        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(breadcrumbBar)
        root.addSubview(contentContainer)

        breadcrumbLabel.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbLabel.font = NSFont.systemFont(ofSize: 11)
        breadcrumbLabel.textColor = Theme.secondaryTextColor
        breadcrumbLabel.lineBreakMode = .byTruncatingMiddle
        breadcrumbLabel.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        breadcrumbBar.addSubview(breadcrumbLabel)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbBar.addSubview(separator)

        NSLayoutConstraint.activate([
            breadcrumbBar.topAnchor.constraint(equalTo: root.topAnchor),
            breadcrumbBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            breadcrumbBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            breadcrumbBar.heightAnchor.constraint(equalToConstant: 26),

            breadcrumbLabel.leadingAnchor.constraint(equalTo: breadcrumbBar.leadingAnchor, constant: 14),
            breadcrumbLabel.trailingAnchor.constraint(lessThanOrEqualTo: breadcrumbBar.trailingAnchor, constant: -12),
            breadcrumbLabel.centerYAnchor.constraint(equalTo: breadcrumbBar.centerYAnchor),

            separator.leadingAnchor.constraint(equalTo: breadcrumbBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: breadcrumbBar.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: breadcrumbBar.bottomAnchor),

            contentContainer.topAnchor.constraint(equalTo: breadcrumbBar.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        if let content: NSView = editor ?? helpView {
            content.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                content.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
            ])
        }
    }

    func updateBreadcrumb(_ text: String) {
        breadcrumbLabel.stringValue = text
    }

    func focus() {
        if let editor {
            // An editor must be in NORMAL mode before its container view takes focus; otherwise
            // the text view would not be first responder and typing / Esc would stop working.
            if editor.mode != .normal {
                editor.endEditingModes()
            }
            editor.focus()
        } else if let helpView {
            helpView.focus()
        }
    }
}
