import SwiftUI

extension Color {
    init(dvHex hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Original neutral placeholder artwork palette (Design Lab `COVER_ART.default`).
/// 1.3.0 intentionally ships a placeholder instead of source artwork.
struct ArtworkPalette: Equatable {
    let c0: Color
    let c1: Color
    let c2: Color

    static let placeholder = ArtworkPalette(
        c0: Color(dvHex: 0x1B1838),
        c1: Color(dvHex: 0x4B3D8F),
        c2: Color(dvHex: 0xC4B5FD)
    )
}

/// Full-bleed artwork-tinted backdrop for the full-screen lyrics surface.
struct LyricsBackdropView: View {
    var palette: ArtworkPalette = .placeholder

    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: palette.c1, location: 0),
                    .init(color: palette.c0, location: 0.64),
                    .init(color: Color(dvHex: 0x06050B), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [palette.c2.opacity(0.40), .clear],
                center: .top, startRadius: 0, endRadius: 420
            )
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.10), location: 0),
                    .init(color: .black.opacity(0.28), location: 0.55),
                    .init(color: .black.opacity(0.60), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

/// Hero card artwork-tinted background (lab `heroBackdrop`).
struct HeroCardBackdrop: View {
    var palette: ArtworkPalette = .placeholder

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.c0, palette.c1, palette.c0],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [palette.c2.opacity(0.38), .clear],
                center: UnitPoint(x: 0.88, y: 0.04), startRadius: 0, endRadius: 240
            )
            RadialGradient(
                colors: [palette.c1.opacity(0.82), .clear],
                center: UnitPoint(x: 0.12, y: 1.0), startRadius: 0, endRadius: 260
            )
            LinearGradient(
                colors: [
                    Color(dvHex: 0x070612, opacity: 0.28),
                    Color(dvHex: 0x070612, opacity: 0.06),
                    Color(dvHex: 0x070612, opacity: 0.30),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }
}

/// Original neutral rounded-square placeholder artwork.
struct LyricArtworkView: View {
    var palette: ArtworkPalette = .placeholder
    var size: CGFloat
    var cornerRadius: CGFloat = 12

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.c0, palette.c1, palette.c2],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color.white.opacity(0.14))
                .frame(width: size * 0.46, height: size * 0.46)
                .offset(y: -size * 0.13)
            Circle()
                .stroke(Color.white.opacity(0.50), lineWidth: 1.4)
                .frame(width: size * 0.46, height: size * 0.46)
                .offset(y: -size * 0.13)
            Circle()
                .fill(Color.white.opacity(0.70))
                .frame(width: size * 0.115, height: size * 0.115)
                .offset(y: -size * 0.13)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
        .accessibilityLabel("Album artwork placeholder")
    }
}
