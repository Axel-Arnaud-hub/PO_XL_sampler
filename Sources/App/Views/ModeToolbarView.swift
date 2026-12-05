import SwiftUI

/// Commandes propres au mode choisi, au-dessus de la grille.
struct ModeToolbarView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        switch state.mode {
        case .play: playBar
        case .steps: stepsBar
        case .keys: keysBar
        case .fx: hint("Maintiens un effet pendant la lecture. Plusieurs à la fois, c'est permis.")
        case .mix: mixBar
        case .patterns: patternsBar
        }
    }

    private var padName: String {
        let cfg = state.project.pads[state.selectedPad]
        let bankLetter = ["A", "B", "C", "D"][state.selectedPad / Layout.padsPerBank]
        let number = state.selectedPad % Layout.padsPerBank + 1
        return cfg.sampleFile != nil ? "\(bankLetter)\(number) · \(cfg.name)" : "\(bankLetter)\(number) · vide"
    }

    private var playBar: some View {
        HStack {
            Text(padName).font(.system(.subheadline, design: .monospaced)).lineLimit(1)
            Spacer()
            if state.samplingArmed {
                Text("Maintiens un pad pour sampler").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var stepsBar: some View {
        VStack(spacing: 6) {
            // choix de la piste : un bouton par pad de la banque
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(0..<Layout.padsPerBank, id: \.self) { i in
                        let pad = state.padIndex(i)
                        let selected = pad == state.selectedPad
                        let used = state.trackHasSteps(pad)
                        Button {
                            state.selectedPad = pad
                        } label: {
                            Text("\(i + 1)")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .frame(width: 30, height: 26)
                                .background(selected ? Color.orange : (used ? Color(white: 0.3) : Color(white: 0.12)),
                                            in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(selected ? Color.black : Color.white)
                        }
                    }
                }
            }
            HStack {
                Text("P\(state.pattern + 1) · \(padName)")
                    .font(.system(.caption, design: .monospaced)).lineLimit(1)
                Spacer()
                if state.patternLength > 16 {
                    Picker("Page", selection: $state.page) {
                        ForEach(0..<((state.patternLength + 15) / 16), id: \.self) { p in
                            Text("\(p + 1)").tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
                Menu {
                    ForEach([8, 12, 16, 24, 32, 48, 64], id: \.self) { n in
                        Button("\(n) pas") { state.setPatternLength(n) }
                    }
                    Divider()
                    Button("Effacer la piste", role: .destructive) { state.clearTrack() }
                    Button("Effacer le pattern", role: .destructive) { state.clearPattern() }
                } label: {
                    Text("\(state.patternLength) pas ▾").font(.caption)
                }
            }
        }
    }

    private var keysBar: some View {
        HStack {
            Text(padName).font(.system(.subheadline, design: .monospaced)).lineLimit(1)
            Spacer()
            Text("\(noteNames[state.project.scaleRoot]) \(state.project.scaleType.rawValue)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var mixBar: some View {
        HStack {
            Toggle("Solo", isOn: $state.soloMode)
                .toggleStyle(.button)
            Text(state.soloMode ? "Touche = solo" : "Touche = mute")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Tout réactiver") { state.clearMutes() }
                .font(.caption)
        }
    }

    private var patternsBar: some View {
        HStack {
            Toggle("Chaîne", isOn: $state.chainMode)
                .toggleStyle(.button)
            Text(state.project.chain.isEmpty ? (state.chainMode ? "Touche les patterns dans l'ordre" : "Touche = choisir")
                 : state.project.chain.map { "P\($0 + 1)" }.joined(separator: " "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Menu {
                Button("Vider la chaîne", role: .destructive) { state.clearChain() }
                Menu("Copier P\(state.pattern + 1) vers") {
                    ForEach(0..<Layout.patterns, id: \.self) { p in
                        if p != state.pattern {
                            Button("P\(p + 1)") { state.copyPattern(to: p) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private func hint(_ text: String) -> some View {
        HStack {
            Text(text).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }
}
