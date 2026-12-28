import SwiftUI

/// Provider glyphs shipped inside CodexBar.app (monochrome SVG, used as template images).
@MainActor enum ProviderIcon {
    private static var cache: [String: NSImage] = [:]
    static func image(_ provider: String) -> NSImage? {
        if let i = cache[provider] { return i }
        let path = "\(QuotaLoader.appPath)/Contents/Resources/ProviderIcon-\(provider).svg"
        guard let i = NSImage(contentsOfFile: path) else { return nil }
        i.isTemplate = true
        cache[provider] = i
        return i
    }
}

struct ProviderGlyph: View {
    let provider: String
    var size: CGFloat = 16
    var body: some View {
        if let img = ProviderIcon.image(provider) {
            Image(nsImage: img).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "sparkles").font(.system(size: size * 0.8)).frame(width: size, height: size)
        }
    }
}
