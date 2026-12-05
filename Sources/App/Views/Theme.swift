import SwiftUI
import UIKit

/// Couleur d'accent, au choix dans Réglages. Tout le reste est noir et gris.
enum Accent: String, CaseIterable, Identifiable {
    case lime = "lime"
    case white = "blanc"
    case red = "rouge"
    case cyan = "cyan"
    case pink = "rose"
    case orange = "orange"
    var id: String { rawValue }

    var uiColor: UIColor {
        switch self {
        case .lime: return UIColor(red: 0.84, green: 1.00, blue: 0.24, alpha: 1)
        case .white: return UIColor(white: 0.95, alpha: 1)
        case .red: return UIColor(red: 1.00, green: 0.23, blue: 0.19, alpha: 1)
        case .cyan: return UIColor(red: 0.24, green: 0.90, blue: 1.00, alpha: 1)
        case .pink: return UIColor(red: 1.00, green: 0.31, blue: 0.85, alpha: 1)
        case .orange: return UIColor(red: 1.00, green: 0.55, blue: 0.10, alpha: 1)
        }
    }

    var color: Color { Color(uiColor: uiColor) }
}

enum Theme {
    static let background = Color.black
    static let surface = Color(white: 0.06)
    static let raised = Color(white: 0.10)
    static let line = Color(white: 0.16)
    static let text = Color(white: 0.93)
    static let dim = Color(white: 0.45)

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
            .foregroundStyle(on ? Color.black : Theme.text)
            .background(on ? accent : Theme.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Sélecteur de banque A B C D.
struct BankPicker: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<Layout.banks, id: \.self) { b in
                Button {
                    state.setBank(b)
                } label: {
                    Text(bankNames[b])
                        .font(Theme.mono(12, .semibold))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(state.bank == b ? Color.black : Theme.dim)
                        .background(state.bank == b ? state.accent.color : Theme.raised,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
