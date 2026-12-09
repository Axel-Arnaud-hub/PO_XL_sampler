import SwiftUI
import UIKit

/// Couleur qui change entre le mode sombre et le mode clair.
func dyn(_ dark: UIColor, _ light: UIColor) -> UIColor {
    UIColor { $0.userInterfaceStyle == .light ? light : dark }
}

private func rgb(_ hex: UInt32) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Couleur d'accent, au choix dans Réglages. En mode clair, une version plus soutenue.
enum Accent: String, CaseIterable, Identifiable {
    case lime = "lime"
    case white = "blanc"
    case red = "rouge"
    case cyan = "cyan"
    case pink = "rose"
    case orange = "orange"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lime: return "lime"
        case .white: return "white"
        case .red: return "red"
        case .cyan: return "cyan"
        case .pink: return "pink"
        case .orange: return "orange"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .lime: return dyn(rgb(0xD6FF3D), rgb(0x4F6B00))
        case .white: return dyn(rgb(0xF2F2EE), rgb(0x1C1B18))
        case .red: return dyn(rgb(0xFF3B30), rgb(0xC8281E))
        case .cyan: return dyn(rgb(0x3DE6FF), rgb(0x007A93))
        case .pink: return dyn(rgb(0xFF4FD9), rgb(0xB8187F))
        case .orange: return dyn(rgb(0xFF8C1A), rgb(0xB85600))
        }
    }

    var color: Color { Color(uiColor: uiColor) }

    /// Version sombre de l'accent, pour les visualiseurs (toujours sur fond noir).
    var visTint: VisColor {
        let c = uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return VisColor(Double(r) * 255, Double(g) * 255, Double(b) * 255)
    }
}

/// Mode d'affichage, au choix dans Réglages.
enum Appearance: String, CaseIterable, Identifiable {
    case dark = "sombre"
    case light = "clair"
    case system = "auto"
    var id: String { rawValue }
    var title: String { self == .dark ? "dark" : (self == .light ? "light" : "auto") }
    var scheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum Theme {
    // DA « Terminal » : cadres fins, angles droits, tout en mono.
    // Sombre : noir et gris chauds. Clair : blanc cassé beige et encre.
    static let uiBackground = dyn(rgb(0x000000), rgb(0xF1ECE1))
    static let uiSurface = dyn(rgb(0x0B0B0A), rgb(0xE9E3D6))
    static let uiRaised = dyn(rgb(0x141412), rgb(0xE0D9CA))
    static let uiLine = dyn(rgb(0x2A2A26), rgb(0xCDC5B4))
    static let uiLineStrong = dyn(rgb(0x3A3A34), rgb(0xB3A994))
    static let uiText = dyn(rgb(0xD8D8D0), rgb(0x1C1B18))
    static let uiDim = dyn(rgb(0x8A8A80), rgb(0x6B6558))
    static let uiFaint = dyn(rgb(0x6B6B63), rgb(0x9A9282))
    /// Texte posé sur la couleur d'accent.
    static let uiOnAccent = dyn(rgb(0x000000), rgb(0xF6F2EA))

    static let background = Color(uiColor: uiBackground)
    static let surface = Color(uiColor: uiSurface)
    static let raised = Color(uiColor: uiRaised)
    static let line = Color(uiColor: uiLine)
    static let lineStrong = Color(uiColor: uiLineStrong)
    static let text = Color(uiColor: uiText)
    static let dim = Color(uiColor: uiDim)
    static let onAccent = Color(uiColor: uiOnAccent)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Petit bouton "pilule", allumé ou non.
struct PillButton: View {
    let title: String
    var icon: String?
    var on = false
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(Theme.mono(11, .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(on ? Theme.onAccent : Theme.text)
            .background(on ? accent : Theme.background)
            .overlay(Rectangle().stroke(on ? accent : Theme.lineStrong, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Sélecteur de banque A B C D.
struct BankPicker: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            Text("bank").font(Theme.mono(11)).foregroundStyle(Theme.dim).padding(.trailing, 4)
            ForEach(0..<Layout.banks, id: \.self) { b in
                Button {
                    state.setBank(b)
                } label: {
                    Text(state.bank == b ? "[\(bankNames[b])]" : bankNames[b])
                        .font(Theme.mono(12, .bold))
                        .frame(width: 30, height: 28)
                        .foregroundStyle(state.bank == b ? state.accent.color : Theme.dim)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

extension View {
    /// Cadre fin à angles droits, la signature de la DA.
    func termBox(_ color: Color = Theme.line) -> some View {
        overlay(Rectangle().stroke(color, lineWidth: 1))
    }
}
