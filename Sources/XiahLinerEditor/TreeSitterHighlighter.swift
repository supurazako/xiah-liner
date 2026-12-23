import AppKit
import SwiftTreeSitter
import TreeSitterRust
import TreeSitterCPP

/// Tree-sitter based highlighting for Rust and C++ code blocks.
///
/// Other languages keep using the lightweight regex highlighter in `SyntaxHighlighter`.
/// The highlight queries are embedded here so the app bundle does not need SwiftPM
/// resource bundles at runtime.
enum TreeSitterHighlighter {

    private struct Spec {
        let language: Language
        let query: Query?
    }

    private static let rust: Spec = {
        let language = Language(tree_sitter_rust())
        let query = try? Query(language: language, data: Data(rustQuery.utf8))
        return Spec(language: language, query: query)
    }()

    private static let cpp: Spec = {
        let language = Language(tree_sitter_cpp())
        let query = try? Query(language: language, data: Data(cppQuery.utf8))
        return Spec(language: language, query: query)
    }()

    /// Applies tree-sitter highlighting to `attributed` in place.
    /// Returns false when the language is not handled here or parsing/querying fails,
    /// so the caller can fall back to the regex highlighter.
    static func apply(to attributed: NSMutableAttributedString, code: String, language: String) -> Bool {
        guard let spec = spec(for: language), let query = spec.query else { return false }
        let parser = Parser()
        do {
            try parser.setLanguage(spec.language)
        } catch {
            return false
        }
        guard let tree = parser.parse(code) else { return false }

        let cursor = query.execute(in: tree)
        let highlights = cursor.resolve(with: .init(string: code)).highlights()
        let length = attributed.length

        for highlight in highlights {
            guard let color = color(for: highlight.nameComponents) else { continue }
            let range = highlight.range
            guard range.location != NSNotFound, range.location >= 0, NSMaxRange(range) <= length, range.length > 0 else { continue }
            attributed.addAttribute(.foregroundColor, value: color, range: range)
        }
        return true
    }

    static func supports(language: String) -> Bool {
        spec(for: language)?.query != nil
    }

    private static func spec(for language: String) -> Spec? {
        switch language.lowercased() {
        case "rust", "rs":
            return rust
        case "cpp", "c++", "cc", "cxx", "hpp", "hxx", "hh", "ino":
            return cpp
        default:
            return nil
        }
    }

    private static func color(for components: [String]) -> NSColor? {
        guard let root = components.first else { return nil }
        switch root {
        case "keyword", "preproc":
            return Theme.codeKeywordColor
        case "string", "escape", "character":
            return Theme.codeStringColor
        case "comment":
            return Theme.codeCommentColor
        case "number", "integer", "float", "boolean", "constant":
            return Theme.codeNumberColor
        case "type", "constructor", "namespace", "label":
            return Theme.codeTypeColor
        case "function", "attribute":
            return Theme.codeFunctionColor
        case "variable":
            return components.contains("builtin") ? Theme.codeKeywordColor : nil
        default:
            return nil
        }
    }

    // MARK: - Queries

    /// Based on tree-sitter-rust's `queries/highlights.scm` (fixed the all-caps constant regex).
    private static let rustQuery = #"""
    ; Identifiers
    (type_identifier) @type
    (primitive_type) @type.builtin
    (field_identifier) @property

