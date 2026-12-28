import SwiftUI

extension TechBadge {
    /// Brand colour adjusted to read on the sidebar: near-black brands (Next.js) follow the label colour,
    /// pale ones (React, Deno) are darkened in light mode and dark ones lifted in dark mode.
    func tint(in scheme: ColorScheme) -> Color {
        let brand = Color(hex: hex)
        if brand.luminance < 0.15 { return .primary }
        if scheme == .light { return brand.luminance > 0.55 ? brand.mixed(with: .black, 0.35) : brand }
        return brand.luminance < 0.4 ? brand.mixed(with: .white, 0.35) : brand
    }
}
