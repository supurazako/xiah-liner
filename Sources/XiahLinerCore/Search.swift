import Foundation

/// Simple in-document search used by `/`, `?`, `n`, `N`.
public enum DocumentSearch {

    /// Searchable plain text of a node.
    public static func plainText(for node: Node) -> String {
        switch node.kind {
        case .bullet:
            return Node.plainText(from: node.text)
        case .codeBlock(let block):
            return block.content
        case .table(let table):
            return ([table.header] + table.rows).flatMap { $0 }.joined(separator: " ")
        case .raw(let text):
            return text
        }
    }

    /// IDs of nodes containing `query`, in document order.
    public static func matchingNodeIDs(query: String, in document: OutlineDocument) -> [UUID] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return document.allNodes()
            .filter { plainText(for: $0).localizedCaseInsensitiveContains(trimmed) }
            .map(\.id)
    }

    /// First case-insensitive occurrence of `query` in `text`.
    public static func firstMatchRange(query: String, in text: String) -> Range<String.Index>? {
        guard !query.isEmpty else { return nil }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: nil, locale: nil)
    }
}