    ; Assume all-caps names are constants
    ((identifier) @constant
     (#match? @constant "^[A-Z][A-Z\\d_]+$"))

    ; Assume uppercase names are enum constructors
    ((identifier) @constructor
     (#match? @constructor "^[A-Z]"))

    ; Assume that uppercase names in paths are types
    ((scoped_identifier
      path: (identifier) @type)
     (#match? @type "^[A-Z]"))
    ((scoped_identifier
      path: (scoped_identifier
        name: (identifier) @type))
     (#match? @type "^[A-Z]"))
    ((scoped_type_identifier
      path: (identifier) @type)
     (#match? @type "^[A-Z]"))
    ((scoped_type_identifier
      path: (scoped_identifier
        name: (identifier) @type))
     (#match? @type "^[A-Z]"))

    ; Qualified names in struct patterns are enum constructors
    (struct_pattern
      type: (scoped_type_identifier
        name: (type_identifier) @constructor))

    ; Function calls
    (call_expression
      function: (identifier) @function)
    (call_expression
      function: (field_expression
        field: (field_identifier) @function.method))
    (call_expression
      function: (scoped_identifier
        "::"
        name: (identifier) @function))

    (generic_function
      function: (identifier) @function)
    (generic_function
      function: (scoped_identifier
        name: (identifier) @function))
    (generic_function
      function: (field_expression
        field: (field_identifier) @function.method))

    (macro_invocation
      macro: (identifier) @function.macro
      "!" @function.macro)

    ; Function definitions
    (function_item (identifier) @function)
    (function_signature_item (identifier) @function)

    (line_comment) @comment
    (block_comment) @comment
    (line_comment (doc_comment)) @comment.documentation
    (block_comment (doc_comment)) @comment.documentation

    "(" @punctuation.bracket
    ")" @punctuation.bracket
    "[" @punctuation.bracket
    "]" @punctuation.bracket
    "{" @punctuation.bracket
    "}" @punctuation.bracket

    (type_arguments
      "<" @punctuation.bracket
      ">" @punctuation.bracket)
    (type_parameters
      "<" @punctuation.bracket
      ">" @punctuation.bracket)

    "::" @punctuation.delimiter
    ":" @punctuation.delimiter
    "." @punctuation.delimiter
    "," @punctuation.delimiter
    ";" @punctuation.delimiter

    (parameter (identifier) @variable.parameter)

    (lifetime) @label

    "as" @keyword
    "async" @keyword
    "await" @keyword
    "break" @keyword
    "const" @keyword
    "continue" @keyword
    "default" @keyword
    "dyn" @keyword
    "else" @keyword
    "enum" @keyword
    "extern" @keyword
    "fn" @keyword
    "for" @keyword
    "gen" @keyword
    "if" @keyword
    "impl" @keyword
    "in" @keyword
    "let" @keyword
    "loop" @keyword
    "macro_rules!" @keyword
    "match" @keyword
    "mod" @keyword
    "move" @keyword
    "pub" @keyword
    "raw" @keyword
    "ref" @keyword
    "return" @keyword
    "static" @keyword
    "struct" @keyword
    "trait" @keyword
    "type" @keyword
    "union" @keyword
    "unsafe" @keyword
    "use" @keyword
    "where" @keyword
    "while" @keyword
    "yield" @keyword
    (crate) @keyword
    (mutable_specifier) @keyword
    (use_list (self) @keyword)
    (scoped_use_list (self) @keyword)
    (scoped_identifier (self) @keyword)
    (super) @keyword

    (self) @variable.builtin

    (char_literal) @string
    (string_literal) @string
    (raw_string_literal) @string

    (boolean_literal) @constant.builtin
    (integer_literal) @constant.builtin
    (float_literal) @constant.builtin

    (escape_sequence) @escape

    (attribute_item) @attribute
    (inner_attribute_item) @attribute

    "*" @operator
    "&" @operator
    "'" @operator
    """#

    /// C++ keywords and common nodes. Based on tree-sitter-cpp's `queries/highlights.scm`
    /// plus comments, literals, preprocessor directives and primitives.
    private static let cppQuery = #"""
    ; Functions
    (call_expression
      function: (qualified_identifier
        name: (identifier) @function))
    (call_expression
      function: (identifier) @function)
    (call_expression
      function: (field_expression
        field: (field_identifier) @function.method))
    (template_function
      name: (identifier) @function)
    (template_method
      name: (field_identifier) @function)
    (function_declarator
      declarator: (qualified_identifier
        name: (identifier) @function))
    (function_declarator
      declarator: (field_identifier) @function)
    (function_declarator
      declarator: (identifier) @function)

    ; Types
    ((namespace_identifier) @type
     (#match? @type "^[A-Z]"))
    (type_identifier) @type
    (primitive_type) @type.builtin
    (auto) @type
    (placeholder_type_specifier) @type

    ; Members and builtins
    (field_identifier) @property
    (this) @variable.builtin

    ; Comments
    (comment) @comment

    ; Strings and characters
    (string_literal) @string
    (raw_string_literal) @string
    (char_literal) @string
    (system_lib_string) @string
    (escape_sequence) @escape

    ; Numbers and boolean/null literals
    (number_literal) @constant.builtin
    (true) @constant.builtin
    (false) @constant.builtin
    (null) @constant.builtin

    ; Preprocessor directives
    (preproc_include) @preproc
    (preproc_def) @preproc
    (preproc_function_def) @preproc
    (preproc_if) @preproc
    (preproc_ifdef) @preproc
    (preproc_elif) @preproc
    (preproc_elifdef) @preproc
    (preproc_else) @preproc
    (preproc_call) @preproc
    (preproc_directive) @preproc

    ; Keywords
    [
     "alignas" "alignof" "and" "and_eq" "asm" "bitand" "bitor" "break" "case" "catch"
     "class" "compl" "concept" "const" "consteval" "constexpr" "constinit"
     "continue" "co_await" "co_return" "co_yield" "decltype" "default" "delete" "do"
     "else" "enum" "explicit" "extern" "final" "for" "friend"
     "goto" "if" "inline" "mutable" "namespace" "new" "noexcept" "not" "not_eq" "operator"
     "or" "or_eq" "override" "private" "protected" "public" "register"
     "requires" "return" "sizeof" "static" "static_assert" "struct" "switch"
     "template" "thread_local" "throw" "try" "typedef" "typename" "union" "using"
     "virtual" "volatile" "while" "xor" "xor_eq"
    ] @keyword
    """#
}
