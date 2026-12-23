import AppKit

/// Central place for fonts and colors so the whole app follows light/dark mode.
public enum Theme {
    public static let defaultBodyFontSize: CGFloat = 15
    public static let bodyFontSizeRange: ClosedRange<CGFloat> = 11...40
    /// Preset sizes used by Cmd+= / Cmd+-. Default is 15pt.
    public static let fontSizeSteps: [CGFloat] = [11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 26, 28, 30, 32, 36, 40]

    /// Current outline body font size. Changing this only affects rendering; Markdown is never modified.
    public private(set) static var bodyFontSize: CGFloat = defaultBodyFontSize

    public static var bodyFont: NSFont { NSFont.systemFont(ofSize: bodyFontSize) }
    public static var bodyBoldFont: NSFont { NSFont.boldSystemFont(ofSize: bodyFontSize) }
    public static var codeFontSize: CGFloat { max(9, (bodyFontSize * 13 / 15).rounded()) }
    public static var codeFont: NSFont { NSFont.monospacedSystemFont(ofSize: codeFontSize, weight: .regular) }
    public static let smallFont = NSFont.systemFont(ofSize: 11)
    public static let smallBoldFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

    /// Minimum height of a one-line bullet row, scaled with the body font.
    public static var bodyLineHeight: CGFloat {
        let font = bodyFont
        return ceil(font.ascender - font.descender + font.leading) + 4
    }

    @discardableResult
    public static func setBodyFontSize(_ size: CGFloat) -> CGFloat {
        bodyFontSize = min(max(size, bodyFontSizeRange.lowerBound), bodyFontSizeRange.upperBound)
        return bodyFontSize
    }

    @discardableResult
    public static func increaseBodyFontSize() -> CGFloat {
        let next = fontSizeSteps.first(where: { $0 > bodyFontSize + 0.01 }) ?? bodyFontSizeRange.upperBound
        return setBodyFontSize(next)
    }

    @discardableResult
    public static func decreaseBodyFontSize() -> CGFloat {
        let previous = fontSizeSteps.last(where: { $0 < bodyFontSize - 0.01 }) ?? bodyFontSizeRange.lowerBound
        return setBodyFontSize(previous)
    }

    @discardableResult
    public static func resetBodyFontSize() -> CGFloat {
        setBodyFontSize(defaultBodyFontSize)
    }

    public static let textColor = NSColor.labelColor
    public static let secondaryTextColor = NSColor.secondaryLabelColor
    public static let tertiaryTextColor = NSColor.tertiaryLabelColor
    public static let accent = NSColor.controlAccentColor

