import AppKit
import XiahLinerCore

final class SidebarItem: NSObject {
    enum Content {
        case folder(FolderNode)
        case document(DocumentRef)
    }

    let content: Content
    let children: [SidebarItem]

    init(content: Content, children: [SidebarItem] = []) {
        self.content = content
        self.children = children
    }

    var title: String {
        switch content {
        case .folder(let folder): return folder.name
        case .document(let document): return document.name
        }
    }

    var isFolder: Bool {
        if case .folder = content { return true }
        return false
    }
}

/// Left sidebar: the workspace folder tree with `.md` documents.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    var onOpenDocument: ((DocumentRef) -> Void)?

    private let outlineView = NSOutlineView()
    private let scrollView = NSScrollView()
    private var rootItems: [SidebarItem] = []

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 700))
        view = root

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.title = "ドキュメント"
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.rowHeight = 22
        outlineView.indentationPerLevel = 12
        outlineView.style = .sourceList
        outlineView.allowsEmptySelection = true
        outlineView.allowsMultipleSelection = false
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.autoresizesOutlineColumn = true

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 4),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    func reload(workspace: Workspace) {
        let tree = workspace.folderTree()
        var items: [SidebarItem] = tree.folders.map { folderItem($0) }
        items.append(contentsOf: tree.documents.map { SidebarItem(content: .document($0)) })
        rootItems = items
        outlineView.reloadData()
        for item in rootItems where item.isFolder {
            outlineView.expandItem(item, expandChildren: true)
        }
    }

    private func folderItem(_ folder: FolderNode) -> SidebarItem {
        var children: [SidebarItem] = folder.folders.map { folderItem($0) }
        children.append(contentsOf: folder.documents.map { SidebarItem(content: .document($0)) })
        return SidebarItem(content: .folder(folder), children: children)
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item = item as? SidebarItem else { return rootItems.count }
        return item.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let item = item as? SidebarItem else { return rootItems[index] }
        return item.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let item = item as? SidebarItem else { return false }
        return !item.children.isEmpty
    }

    // MARK: - NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? SidebarItem else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("SidebarCell")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            let textField = NSTextField(labelWithString: "")
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = NSFont.systemFont(ofSize: 13)
            textField.lineBreakMode = .byTruncatingTail
            cell.addSubview(imageView)
            cell.addSubview(textField)
            cell.imageView = imageView
            cell.textField = textField
            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 16),
                imageView.heightAnchor.constraint(equalToConstant: 16),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 5),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        cell.textField?.stringValue = item.title
        let symbol = item.isFolder ? "folder" : "doc.text"
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = item.isFolder ? NSColor.controlAccentColor : NSColor.secondaryLabelColor
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outlineView.selectedRow
        guard row >= 0, let item = outlineView.item(atRow: row) as? SidebarItem else { return }
        if case .document(let document) = item.content {
            outlineView.deselectRow(row)
            onOpenDocument?(document)
        }
    }
}
