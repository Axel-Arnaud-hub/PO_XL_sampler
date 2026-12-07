import SwiftUI

/// Onglet pat : la chaîne en 16 cases (pattern + répétitions), façon song mode.
/// Tap sur une case = la choisir ; avec « chain » allumé, tap sur un pattern = le mettre dans la case.
struct ChainSlotsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    private var accent: Color { state.accent.color }

    var body: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
                ForEach(0..<AppState.chainSlots, id: \.self) { i in slot(i) }
            }
            HStack(spacing: 6) {
                PillButton(title: "◀", accent: accent) { state.chainMove(-1) }
                PillButton(title: "▶", accent: accent) { state.chainMove(1) }
                Spacer(minLength: 4)
                PillButton(title: "−", accent: accent) { state.chainRepeat(-1) }
                Text(state.chainSel < state.project.chain.count ? "×\(state.chainReps(state.chainSel))" : "–")
                    .font(Theme.mono(13, .bold)).foregroundStyle(accent)
                    .frame(width: 34)
                PillButton(title: "+", accent: accent) { state.chainRepeat(1) }
                Spacer(minLength: 4)
                PillButton(title: "dup", accent: accent) { state.chainDuplicate() }
                PillButton(title: "✕", accent: accent) { state.chainDelete() }
            }
        }
    }

    private func slot(_ i: Int) -> some View {
        let chain = state.project.chain
        let filled = i < chain.count
        let selected = i == state.chainSel
        let now = filled && live.chainSlot == i
        let reps = state.chainReps(i)
        let sub = !filled ? "" : (now && reps > 1 ? "\(live.chainRep + 1)/\(reps)" : "×\(reps)")
        return Button { state.chainSelect(i) } label: {
            VStack(spacing: 1) {
                Text(filled ? "p\(chain[i] + 1)" : "\(i + 1)")
                    .font(Theme.mono(12, .bold))
                Text(sub).font(Theme.mono(9)).opacity(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .foregroundStyle(now ? Theme.onAccent : (filled ? Theme.text : Theme.lineStrong))
            .background(now ? accent : (filled ? Theme.raised : Theme.background))
            .overlay(Rectangle().stroke(selected ? accent : Theme.line, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }
}
