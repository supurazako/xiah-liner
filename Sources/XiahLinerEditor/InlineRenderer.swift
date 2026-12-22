import AppKit
import XiahLinerCore

/// Result of rendering a node's inline Markdown, plus the mapping between the rendered text
/// and the raw Markdown so the NORMAL-mode cursor can sit on rendered characters and `i` / `a`
/// can enter INSERT at the right raw offset.
public struct RenderMapping {

    public struct Unit: Equatable, Sendable {
        public let renderedStart: Int
        public let renderedEnd: Int
        public let rawStart: Int
        public let rawEnd: Int
    }

    public let attributed: NSAttributedString
    public let units: [Unit]
    public let original: String

    public var renderedText: String { attributed.string }
    public var renderedLength: Int { attributed.length }
    public var rawLength: Int { (original as NSString).length }

    /// Raw UTF-16 offset of the raw character that produced the rendered character at `offset`.
    public func rawStart(forRenderedOffset offset: Int) -> Int {
        guard offset >= 0, offset < renderedLength else { return rawLength }
        for unit in units where offset >= unit.renderedStart && offset < unit.renderedEnd {
            return unit.rawStart + (offset - unit.renderedStart)
        }
        return rawLength
    }

    /// Raw UTF-16 offset just after the raw character that produced the rendered character at `offset`.
    public func rawEnd(forRenderedOffset offset: Int) -> Int {
        guard offset >= 0, offset < renderedLength else { return rawLength }
        let start = rawStart(forRenderedOffset: offset)
        let ns = original as NSString
        var length = 1
        if start + 1 < ns.length {
            let high = ns.character(at: start)
            let low = ns.character(at: start + 1)
            if high >= 0xD800, high <= 0xDBFF, low >= 0xDC00, low <= 0xDFFF {
                length = 2
            }
        }
        return min(start + length, rawLength)
    }

    /// Rendered UTF-16 offset corresponding to a caret at `raw` in the raw Markdown.
    public func renderedOffset(forRawOffset raw: Int) -> Int {
        var result = 0
        for unit in units {
            if raw >= unit.rawEnd {
                result += unit.renderedEnd - unit.renderedStart
            } else if raw > unit.rawStart {
                result += min(raw - unit.rawStart, unit.renderedEnd - unit.renderedStart)
            } else {
                break
            }
        }
        return result
    }

    /// Raw caret offset for INSERT mode started *before* the rendered character at `offset`.
    /// On a node with no rendered text (e.g. an image-only node) this is the start of the raw text.
    public func rawOffsetForInsertion(beforeRenderedOffset offset: Int) -> Int {
        guard renderedLength > 0 else { return 0 }
        let clamped = min(max(offset, 0), renderedLength - 1)
        return rawStart(forRenderedOffset: clamped)
    }

    /// Raw caret offset for INSERT mode started *after* the rendered character at `offset`.
    /// On a node with no rendered text (e.g. an image-only node) this is the end of the raw text.
    public func rawOffsetForInsertion(afterRenderedOffset offset: Int) -> Int {
        guard renderedLength > 0 else { return rawLength }
        let clamped = min(max(offset, 0), renderedLength - 1)
        return rawEnd(forRenderedOffset: clamped)
    }
}

/// Renders a node's inline Markdown (bold, italic, strikethrough, inline code, links)
/// into an attributed string. Image embeds are removed here because they are shown
/// as real image views below the text.
public enum InlineRenderer {

    public static func render(
        _ text: String,
        isChecked: Bool = false,
        searchQuery: String? = nil,
        baseFont: NSFont = Theme.bodyFont,
        textColor: NSColor = Theme.textColor
    ) -> NSAttributedString {
        renderMapping(text, isChecked: isChecked, searchQuery: searchQuery, baseFont: baseFont, textColor: textColor).attributed
    }

