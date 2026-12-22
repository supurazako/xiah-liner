import Foundation

public struct ResolvedTarget: Equatable, Sendable {
    public var documentURL: URL
    public var nodeID: UUID?

    public init(documentURL: URL, nodeID: UUID?) {
        self.documentURL = documentURL
        self.nodeID = nodeID
    }
}

/// Resolves the filesystem-like paths used by `:cd`, `:e`, `:vsplit`, and the breadcrumb.
///
/// A path looks like `/work/article/主張/根拠1`:
/// - the longest prefix that matches a document (`work/article.md`) selects the file,
/// - the remaining components select descendant nodes by their visible title.
public enum PathResolver {

    public static func split(_ path: String) -> [String] {
        path.split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func sanitizeTitle(_ title: String) -> String {
        title.replacingOccurrences(of: "/", with: "∕")
    }

    /// Human readable path shown in the breadcrumb and returned by `:pwd`.
    public static func displayPath(documentRelativePath: String, document: OutlineDocument?, nodeID: UUID?) -> String {
        var components: [String] = [documentRelativePath]
        if let nodeID, let document {
            components.append(contentsOf: document.lineage(of: nodeID).map { sanitizeTitle($0.displayTitle) })
        }
        return "/" + components.filter { !$0.isEmpty }.joined(separator: "/")
    }

    /// Resolves a path typed by the user.
    ///
    /// - Parameters:
    ///   - rawPath: The path as typed (leading `/` optional).
    ///   - workspace: Workspace used to find documents.
    ///   - documents: Current list of documents in the workspace.
    ///   - currentDocumentURL: Document shown in the active pane (for relative paths).
    ///   - currentDocument: Parsed document of the active pane.
    ///   - zoomNodeID: Current zoom root (nil = document root).
    public static func resolve(
        _ rawPath: String,
        workspace: Workspace,
        documents: [DocumentRef],
        currentDocumentURL: URL?,
        currentDocument: OutlineDocument?,
        zoomNodeID: UUID?
    ) -> ResolvedTarget? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = split(trimmed)
        let isAbsolute = trimmed.hasPrefix("/")

        // "/" -> root of the current document.
        if segments.isEmpty {
            guard isAbsolute, let currentDocumentURL else { return nil }
            return ResolvedTarget(documentURL: currentDocumentURL, nodeID: nil)
        }

        // Relative paths first resolve against the current zoom scope.
        if !isAbsolute, let currentDocumentURL, let currentDocument {
            if let nodeID = findNode(in: currentDocument, from: zoomNodeID, titles: segments) {
                return ResolvedTarget(documentURL: currentDocumentURL, nodeID: nodeID)
            }
            if zoomNodeID != nil, let nodeID = findNode(in: currentDocument, from: nil, titles: segments) {
                return ResolvedTarget(documentURL: currentDocumentURL, nodeID: nodeID)
            }
        }

        // Then try to interpret a prefix of the path as a document.
        let candidates = documentCandidates(for: segments, documents: documents)
        for candidate in candidates {
            let remaining = Array(segments.dropFirst(candidate.matchLength))
            let document: OutlineDocument
            if let currentDocumentURL, currentDocumentURL.standardizedFileURL == candidate.document.url.standardizedFileURL, let currentDocument {
                document = currentDocument
            } else {
                document = loadDocument(at: candidate.document.url)
            }
            if remaining.isEmpty {
                return ResolvedTarget(documentURL: candidate.document.url, nodeID: nil)
            }
            if let nodeID = findNode(in: document, from: nil, titles: remaining) {
                return ResolvedTarget(documentURL: candidate.document.url, nodeID: nodeID)
            }
        }
        return nil
    }

    // MARK: - Node lookup

    /// Walks down the tree matching each title against a child's display title.
    /// Exact (case-insensitive) matches win; otherwise a unique prefix match is accepted.
    public static func findNode(in document: OutlineDocument, from startNodeID: UUID?, titles: [String]) -> UUID? {
        var currentID = startNodeID
        if titles.isEmpty {
            return startNodeID
        }
        for title in titles {
            let children: [Node]
            if let currentID {
                guard let parent = document.node(id: currentID) else { return nil }
                children = parent.children
            } else {
                children = document.nodes
            }
            let lowered = title.lowercased()
            let exact = children.filter { $0.displayTitle.lowercased() == lowered }
            if exact.count == 1 {
                currentID = exact[0].id
                continue
            }
            if exact.count > 1 { return nil }
            let prefix = children.filter { $0.displayTitle.lowercased().hasPrefix(lowered) }
            if prefix.count == 1 {
                currentID = prefix[0].id
                continue
            }
            return nil
        }
        return currentID
    }

    // MARK: - Private

    private struct DocumentCandidate {
        var document: DocumentRef
        var matchLength: Int
    }

    private static func documentCandidates(for segments: [String], documents: [DocumentRef]) -> [DocumentCandidate] {
        let nameCounts = Dictionary(grouping: documents, by: { $0.name.lowercased() }).mapValues { $0.count }
        var candidates: [DocumentCandidate] = []
        for document in documents {
            let full = document.relativePath.split(separator: "/").map { String($0).lowercased() }
            if full.count <= segments.count, Array(segments.prefix(full.count)).map({ $0.lowercased() }) == full {
                candidates.append(DocumentCandidate(document: document, matchLength: full.count))
                continue
            }
            let loweredName = document.name.lowercased()
            if nameCounts[loweredName] == 1, segments[0].lowercased() == loweredName {
                candidates.append(DocumentCandidate(document: document, matchLength: 1))
            }
        }
        // Longest (most specific) document match first.
        return candidates.sorted { $0.matchLength > $1.matchLength }
    }

    private static func loadDocument(at url: URL) -> OutlineDocument {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return MarkdownDocument.parse(text)
    }
}
