import Foundation

/// Round-trip friendly parser/serializer between an indented Markdown list and an `OutlineDocument`.
///
/// The dialect is deliberately small:
///
/// ```markdown
/// - Bullet with **inline** Markdown
///   - [ ] task
///   - [x] done task
///   - code child
///     ```swift file:../src/main.swift
///     let x = 1
///     ```
/// ```
///
/// Anything that is not a list item or a fenced code block is kept as a `.raw` node so that
/// hand-written Markdown is never destroyed by opening and saving it.
public enum MarkdownDocument {

    // MARK: - Parse

    public static func parse(_ text: String) -> OutlineDocument {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        var document = OutlineDocument()
        var stack: [(indent: Int, path: [Int])] = []
        var lastBullet: (indent: Int, path: [Int])?
        var rawBuffer: [String] = []

        func flushRaw() {
            guard !rawBuffer.isEmpty else { return }
            var buffer = rawBuffer
            while let first = buffer.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
                buffer.removeFirst()
            }
            while let last = buffer.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
                buffer.removeLast()
            }
            if !buffer.isEmpty {
                let joined = buffer.joined(separator: "\n")
                document.insert(Node(kind: .raw(joined), text: joined), at: [document.nodes.count])
            }
            rawBuffer.removeAll()
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let info = indentInfo(line[...])
            let rest = line[info.end...]

            // Blank line.
            if rest.isEmpty {
                if !rawBuffer.isEmpty { rawBuffer.append("") }
                lastBullet = nil
                index += 1
                continue
            }

            // 1. Fenced code block.
            if let fence = fenceInfo(rest) {
                flushRaw()
                var cursor = index + 1
                var contentLines: [String] = []
                while cursor < lines.count {
                    let candidate = lines[cursor]
                    let candidateInfo = indentInfo(candidate[...])
                    let candidateRest = candidate[candidateInfo.end...]
                    if candidateInfo.columns <= info.columns,
                       isClosingFence(candidateRest, char: fence.char, minCount: fence.count) {
                        break
                    }
                    contentLines.append(dedent(candidate, columns: info.columns))
                    cursor += 1
                }

                let parsedInfo = parseCodeInfo(fence.info)
                let content = contentLines.joined(separator: "\n")
                let block = Node.CodeBlock(language: parsedInfo.language, filePath: parsedInfo.filePath, content: content)
                let node = Node(kind: .codeBlock(block), text: content)

                while let top = stack.last, top.indent >= info.columns { stack.removeLast() }
                if let owner = stack.last {
                    let childCount = document.node(at: owner.path)?.children.count ?? 0
                    document.insert(node, at: owner.path + [childCount])
                } else {
                    document.insert(node, at: [document.nodes.count])
                }
                lastBullet = nil
                index = cursor < lines.count ? cursor + 1 : cursor
                continue
            }

            // 2. Bullet.
            if let content = bulletContent(rest) {
                flushRaw()
                while let top = stack.last, top.indent >= info.columns { stack.removeLast() }
                let parentPath = stack.last?.path ?? []
                let insertionIndex: Int
                if parentPath.isEmpty {
                    insertionIndex = document.nodes.count
                } else {
                    insertionIndex = document.node(at: parentPath)?.children.count ?? 0
                }
                let path = parentPath + [insertionIndex]
                let (checkbox, body) = parseCheckbox(content)
                document.insert(Node(kind: .bullet(checkbox: checkbox), text: body), at: path)
                stack.append((info.columns, path))
                lastBullet = (info.columns, path)
                index += 1
                continue
            }

            // 3. Continuation line of the previous bullet (line break inside a node).
            if let last = lastBullet, info.columns >= last.indent + 2 {
                let continuation = String(rest).trimmingCharacters(in: .whitespaces)
                document.update(at: last.path) { node in
                    node.text += (node.text.isEmpty ? "" : "\n") + continuation
                }
                index += 1
                continue
            }

