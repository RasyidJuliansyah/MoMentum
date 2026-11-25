import SwiftUI

extension Color {
    /// Warna dari nilai hex 0xRRGGBB.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Token warna MoMentum. Sumber: palet brand Skolla (rich-electric-blue #0E97D6, sky, slate).
/// Figma dan docs/design-handoff.md masih memakai palet hijau lama. Warna aksen app (`AccentColor`) = `brand700`.
enum MColor {
    // Brand (biru Skolla)
    static let brand900 = Color(hex: 0x0B5E86)
    static let brand700 = Color(hex: 0x0E97D6) // warna utama: tombol rekam, tab aktif
    static let brand500 = Color(hex: 0x4FB4E3)
    static let brand300 = Color(hex: 0x9FD7F0)
    static let brand100 = Color(hex: 0xD0F2FF)
    static let brand50 = Color(hex: 0xE1F4FC)

    // Neutral (slate)
    static let n0 = Color(hex: 0xFFFFFF)
    static let n50 = Color(hex: 0xF8FAFC)
    static let n100 = Color(hex: 0xF1F5F9)
    static let n200 = Color(hex: 0xE2E8F0)
    static let n400 = Color(hex: 0x94A3B8)
    static let n600 = Color(hex: 0x64748B) // teks sekunder
    static let n900 = Color(hex: 0x0F172A) // teks utama, tombol primer

    // Aksen dan status
    static let record = Color(hex: 0xF25C2A) // titik merah saat merekam
    static let info = Color(hex: 0x3E73D6)
    static let infoBg = Color(hex: 0xE5EDFB)
    static let warn = Color(hex: 0xC98314)
    static let warnBg = Color(hex: 0xFBF0DC)
    static let danger = Color(hex: 0xD24343)
    static let dangerBg = Color(hex: 0xFBE6E6)
    static let success = Color(hex: 0x2E8A5C)
    static let successBg = Color(hex: 0xDFF2E8)
    static let neutralBg = Color(hex: 0xF1F5F9)
}
