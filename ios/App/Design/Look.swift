import SwiftUI

/// The colour the person chose. Wine is LocalFlow's own.
enum Look: String, CaseIterable, Identifiable {
    case wine, blue, teal, olive, copper, graphite

    static let key = "look.color"
    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .wine: LocalizedStringResource("Wine")
        case .blue: LocalizedStringResource("Blue")
        case .teal: LocalizedStringResource("Teal")
        case .olive: LocalizedStringResource("Olive")
        case .copper: LocalizedStringResource("Copper")
        case .graphite: LocalizedStringResource("Graphite")
        }
    }

    /// White is written on deep, main, bright, fill and fillEnd; accent is written on soft. LookTests checks that all of it can be read.
    struct Palette {
        let deep, main, bright: UInt32
        /// In the dark; in the light, main and bright take their place.
        let accent, accentEnd, fill, fillEnd: UInt32
        let soft, softDark: UInt32
    }

    var palette: Palette {
        switch self {
        case .wine: Palette(deep: 0x2E0E17, main: 0x662032, bright: 0x8C3049, accent: 0xDBA1AF, accentEnd: 0xC98094, fill: 0xB04664, fillEnd: 0xB94B69, soft: 0xF3E8EB, softDark: 0x33202D)
        case .blue: Palette(deep: 0x0A1A33, main: 0x17406F, bright: 0x2563A0, accent: 0x9DC3EA, accentEnd: 0x7FAEDD, fill: 0x3A74B4, fillEnd: 0x3F79BA, soft: 0xE6EEF7, softDark: 0x172A42)
        case .teal: Palette(deep: 0x06231F, main: 0x0F5A57, bright: 0x1A746E, accent: 0x8FD0CA, accentEnd: 0x72BAB3, fill: 0x21776F, fillEnd: 0x247E77, soft: 0xE2F1F0, softDark: 0x14302F)
        case .olive: Palette(deep: 0x16200F, main: 0x3A5226, bright: 0x4F7133, accent: 0xB9D19D, accentEnd: 0xA2BE83, fill: 0x557737, fillEnd: 0x5A7D3B, soft: 0xEBF1E4, softDark: 0x202B1C)
        case .copper: Palette(deep: 0x2C1508, main: 0x7A3D16, bright: 0x99502A, accent: 0xEAB68F, accentEnd: 0xD89F74, fill: 0xA85B2C, fillEnd: 0xAC5F30, soft: 0xF7EBE1, softDark: 0x33241B)
        case .graphite: Palette(deep: 0x111318, main: 0x333842, bright: 0x555C69, accent: 0xC3C9D4, accentEnd: 0xA9B1BF, fill: 0x5D6573, fillEnd: 0x656D7C, soft: 0xECEEF2, softDark: 0x242936)
        }
    }

    func color(_ part: Brand.Part) -> Color {
        let p = palette
        return switch part {
        case .deep: Color(light: p.deep, dark: p.deep)
        case .main: Color(light: p.main, dark: p.main)
        case .bright: Color(light: p.bright, dark: p.bright)
        case .accent: Color(light: p.main, dark: p.accent)
        case .accentEnd: Color(light: p.bright, dark: p.accentEnd)
        case .fill: Color(light: p.main, dark: p.fill)
        case .fillEnd: Color(light: p.bright, dark: p.fillEnd)
        case .soft: Color(light: p.soft, dark: p.softDark)
        }
    }
}

extension EnvironmentValues {
    @Entry var look = Look.wine
}

/// A part of the chosen colour: .brand(.accent)
struct Brand: ShapeStyle {
    enum Part { case deep, main, bright, accent, accentEnd, fill, fillEnd, soft }
    let part: Part
    func resolve(in environment: EnvironmentValues) -> Color { environment.look.color(part) }
}

extension ShapeStyle where Self == Brand {
    static func brand(_ part: Brand.Part) -> Brand { Brand(part: part) }
}

struct BrandGradient: ShapeStyle {
    let from: Brand.Part
    let to: Brand.Part
    var start = UnitPoint.topLeading
    var end = UnitPoint.bottomTrailing
    func resolve(in environment: EnvironmentValues) -> LinearGradient {
        LinearGradient(colors: [environment.look.color(from), environment.look.color(to)], startPoint: start, endPoint: end)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "look.appearance"
    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .system: LocalizedStringResource("System")
        case .light: LocalizedStringResource("Light")
        case .dark: LocalizedStringResource("Dark")
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Dresses the whole window, with its sheets and Apple's own pages. preferredColorScheme does not always go back to the system's.
struct WindowLook: UIViewRepresentable {
    let look: Look
    let appearance: Appearance

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.look = look
        probe.appearance = appearance
        probe.dress()
    }

    final class Probe: UIView {
        var look = Look.wine
        var appearance = Appearance.system

        override func didMoveToWindow() {
            super.didMoveToWindow()
            dress()
        }

        func dress() {
            window?.overrideUserInterfaceStyle = appearance.style
            window?.tintColor = UIColor(look.color(.accent))
        }
    }
}
