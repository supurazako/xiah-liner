import AppKit

/// Syntax highlighter for code blocks.
///
/// Rust and C++ use Tree-sitter grammars (`TreeSitterHighlighter`) for accurate tokenization.
/// Other languages fall back to a small regex based highlighter with no external dependencies.
public enum SyntaxHighlighter {

    public static func highlight(code: String, language: String, font: NSFont = Theme.codeFont, baseColor: NSColor = Theme.codeTextColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = .byWordWrapping
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraph
        ]
        let result = NSMutableAttributedString(string: code, attributes: baseAttributes)
        if TreeSitterHighlighter.apply(to: result, code: code, language: language) {
            return result
        }
        let language = language.lowercased()
        let rules = rules(for: language)
        let ns = code as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var occupied: [NSRange] = []

        func overlaps(_ range: NSRange) -> Bool {
            occupied.contains { NSIntersectionRange($0, range).length > 0 }
        }

        func apply(_ pattern: String, options: NSRegularExpression.Options = [], attributes: [NSAttributedString.Key: Any]) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for match in regex.matches(in: code, range: fullRange) {
                let range = match.range
                if range.location == NSNotFound || overlaps(range) { continue }
                result.addAttributes(attributes, range: range)
                occupied.append(range)
            }
        }

        let commentAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.codeCommentColor]
        let stringAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.codeStringColor]
        let numberAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.codeNumberColor]
        let keywordAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.codeKeywordColor]
        let typeAttributes: [NSAttributedString.Key: Any] = [.foregroundColor: Theme.codeTypeColor]

        // Comments.
        if let blockComment = rules.blockComment {
            apply(blockComment, options: [.dotMatchesLineSeparators], attributes: commentAttributes)
        }
        if let lineComment = rules.lineComment {
            apply(lineComment, attributes: commentAttributes)
        }
        // Strings (single, double, backtick).
        apply(#""(?:[^"\\\n]|\\.)*""#, attributes: stringAttributes)
        apply(#"'(?:[^'\\\n]|\\.)*'"#, attributes: stringAttributes)
        if rules.backtickStrings {
            apply(#"`(?:[^`\\]|\\.)*`"#, attributes: stringAttributes)
        }
        // Numbers.
        apply(#"\b(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b"#, attributes: numberAttributes)
        // Keywords.
        if !rules.keywords.isEmpty {
            let pattern = "\\b(?:" + rules.keywords.joined(separator: "|") + ")\\b"
            apply(pattern, attributes: keywordAttributes)
        }
        // Capitalized type names (Swift/Rust/Go style).
        if rules.typeNames {
            apply(#"\b[A-Z][A-Za-z0-9_]*\b"#, attributes: typeAttributes)
        }
        return result
    }

    private struct Rules {
        var lineComment: String?
        var blockComment: String?
        var keywords: [String]
        var backtickStrings: Bool = false
        var typeNames: Bool = false
    }

    private static let cKeywords = [
        "func", "let", "var", "if", "else", "guard", "return", "for", "while", "switch", "case", "default",
        "struct", "class", "enum", "protocol", "extension", "import", "public", "private", "internal", "fileprivate",
        "open", "static", "final", "self", "Self", "nil", "true", "false", "try", "catch", "throw", "throws", "async",
        "await", "in", "where", "as", "is", "init", "deinit", "typealias", "some", "any", "mutating", "override", "weak",
        "unowned", "lazy", "defer", "break", "continue", "repeat", "do", "subscript", "inout", "operator", "associatedtype"
    ]

    private static func rules(for language: String) -> Rules {
        switch language {
        case "swift":
            return Rules(lineComment: #"//.*"#, blockComment: #"/\*[\s\S]*?\*/"#, keywords: cKeywords, typeNames: true)
        case "c", "cpp", "c++", "cc", "h", "hpp", "java", "kotlin", "kt", "js", "javascript", "ts", "typescript", "jsx", "tsx", "scss", "css", "go", "golang", "rust", "rs", "zig", "dart", "php":
            var keywords = [
                "if", "else", "for", "while", "switch", "case", "default", "return", "break", "continue", "do",
                "struct", "class", "enum", "interface", "public", "private", "protected", "static", "final", "const",
                "let", "var", "fn", "func", "function", "import", "package", "export", "from", "new", "this", "self",
                "nil", "null", "true", "false", "try", "catch", "throw", "throws", "async", "await", "yield", "type",
                "impl", "trait", "pub", "use", "mod", "match", "mut", "ref", "where", "as", "in", "of", "void", "int",
                "float", "double", "char", "bool", "string", "String", "auto", "namespace", "template", "typename",
                "extends", "implements", "defer", "go", "chan", "map", "range", "select", "typeof", "instanceof", "val"
            ]
            if language == "rust" || language == "rs" {
                keywords.append(contentsOf: ["unsafe", "extern", "crate", "super", "dyn", "move", "loop"])
            }
            if language == "go" || language == "golang" {
                keywords.append(contentsOf: ["package", "func", "defer", "go", "chan", "map", "range", "select", "type", "struct", "interface"])
            }
            return Rules(
                lineComment: #"//.*"#,
                blockComment: #"/\*[\s\S]*?\*/"#,
                keywords: Array(Set(keywords)),
                backtickStrings: ["js", "javascript", "ts", "typescript", "go", "golang"].contains(language),
                typeNames: false
            )
        case "python", "py", "ruby", "rb", "shell", "sh", "bash", "zsh", "yaml", "yml", "toml", "r", "perl", "makefile", "dockerfile":
            var keywords = [
                "def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "in", "is",
                "not", "and", "or", "None", "True", "False", "try", "except", "finally", "with", "lambda", "yield",
                "pass", "break", "continue", "raise", "global", "nonlocal", "assert", "async", "await", "self", "end",
                "do", "then", "fi", "done", "function", "local", "export", "echo", "module", "require", "true", "false"
            ]
            if language == "python" || language == "py" {
                keywords = ["def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "in", "is", "not", "and", "or", "None", "True", "False", "try", "except", "finally", "with", "lambda", "yield", "pass", "break", "continue", "raise", "global", "nonlocal", "assert", "async", "await", "self"]
            }
            return Rules(lineComment: #"#.*"#, blockComment: nil, keywords: keywords)
        case "json":
            return Rules(lineComment: nil, blockComment: nil, keywords: ["true", "false", "null"])
        case "sql":
            return Rules(lineComment: #"--.*"#, blockComment: #"/\*[\s\S]*?\*/"#, keywords: ["select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table", "drop", "join", "left", "right", "inner", "on", "group", "by", "order", "limit", "and", "or", "not", "null", "as", "distinct", "having", "union", "primary", "key"])
        case "lua":
            return Rules(lineComment: #"--.*"#, blockComment: nil, keywords: ["function", "local", "if", "then", "else", "elseif", "end", "for", "while", "do", "return", "true", "false", "nil", "and", "or", "not", "in"])
        default:
            return Rules(lineComment: #"//.*"#, blockComment: #"/\*[\s\S]*?\*/"#, keywords: [])
        }
    }
}