    public static let currentRowBackground = dynamic(
        light: NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.95, alpha: 0.08),
        dark: NSColor(calibratedRed: 0.35, green: 0.60, blue: 1.00, alpha: 0.16)
    )
    public static let visualRowBackground = dynamic(
        light: NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.95, alpha: 0.18),
        dark: NSColor(calibratedRed: 0.35, green: 0.60, blue: 1.00, alpha: 0.28)
    )
    // Code blocks use the opposite of the main theme (like zenn.dev): dark on a light UI,
    // light on a dark UI. Syntax colors are tuned to stay readable on both backgrounds.
    public static let codeBackground = dynamic(
        light: NSColor(calibratedRed: 0.118, green: 0.129, blue: 0.161, alpha: 1), // #1e2129
        dark: NSColor(calibratedRed: 0.933, green: 0.929, blue: 0.902, alpha: 1)    // #eeede6
    )
    public static let codeTextColor = dynamic(
        light: NSColor(calibratedRed: 0.925, green: 0.933, blue: 0.949, alpha: 1),
        dark: NSColor(calibratedRed: 0.118, green: 0.125, blue: 0.149, alpha: 1)
    )
    public static let codeSecondaryTextColor = dynamic(
        light: NSColor(calibratedWhite: 0.66, alpha: 1),
        dark: NSColor(calibratedWhite: 0.38, alpha: 1)
    )
    public static let codeBorderColor = dynamic(
        light: NSColor(calibratedWhite: 0.30, alpha: 1),
        dark: NSColor(calibratedWhite: 0.78, alpha: 1)
    )
    public static let codeKeywordColor = dynamic(
        light: NSColor(calibratedRed: 1.00, green: 0.45, blue: 0.62, alpha: 1),
        dark: NSColor(calibratedRed: 0.70, green: 0.08, blue: 0.38, alpha: 1)
    )
    public static let codeStringColor = dynamic(
        light: NSColor(calibratedRed: 1.00, green: 0.64, blue: 0.40, alpha: 1),
        dark: NSColor(calibratedRed: 0.72, green: 0.20, blue: 0.05, alpha: 1)
    )
    public static let codeCommentColor = dynamic(
        light: NSColor(calibratedWhite: 0.56, alpha: 1),
        dark: NSColor(calibratedWhite: 0.40, alpha: 1)
    )
    public static let codeNumberColor = dynamic(
        light: NSColor(calibratedRed: 0.50, green: 0.78, blue: 1.00, alpha: 1),
        dark: NSColor(calibratedRed: 0.08, green: 0.30, blue: 0.72, alpha: 1)
    )
    public static let codeTypeColor = dynamic(
        light: NSColor(calibratedRed: 0.45, green: 0.86, blue: 0.78, alpha: 1),
        dark: NSColor(calibratedRed: 0.02, green: 0.44, blue: 0.42, alpha: 1)
    )
    public static let codeFunctionColor = dynamic(
        light: NSColor(calibratedRed: 0.98, green: 0.87, blue: 0.55, alpha: 1),
        dark: NSColor(calibratedRed: 0.55, green: 0.38, blue: 0.02, alpha: 1)
    )
    public static let codeLinkColor = dynamic(
        light: NSColor(calibratedRed: 0.52, green: 0.78, blue: 1.00, alpha: 1),
        dark: NSColor(calibratedRed: 0.05, green: 0.32, blue: 0.70, alpha: 1)
    )
    public static let codeButtonBackground = dynamic(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.14),
        dark: NSColor(calibratedWhite: 0.0, alpha: 0.08)
    )
    public static let inlineCodeBackground = dynamic(
        light: NSColor(calibratedWhite: 0.91, alpha: 1),
        dark: NSColor(calibratedWhite: 0.25, alpha: 1)
    )
    public static let searchHighlight = NSColor.systemYellow.withAlphaComponent(0.45)
    public static let placeholderBackground = dynamic(
        light: NSColor(calibratedWhite: 0.92, alpha: 1),
        dark: NSColor(calibratedWhite: 0.22, alpha: 1)
    )
    // Tables (follow the main theme, unlike code blocks).
    public static var tableFontSize: CGFloat { max(9, bodyFontSize * 12.5 / 15) }
    public static var tableFont: NSFont { NSFont.systemFont(ofSize: tableFontSize) }
    public static var tableHeaderFont: NSFont { NSFont.systemFont(ofSize: tableFontSize, weight: .semibold) }
    public static let tableTextColor = NSColor.labelColor
    public static let tableBorder = NSColor.separatorColor
    public static let tableHeaderBackground = dynamic(
        light: NSColor(calibratedWhite: 0.935, alpha: 1),
        dark: NSColor(calibratedWhite: 0.205, alpha: 1)
    )
    public static let statusBackground = dynamic(
        light: NSColor(calibratedWhite: 0.96, alpha: 1),
        dark: NSColor(calibratedWhite: 0.13, alpha: 1)
    )
    public static let statusBorder = NSColor.separatorColor

    public static let modeColors: [String: NSColor] = [
        "NORMAL": NSColor.systemBlue,
        "INSERT": NSColor.systemGreen,
        "VISUAL": NSColor.systemOrange
    ]

    public static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        }
    }

    public static let lineSpacing: CGFloat = 3

    public static func paragraphStyle(lineSpacing: CGFloat = Theme.lineSpacing, headIndent: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.lineBreakMode = .byWordWrapping
        style.headIndent = headIndent
        return style
    }
}
