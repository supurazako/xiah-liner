import Foundation

/// An image embedded in node text, either as `![alt](url)` or `<img src="url" width="320" alt="alt">`.
public struct EmbeddedImage: Equatable, Sendable {
    /// Raw URL or path as written in Markdown.
    public var source: String
    public var alt: String
    /// Display width in points, or nil for the natural/default width.
    public var width: Int?
    /// Range of the whole embed in the node's text.
    public var range: Range<String.Index>
    public var isHTML: Bool

    public init(source: String, alt: String, width: Int?, range: Range<String.Index>, isHTML: Bool) {
        self.source = source
        self.alt = alt
        self.width = width
        self.range = range
        self.isHTML = isHTML
    }
}

public enum ImageReference {

    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp", "tiff", "tif", "svg"
    ]

    /// Hosts that serve images without a useful file extension. `img.supurazako.com`
    /// (the author's own Gyazo-like service) always returns direct image URLs like
    /// `https://img.supurazako.com/Ar7ZL7J1.webp`.
    public static let imageHosts: Set<String> = ["img.supurazako.com"]

    // MARK: - URL detection

    public static func isLikelyImageURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return false
        }
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return true }
        if let host = url.host?.lowercased(), imageHosts.contains(host) { return true }
        return false
    }

    /// Returns an image URL when the clipboard string is a single image URL.
    public static func imageURL(fromClipboardString string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed),
              isLikelyImageURL(url) else {
            return nil
        }
        return url
    }

    /// Resolves an embed source to a URL. Remote URLs are returned as-is, local paths are
    /// resolved relative to the Markdown file's directory.
    public static func resolvedURL(for source: String, relativeTo baseDirectory: URL) -> URL? {
        if let url = URL(string: source), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return url
        }
        if source.hasPrefix("file://"), let url = URL(string: source) {
            return url
        }
        let decoded = source.removingPercentEncoding ?? source
        return URL(fileURLWithPath: decoded, relativeTo: baseDirectory).standardizedFileURL
    }

    // MARK: - Extraction

    private static let markdownPattern = #"!\[([^\]]*)\]\(([^)\s]+)\)"#
    private static let htmlPattern = #"<img\b([^>]*)>"#
    private static let attributePattern = #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#

    /// Finds all embedded images in `text`, in source order.
    public static func extract(from text: String) -> [EmbeddedImage] {
        var candidates: [EmbeddedImage] = []

        if let regex = try? NSRegularExpression(pattern: markdownPattern) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                guard match.numberOfRanges >= 3,
                      let whole = Range(match.range(at: 0), in: text),
                      let altRange = Range(match.range(at: 1), in: text),
                      let urlRange = Range(match.range(at: 2), in: text) else { continue }
                let alt = String(text[altRange])
                let source = String(text[urlRange])
                candidates.append(EmbeddedImage(source: source, alt: alt, width: nil, range: whole, isHTML: false))
            }
        }

        if let regex = try? NSRegularExpression(pattern: htmlPattern, options: [.caseInsensitive]) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                guard match.numberOfRanges >= 2,
                      let whole = Range(match.range(at: 0), in: text),
                      let attributesRange = Range(match.range(at: 1), in: text) else { continue }
                let attributes = parseAttributes(String(text[attributesRange]))
                guard let source = attributes["src"], !source.isEmpty else { continue }
                let alt = attributes["alt"] ?? ""
                let width = attributes["width"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                candidates.append(EmbeddedImage(source: source, alt: alt, width: width, range: whole, isHTML: true))
            }
        }

        candidates.sort { $0.range.lowerBound < $1.range.lowerBound }
        var result: [EmbeddedImage] = []
        var lastEnd: String.Index?
        for candidate in candidates {
            if let lastEnd, candidate.range.lowerBound < lastEnd { continue }
            result.append(candidate)
            lastEnd = candidate.range.upperBound
        }
        return result
    }

    /// True when the node consists only of image embed(s) and whitespace.
    public static func isImageOnly(_ text: String) -> Bool {
        let images = extract(from: text)
        guard !images.isEmpty else { return false }
        var remaining = text
        for image in images.reversed() {
            remaining.removeSubrange(image.range)
        }
        return remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Text with image embeds removed (used when rendering the caption part of a node).
    public static func removingImages(from text: String) -> String {
        var remaining = text
        for image in extract(from: text).reversed() {
            remaining.removeSubrange(image.range)
        }
        return remaining
    }

    // MARK: - Editing

    /// Returns `text` with `image` replaced by an embed of the given width.
    /// `width == nil` writes the plain Markdown image syntax back.
    public static func replacingWidth(of image: EmbeddedImage, with width: Int?, in text: String) -> String {
        let replacement: String
        if let width {
            replacement = "<img src=\"\(escapeAttribute(image.source))\" width=\"\(width)\" alt=\"\(escapeAttribute(image.alt))\">"
        } else {
            replacement = "![\(image.alt)](\(image.source))"
        }
        var copy = text
        copy.replaceSubrange(image.range, with: replacement)
        return copy
    }

    /// Builds a Markdown embed for a source URL/path, optionally with a fixed width.
    public static func markdown(source: String, alt: String = "image", width: Int? = nil) -> String {
        if let width {
            return "<img src=\"\(escapeAttribute(source))\" width=\"\(width)\" alt=\"\(escapeAttribute(alt))\">"
        }
        return "![\(alt)](\(source))"
    }

    private static func escapeAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func parseAttributes(_ string: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let regex = try? NSRegularExpression(pattern: attributePattern) else { return result }
        let ns = string as NSString
        for match in regex.matches(in: string, range: NSRange(location: 0, length: ns.length)) {
            guard let nameRange = Range(match.range(at: 1), in: string) else { continue }
            let name = String(string[nameRange]).lowercased()
            var value = ""
            for group in 2...4 where match.range(at: group).location != NSNotFound {
                if let range = Range(match.range(at: group), in: string) {
                    value = String(string[range])
                    break
                }
            }
            result[name] = value
        }
        return result
    }
}
