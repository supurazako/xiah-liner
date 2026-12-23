import Foundation

/// One item in an outline tree.
///
/// `Node` is a value type: the whole document is a plain tree of values, which makes
/// undo/redo a matter of keeping snapshots and makes the Markdown parser/serializer
/// easy to test.
public struct Node: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A normal bullet. `checkbox == nil` means a plain bullet, otherwise it is a task.
        case bullet(checkbox: Bool?)
        /// A fenced code block. When `filePath` is set the block is a live view of that file.
        case codeBlock(CodeBlock)
        /// A pipe table (Markdown table) rendered as a grid. Read-only for now.
        case table(Table)
        /// Any line(s) the outliner does not understand. Preserved verbatim.
        case raw(String)
    }

    public enum ColumnAlignment: String, Equatable, Sendable, Codable {
        case left
        case center
        case right
    }

    public struct Table: Equatable, Sendable {
        public var header: [String]
        public var alignments: [ColumnAlignment]
        public var rows: [[String]]

        public init(header: [String] = [], alignments: [ColumnAlignment] = [], rows: [[String]] = []) {
            self.header = header
            self.alignments = alignments
            self.rows = rows
        }

        public var columnCount: Int {
            max(header.count, rows.map(\.count).max() ?? 0, alignments.count)
        }

        public func alignment(forColumn index: Int) -> ColumnAlignment {
            index < alignments.count ? alignments[index] : .left
        }
    }

    public struct CodeBlock: Equatable, Sendable {
        public var language: String
        /// Path relative to the Markdown file that contains this block.
        public var filePath: String?
        /// The text shown when `filePath` is nil, or the last snapshot when it is set.
        public var content: String

        public init(language: String = "", filePath: String? = nil, content: String = "") {
            self.language = language
            self.filePath = filePath
            self.content = content
        }
    }

    public var id: UUID
    public var kind: Kind
    /// Inline Markdown for bullets, content for code blocks, raw text for raw blocks.
    public var text: String
    public var children: [Node]
    /// View state only. Never written to Markdown.
    public var isFolded: Bool

    public init(
        id: UUID = UUID(),
        kind: Kind = .bullet(checkbox: nil),
        text: String = "",
        children: [Node] = [],
        isFolded: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.children = children
        self.isFolded = isFolded
    }

    // MARK: - Convenience accessors

    public var isBullet: Bool {
        if case .bullet = kind { return true }
        return false
    }

    public var isCodeBlock: Bool {
        if case .codeBlock = kind { return true }
        return false
    }

    /// Number of nodes in this subtree, including this node.
    public var subtreeCount: Int {
        var total = 1
        for child in children { total += child.subtreeCount }
        return total
    }

    /// Deep copy with fresh IDs (used when pasting a subtree that may come from this document).
    public func withNewIDs() -> Node {
        var copy = self
        copy.id = UUID()
        copy.children = children.map { $0.withNewIDs() }
        return copy
    }

    public var checkbox: Bool? {
        get {
            if case .bullet(let value) = kind { return value }
            return nil
        }
        set {
            if case .bullet = kind { kind = .bullet(checkbox: newValue) }
        }
    }

    public var codeBlock: CodeBlock? {
        get {
            if case .codeBlock(let block) = kind { return block }
            return nil
        }
        set {
            if let newValue { kind = .codeBlock(newValue) }
        }
    }

    public var table: Table? {
        get {
            if case .table(let table) = kind { return table }
            return nil
        }
        set {
            if let newValue { kind = .table(newValue) }
        }
    }

    /// First line of the node as human readable plain text (for breadcrumbs, `:cd`, etc.).
    public var displayTitle: String {
        switch kind {
        case .bullet:
            let title = Node.plainText(from: text).split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let trimmed = title.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? "(無題)" : trimmed
        case .codeBlock(let block):
            if let path = block.filePath { return "code: \(path)" }
            return block.language.isEmpty ? "code" : "code: \(block.language)"
        case .table(let table):
            let columns = table.header.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if columns.isEmpty { return "表（\(table.rows.count)行）" }
            return "表: " + columns.joined(separator: " / ")
        case .raw:
            return "(raw)"
        }
    }

    /// Strips inline Markdown syntax so text can be used for titles and search.
    public static func plainText(from markdown: String) -> String {
        var result = markdown
        // Images (Markdown and HTML) -> alt text or placeholder.
        result = result.replacingOccurrences(
            of: #"!\[([^\]]*)\]\(([^)\s]+)\)"#,
            with: "$1",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"<img\b[^>]*>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Links -> label.
        result = result.replacingOccurrences(
            of: #"\[([^\]]+)\]\(([^)\s]+)\)"#,
            with: "$1",
            options: .regularExpression
        )
        // Emphasis markers.
        result = result.replacingOccurrences(of: #"(\*\*|__|~~|\*|_|`)"#, with: "", options: .regularExpression)
        return result
    }
}

// MARK: - OutlineDocument

/// A parsed Markdown document: an ordered forest of nodes.
public struct OutlineDocument: Equatable, Sendable {
    public var nodes: [Node]

    public init(nodes: [Node] = []) {
        self.nodes = nodes
    }

    // MARK: Lookup

    public func node(at path: [Int]) -> Node? {
        guard !path.isEmpty else { return nil }
        var current: [Node] = nodes
        var found: Node?
        for (offset, index) in path.enumerated() {
            guard index >= 0, index < current.count else { return nil }
            found = current[index]
            if offset < path.count - 1 {
                current = current[index].children
            }
        }
        return found
    }

    public func indexPath(of id: UUID) -> [Int]? {
        return nodes.indexPath(of: id)
    }

    public func node(id: UUID) -> Node? {
        guard let path = indexPath(of: id) else { return nil }
        return node(at: path)
    }

    /// Chain of nodes from the top-level ancestor down to and including `id`.
    public func lineage(of id: UUID) -> [Node] {
        guard let path = indexPath(of: id) else { return [] }
        var result: [Node] = []
        for length in 1...path.count {
            if let node = node(at: Array(path.prefix(length))) {
                result.append(node)
            }
        }
        return result
    }

    public func parentID(of id: UUID) -> UUID? {
        guard let path = indexPath(of: id), path.count >= 2 else { return nil }
        return node(at: Array(path.dropLast()))?.id
    }

    public var count: Int {
        var total = 0
        for node in nodes { total += node.subtreeCount }
        return total
    }

    // MARK: Mutation

    public mutating func update(at path: [Int], _ body: (inout Node) -> Void) {
        guard !path.isEmpty else { return }
        OutlineDocument.update(in: &nodes, path: path, body)
    }

    @discardableResult
    public mutating func update(id: UUID, _ body: (inout Node) -> Void) -> Bool {
        guard let path = indexPath(of: id) else { return false }
        update(at: path, body)
        return true
    }

    /// Inserts `node` at `path`. The last component is the index inside the parent's children
    /// (or the top level when the path has a single component).
    public mutating func insert(_ node: Node, at path: [Int]) {
        guard !path.isEmpty else { return }
        if path.count == 1 {
            let index = min(max(path[0], 0), nodes.count)
            nodes.insert(node, at: index)
        } else {
            let parentPath = Array(path.dropLast())
            let index = path.last ?? 0
            OutlineDocument.insertIntoChildren(in: &nodes, parentPath: parentPath, index: index, node: node)
        }
    }

    /// Inserts `node` as the first child of the node with `parentID` (or at the end when `atEnd` is true).
    public mutating func insert(_ node: Node, asChildOf parentID: UUID?, atEnd: Bool = true) {
        if let parentID {
            guard let parentPath = indexPath(of: parentID) else { return }
            let count = self.node(at: parentPath)?.children.count ?? 0
            insert(node, at: parentPath + [atEnd ? count : 0])
        } else {
            insert(node, at: [atEnd ? nodes.count : 0])
        }
    }

    @discardableResult
    public mutating func remove(at path: [Int]) -> Node? {
        guard !path.isEmpty else { return nil }
        if path.count == 1 {
            guard path[0] >= 0, path[0] < nodes.count else { return nil }
            return nodes.remove(at: path[0])
        }
        let parentPath = Array(path.dropLast())
        let index = path.last ?? 0
        return OutlineDocument.removeFromChildren(in: &nodes, parentPath: parentPath, index: index)
    }

    @discardableResult
    public mutating func remove(id: UUID) -> Node? {
        guard let path = indexPath(of: id) else { return nil }
        return remove(at: path)
    }

    /// Replaces the node with `id` by `transform`'s result.
    @discardableResult
    public mutating func replace(id: UUID, with transform: (Node) -> Node) -> Bool {
        guard let path = indexPath(of: id) else { return false }
        var copy = self
        let node = copy.remove(at: path)
        guard let node else { return false }
        copy.insert(transform(node), at: path)
        self = copy
        return true
    }

    // MARK: Traversal

    public struct VisibleNode: Equatable, Sendable {
        public let id: UUID
        public let path: [Int]
        public let node: Node
        /// Depth relative to the current view root (0 = top level of the view).
        public let depth: Int
        public let hasChildren: Bool
        public let isFolded: Bool
        public let parentID: UUID?
    }

    /// Flattens the visible part of the tree.
    ///
    /// - Parameter rootID: When set, the view is zoomed into that node: the node itself is
    ///   returned as the first (root) row at depth 0, followed by its visible descendants.
    ///   When nil, the whole document is returned.
    public func visibleNodes(under rootID: UUID? = nil) -> [VisibleNode] {
        var result: [VisibleNode] = []

        func visit(_ children: [Node], base: [Int], depth: Int, parent: UUID?) {
            for (index, node) in children.enumerated() {
                let path = base + [index]
                result.append(VisibleNode(
                    id: node.id,
                    path: path,
                    node: node,
                    depth: depth,
                    hasChildren: !node.children.isEmpty,
                    isFolded: node.isFolded,
                    parentID: parent
                ))
                if !node.isFolded && !node.children.isEmpty {
                    visit(node.children, base: path, depth: depth + 1, parent: node.id)
                }
            }
        }

        if let rootID {
            guard let path = indexPath(of: rootID), let root = node(at: path) else { return [] }
            result.append(VisibleNode(
                id: root.id,
                path: path,
                node: root,
                depth: 0,
                hasChildren: !root.children.isEmpty,
                isFolded: root.isFolded,
                parentID: parentID(of: rootID)
            ))
            if !root.isFolded && !root.children.isEmpty {
                visit(root.children, base: path, depth: 1, parent: root.id)
            }
            return result
        }

        visit(nodes, base: [], depth: 0, parent: nil)
        return result
    }

    /// All nodes in pre-order, including `rootID`'s subtree (or the whole document).
    public func allNodes(under rootID: UUID? = nil) -> [Node] {
        var roots = nodes
        if let rootID, let root = node(id: rootID) {
            roots = root.children
        }
        var result: [Node] = []
        func visit(_ nodes: [Node]) {
            for node in nodes {
                result.append(node)
                visit(node.children)
            }
        }
        visit(roots)
        return result
    }

    // MARK: - Private helpers

    private static func update(in nodes: inout [Node], path: [Int], _ body: (inout Node) -> Void) {
        guard let index = path.first, index >= 0, index < nodes.count else { return }
        if path.count == 1 {
            body(&nodes[index])
        } else {
            update(in: &nodes[index].children, path: Array(path.dropFirst()), body)
        }
    }

    private static func insertIntoChildren(in nodes: inout [Node], parentPath: [Int], index: Int, node: Node) {
        guard let first = parentPath.first, first >= 0, first < nodes.count else { return }
        if parentPath.count == 1 {
            let clamped = min(max(index, 0), nodes[first].children.count)
            nodes[first].children.insert(node, at: clamped)
        } else {
            insertIntoChildren(in: &nodes[first].children, parentPath: Array(parentPath.dropFirst()), index: index, node: node)
        }
    }

    private static func removeFromChildren(in nodes: inout [Node], parentPath: [Int], index: Int) -> Node? {
        guard let first = parentPath.first, first >= 0, first < nodes.count else { return nil }
        if parentPath.count == 1 {
            guard index >= 0, index < nodes[first].children.count else { return nil }
            return nodes[first].children.remove(at: index)
        }
        return removeFromChildren(in: &nodes[first].children, parentPath: Array(parentPath.dropFirst()), index: index)
    }
}

// MARK: - Array helpers

extension Array where Element == Node {
    /// Number of nodes in this subtree, including the receiver's elements and their descendants.
    var subtreeCount: Int {
        var total = 0
        for node in self { total += node.subtreeCount }
        return total
    }

    func indexPath(of id: UUID) -> [Int]? {
        for (index, node) in enumerated() {
            if node.id == id { return [index] }
            if let childPath = node.children.indexPath(of: id) {
                return [index] + childPath
            }
        }
        return nil
    }
}