            // 4. Anything else: keep verbatim as raw text.
            if rawBuffer.isEmpty { lastBullet = nil }
            rawBuffer.append(line)
            index += 1
        }
        flushRaw()
        return document
    }

    // MARK: - Serialize

    public static func serialize(_ document: OutlineDocument) -> String {
        var lines: [String] = []

        func write(_ node: Node, depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            switch node.kind {
            case .bullet(let checkbox):
                let prefix: String
                switch checkbox {
                case .none: prefix = "- "
                case .some(true): prefix = "- [x] "
                case .some(false): prefix = "- [ ] "
                }
                let textLines = node.text.components(separatedBy: "\n")
                lines.append(indent + prefix + (textLines.first ?? ""))
                for extra in textLines.dropFirst() {
                    lines.append(indent + "  " + extra)
                }
                for child in node.children {
                    write(child, depth: depth + 1)
                }

            case .codeBlock(let block):
                // A code block that is a child of a bullet at depth-1 lives at the bullet's
                // content column, which is exactly `depth` levels of indentation.
                let fenceIndent = String(repeating: "  ", count: depth)
                var infoParts: [String] = []
                if !block.language.isEmpty { infoParts.append(block.language) }
                if let path = block.filePath, !path.isEmpty { infoParts.append("file:\(path)") }
                let info = infoParts.joined(separator: " ")
                lines.append(fenceIndent + "```" + info)
                if !block.content.isEmpty {
                    for line in block.content.components(separatedBy: "\n") {
                        lines.append(line.isEmpty ? "" : fenceIndent + line)
                    }
                }
                lines.append(fenceIndent + "```")

            case .raw(let text):
                lines.append(contentsOf: text.components(separatedBy: "\n"))
            }
        }

        for (index, node) in document.nodes.enumerated() {
            write(node, depth: 0)
            // Keep raw Markdown readable: separate it from what follows with a blank line.
            if case .raw = node.kind, index < document.nodes.count - 1 {
                lines.append("")
            }
        }
        if lines.isEmpty { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Line helpers

    private struct Indent {
        let columns: Int
        let end: String.Index
    }

    private static func indentInfo(_ line: Substring) -> Indent {
        var columns = 0
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            if character == " " {
                columns += 1
            } else if character == "\t" {
                columns += 2
            } else {
                break
            }
            index = line.index(after: index)
        }
        return Indent(columns: columns, end: index)
    }

    private static func bulletContent(_ rest: Substring) -> String? {
        guard let first = rest.first, first == "-" || first == "*" || first == "+" else { return nil }
        let afterMarker = rest.index(after: rest.startIndex)
        if afterMarker == rest.endIndex { return "" }
        guard rest[afterMarker] == " " || rest[afterMarker] == "\t" else { return nil }
        var contentStart = rest.index(after: afterMarker)
        while contentStart < rest.endIndex, rest[contentStart] == " " || rest[contentStart] == "\t" {
            contentStart = rest.index(after: contentStart)
        }
        return String(rest[contentStart...]).trimmingCharacters(in: .whitespaces)
    }

    private static func fenceInfo(_ rest: Substring) -> (char: Character, count: Int, info: String)? {
        guard let first = rest.first, first == "`" || first == "~" else { return nil }
        var count = 0
        var index = rest.startIndex
        while index < rest.endIndex, rest[index] == first {
            count += 1
            index = rest.index(after: index)
        }
        guard count >= 3 else { return nil }
        let info = String(rest[index...]).trimmingCharacters(in: .whitespaces)
        // Backtick info strings may not contain backticks.
        if first == "`", info.contains("`") { return nil }
        return (first, count, info)
    }

    private static func isClosingFence(_ rest: Substring, char: Character, minCount: Int) -> Bool {
        var count = 0
        var index = rest.startIndex
        while index < rest.endIndex, rest[index] == char {
            count += 1
            index = rest.index(after: index)
        }
        guard count >= minCount else { return false }
        return rest[index...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func dedent(_ line: String, columns target: Int) -> String {
        var columns = 0
        var index = line.startIndex
        while index < line.endIndex, columns < target {
            let character = line[index]
            if character == " " {
                columns += 1
            } else if character == "\t" {
                columns += 2
            } else {
                break
            }
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    private static func parseCheckbox(_ content: String) -> (Bool?, String) {
        let characters = Array(content)
        guard characters.count >= 3,
              characters[0] == "[",
              characters[1] == " " || characters[1] == "x" || characters[1] == "X",
              characters[2] == "]" else {
            return (nil, content)
        }
        if characters.count > 3, characters[3] != " " && characters[3] != "\t" {
            return (nil, content)
        }
        let rest = characters.count > 3
            ? String(characters[4...]).trimmingCharacters(in: .whitespaces)
            : ""
        return (characters[1] != " ", rest)
    }

    private static func parseCodeInfo(_ info: String) -> (language: String, filePath: String?) {
        var language = ""
        var filePath: String?
        for token in info.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let value = String(token)
            if value.hasPrefix("file:") {
                let path = String(value.dropFirst("file:".count))
                filePath = path.isEmpty ? nil : path
            } else if language.isEmpty {
                language = value
            }
        }
        return (language, filePath)
    }
}