    /// Renders the text and records how rendered characters map back to the raw Markdown.
    public static func renderMapping(
        _ text: String,
        isChecked: Bool = false,
        searchQuery: String? = nil,
        baseFont: NSFont = Theme.bodyFont,
        textColor: NSColor = Theme.textColor
    ) -> RenderMapping {
        let prepared = prepareStripped(text)
        let recorder = Recorder(source: prepared.stripped, toOriginal: prepared.toOriginal)
        let result = NSMutableAttributedString()
        if !prepared.stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parse(
                Substring(prepared.stripped),
                bold: false,
                italic: false,
                strike: isChecked,
                link: nil,
                baseFont: baseFont,
                baseColor: textColor,
                into: result,
                recorder: recorder
            )
        } else {
            result.append(NSAttributedString(string: "", attributes: attributes(bold: false, italic: false, strike: isChecked, link: nil, baseFont: baseFont, baseColor: textColor)))
        }
        if let query = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            highlight(query: query, in: result)
        }
        return RenderMapping(attributed: result, units: recorder.units, original: text)
    }

    /// Raw text attributes used while editing in INSERT mode.
    public static func editingAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: Theme.bodyFont,
            .foregroundColor: Theme.textColor,
            .paragraphStyle: Theme.paragraphStyle()
        ]
    }

    // MARK: - Mapping helpers

    private final class Recorder {
        private let source: String
        private let toOriginal: [Int]
        private var renderedLength = 0
        private(set) var units: [RenderMapping.Unit] = []

        init(source: String, toOriginal: [Int]) {
            self.source = source
            self.toOriginal = toOriginal
        }

        func record(rendered: String, rawRange: Range<String.Index>) {
            let length = (rendered as NSString).length
            guard length > 0 else { return }
            let startInStripped = rawRange.lowerBound.utf16Offset(in: source)
            let endInStripped = rawRange.upperBound.utf16Offset(in: source)
            guard endInStripped > startInStripped, endInStripped <= toOriginal.count - 1 else {
                units.append(RenderMapping.Unit(
                    renderedStart: renderedLength,
                    renderedEnd: renderedLength + length,
                    rawStart: toOriginal[min(max(startInStripped, 0), toOriginal.count - 1)],
                    rawEnd: toOriginal[min(max(endInStripped, 0), toOriginal.count - 1)]
                ))
                renderedLength += length
                return
            }
            // A plain run can span a removed image embed, in which case the raw offsets jump.
            // Split it into contiguous raw chunks so each unit maps one-to-one to raw text.
            var chunkStart = startInStripped
            while chunkStart < endInStripped {
                var chunkEnd = chunkStart + 1
                while chunkEnd < endInStripped, toOriginal[chunkEnd] == toOriginal[chunkEnd - 1] + 1 {
                    chunkEnd += 1
                }
                let chunkLength = chunkEnd - chunkStart
                units.append(RenderMapping.Unit(
                    renderedStart: renderedLength,
                    renderedEnd: renderedLength + chunkLength,
                    rawStart: toOriginal[chunkStart],
                    rawEnd: toOriginal[chunkEnd - 1] + 1
                ))
                renderedLength += chunkLength
                chunkStart = chunkEnd
            }
        }
    }

    /// Removes image embeds from the text and returns a map from UTF-16 offsets in the stripped
    /// string to UTF-16 offsets in the original text.
    private static func prepareStripped(_ text: String) -> (stripped: String, toOriginal: [Int]) {
        let images = ImageReference.extract(from: text)
        let ns = text as NSString
        let total = ns.length
        if images.isEmpty {
            return (text, Array(0...total))
        }
        let ranges = images.map { image -> (start: Int, end: Int) in
            (
                start: image.range.lowerBound.utf16Offset(in: text),
                end: image.range.upperBound.utf16Offset(in: text)
            )
        }
        let mutable = NSMutableString()
        var map: [Int] = []
        var cursor = 0
        for range in ranges {
            let start = min(max(range.start, cursor), total)
            let end = min(max(range.end, start), total)
            if start > cursor {
                mutable.append(ns.substring(with: NSRange(location: cursor, length: start - cursor)))
                map.append(contentsOf: cursor..<start)
            }
            cursor = end
        }
        if cursor < total {
            mutable.append(ns.substring(with: NSRange(location: cursor, length: total - cursor)))
            map.append(contentsOf: cursor..<total)
        }
        map.append(total)
        return (mutable as String, map)
    }

    // MARK: - Inline parser

    private static func parse(
        _ text: Substring,
        bold: Bool,
        italic: Bool,
        strike: Bool,
        link: URL?,
        baseFont: NSFont,
        baseColor: NSColor,
        into out: NSMutableAttributedString,
        recorder: Recorder?
    ) {
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]

            // Inline code: `code`
            if character == "`" {
                let contentStart = text.index(after: index)
                if contentStart < text.endIndex, let close = text[contentStart...].firstIndex(of: "`"), close > contentStart {
                    let code = String(text[contentStart..<close])
                    out.append(NSAttributedString(string: code, attributes: codeAttributes()))
                    recorder?.record(rendered: code, rawRange: contentStart..<close)
                    index = text.index(after: close)
                    continue
                }
            }

            // Bold: **text** or __text__
            if character == "*" || character == "_" {
                let delimiter = String(character) + String(character)
                if text[index...].hasPrefix(delimiter) {
                    let contentStart = text.index(index, offsetBy: 2)
                    if let close = findClosing(delimiter, in: text, from: contentStart), close.lowerBound > contentStart {
                        parse(text[contentStart..<close.lowerBound], bold: true, italic: italic, strike: strike, link: link, baseFont: baseFont, baseColor: baseColor, into: out, recorder: recorder)
                        index = close.upperBound
                        continue
                    }
                }
            }

            // Strikethrough: ~~text~~
            if character == "~", text[index...].hasPrefix("~~") {
                let contentStart = text.index(index, offsetBy: 2)
                if let close = findClosing("~~", in: text, from: contentStart), close.lowerBound > contentStart {
                    parse(text[contentStart..<close.lowerBound], bold: bold, italic: italic, strike: true, link: link, baseFont: baseFont, baseColor: baseColor, into: out, recorder: recorder)
                    index = close.upperBound
                    continue
                }
            }

            // Italic: *text* or _text_
            if character == "*" || character == "_" {
                let contentStart = text.index(after: index)
                if contentStart < text.endIndex, let close = findClosing(String(character), in: text, from: contentStart), close.lowerBound > contentStart {
                    let previousIsWord = index > text.startIndex && isWordCharacter(text[text.index(before: index)])
                    let nextIsWord = close.upperBound < text.endIndex && isWordCharacter(text[close.upperBound])
                    if !(character == "_" && previousIsWord && nextIsWord) {
                        parse(text[contentStart..<close.lowerBound], bold: bold, italic: true, strike: strike, link: link, baseFont: baseFont, baseColor: baseColor, into: out, recorder: recorder)
                        index = close.upperBound
                        continue
                    }
                }
            }

            // Link: [label](url)
            if character == "[" {
                if let closeBracket = text[index...].firstIndex(of: "]") {
                    let afterBracket = text.index(after: closeBracket)
                    if afterBracket < text.endIndex, text[afterBracket] == "(" {
                        let urlStart = text.index(after: afterBracket)
                        if let closeParen = text[urlStart...].firstIndex(of: ")") {
                            let label = text[text.index(after: index)..<closeBracket]
                            let urlString = String(text[urlStart..<closeParen])
                            let url = URL(string: urlString)
                            parse(label, bold: bold, italic: italic, strike: strike, link: url, baseFont: baseFont, baseColor: baseColor, into: out, recorder: recorder)
                            index = text.index(after: closeParen)
                            continue
                        }
                    }
                }
            }

            // Plain characters. Accumulate a run of plain characters to keep the attributed string small.
            var end = text.index(after: index)
            while end < text.endIndex {
                let next = text[end]
                if next == "`" || next == "*" || next == "_" || next == "~" || next == "[" || next == "]" || next == "(" || next == ")" {
                    break
                }
                end = text.index(after: end)
            }
            let run = String(text[index..<end])
            out.append(NSAttributedString(string: run, attributes: attributes(bold: bold, italic: italic, strike: strike, link: link, baseFont: baseFont, baseColor: baseColor)))
            recorder?.record(rendered: run, rawRange: index..<end)
            index = end
        }
    }

    private static func findClosing(_ delimiter: String, in text: Substring, from start: String.Index) -> Range<String.Index>? {
        text[start...].range(of: delimiter)
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: - Attributes

    private static func attributes(
        bold: Bool,
        italic: Bool,
        strike: Bool,
        link: URL?,
        baseFont: NSFont,
        baseColor: NSColor
    ) -> [NSAttributedString.Key: Any] {
        var font = baseFont
        if bold {
            let converted = NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
            font = converted.pointSize > 0 ? converted : NSFont.boldSystemFont(ofSize: baseFont.pointSize)
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: link != nil ? Theme.accent : baseColor,
            .paragraphStyle: Theme.paragraphStyle()
        ]
        if italic {
            attributes[.obliqueness] = 0.18
        }
        if strike {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attributes[.foregroundColor] = Theme.secondaryTextColor
        }
        if let link {
            attributes[.link] = link
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    private static func codeAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: Theme.codeFont,
            .foregroundColor: Theme.textColor,
            .backgroundColor: Theme.inlineCodeBackground,
            .paragraphStyle: Theme.paragraphStyle()
        ]
    }

    private static func highlight(query: String, in attributed: NSMutableAttributedString) {
        let string = attributed.string as NSString
        var searchRange = NSRange(location: 0, length: string.length)
        while searchRange.length > 0 {
            let found = string.range(of: query, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound { break }
            attributed.addAttribute(.backgroundColor, value: Theme.searchHighlight, range: found)
            let next = found.location + max(found.length, 1)
            searchRange = NSRange(location: next, length: string.length - next)
        }
    }
}
