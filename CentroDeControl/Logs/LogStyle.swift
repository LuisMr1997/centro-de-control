import AppKit

enum LogStyle {
    static let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    static let bold = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold)

    static let time = NSColor.tertiaryLabelColor
    static let dim = NSColor.secondaryLabelColor
    static let text = NSColor.labelColor
    static let logger = NSColor.systemPurple
    static let url = NSColor.systemTeal
    static let number = NSColor.systemYellow
    static let key = NSColor.systemCyan
    static let string = NSColor.systemGreen
    static let literal = NSColor.systemPink
    static let punct = NSColor.tertiaryLabelColor

    static func method(_ m: String) -> NSColor {
        switch m {
        case "GET": .systemBlue
        case "POST": .systemGreen
        case "PUT", "PATCH": .systemOrange
        case "DELETE": .systemRed
        default: .systemIndigo
        }
    }

    static func status(_ code: Int) -> NSColor {
        switch code {
        case 500...: .systemRed
        case 400..<500: .systemOrange
        case 300..<400: .systemTeal
        default: .systemGreen
        }
    }

    static func level(_ l: String) -> NSColor? {
        switch l.uppercased() {
        case "SEVERE", "GRAVE", "ERROR", "FATAL", "E", "F", "ERR": .systemRed
        case "WARN", "WARNING", "ADVERTENCIA", "W": .systemOrange
        case "INFO", "INFORMACIÓN", "I": .systemBlue
        case "DEBUG", "TRACE", "D", "V": .secondaryLabelColor
        default: nil
        }
    }

    static let entry: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.headIndent = 28            // wrapped continuation lines hang under the text
        p.paragraphSpacingBefore = 3 // breathing room between log entries
        return p
    }()

    static let continuation: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = 14
        p.headIndent = 42
        return p
    }()

    static let block: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = 28
        p.headIndent = 28
        return p
    }()
}
