import AppKit
import PlayerCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "" }
        return String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

/// Szata graficzna. Nową dodaje się jednym wpisem w `all`.
struct Skin: Identifiable {
    let id: String
    let name: String
    let scheme: ColorScheme
    let background: Color
    let panel: [Color]        // gradient górnej części, od góry
    let display: Color        // tło „wyświetlacza”
    let ink: Color            // napisy na wyświetlaczu
    var accent: Color
    var design: Font.Design = .default

    static let all = [
        Skin(id: "dark", name: "Ciemna", scheme: .dark, background: Color(hex: 0x1E1E20),
             panel: [Color(hex: 0x2B2B2E), Color(hex: 0x252528)], display: .clear, ink: .white, accent: Color(hex: 0xFF9E26)),
        Skin(id: "light", name: "Jasna", scheme: .light, background: Color(hex: 0xFFFFFF),
             panel: [Color(hex: 0xF4F5F7), Color(hex: 0xE6E8EC)], display: .white, ink: Color(hex: 0x1C1E21), accent: Color(hex: 0x1F6FEB)),
        Skin(id: "classic", name: "Klasyczna", scheme: .dark, background: Color(hex: 0x15181B),
             panel: [Color(hex: 0x6B737C), Color(hex: 0x32373D)], display: Color(hex: 0x050A05), ink: Color(hex: 0x6CFF6C),
             accent: Color(hex: 0x39E05A), design: .monospaced),
        Skin(id: "neon", name: "Neon", scheme: .dark, background: Color(hex: 0x10081F),
             panel: [Color(hex: 0x2A1252), Color(hex: 0x170B30)], display: Color(hex: 0x0A0418), ink: Color(hex: 0x55F0FF),
             accent: Color(hex: 0xFF3DCB), design: .rounded),
    ]

    init(id: String, name: String, scheme: ColorScheme, background: Color, panel: [Color], display: Color,
         ink: Color, accent: Color, design: Font.Design = .default) {
        (self.id, self.name, self.scheme, self.background, self.panel) = (id, name, scheme, background, panel)
        (self.display, self.ink, self.accent, self.design) = (display, ink, accent, design)
    }

    static func current(_ settings: PlayerCore.Settings) -> Skin {
        var skin = all.first { $0.id == settings.skin } ?? all[0]
        if let hex = UInt32(settings.accent, radix: 16) { skin.accent = Color(hex: hex) }
        return skin
    }
}

extension View {
    func skinned(_ skin: Skin) -> some View {
        fontDesign(skin.design)
            .tint(skin.accent)
            .background(skin.background)
            .preferredColorScheme(skin.scheme)
            .environment(\.colorScheme, skin.scheme)
    }
}

@MainActor
func prompt(_ title: String, value: String = "") -> String? {
    let alert = NSAlert()
    alert.messageText = title
    let field = NSTextField(string: value)
    field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: String(localized: "Anuluj"))
    alert.window.initialFirstResponder = field
    return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
}
