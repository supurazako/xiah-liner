import AppKit

/// Central place for fonts and colors so the whole app follows light/dark mode.
public enum Theme {
    public static let bodyFontSize: CGFloat = 15
    public static let bodyFont = NSFont.systemFont(ofSize: bodyFontSize)
    public static let bodyBoldFont = NSFont.boldSystemFont(ofSize: bodyFontSize)
    public static let codeFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    public static let smallFont = NSFont.systemFont(ofSize: 11)
    public static let smallBoldFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)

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
    public static let codeBackground = dynamic(
        light: NSColor(calibratedWhite: 0.955, alpha: 1),
        dark: NSColor(calibratedWhite: 0.165, alpha: 1)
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
