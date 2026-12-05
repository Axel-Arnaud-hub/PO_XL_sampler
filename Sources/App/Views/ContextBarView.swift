import SwiftUI

/// Bandeau au-dessus de la grille : ce qui concerne le mode choisi.
struct ContextBarView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch state.mode {
            case .sounds: soundsBar
            case .play: playBar
            case .steps: stepsBar
            case .fx: caption("maintiens un effet pendant la lecture. plusieurs à la fois, c'est permis.")
            case .mix: mixBar
            case .patterns: patternsBar
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accent: Color { state.accent.color }

    private func caption(_ text: String) -> some View {
        Text(text).font(Theme.mono(11)).foregroundStyle(Theme.dim)
    }

    private var selectedTitle: some View {
        let cfg = state.selected
        return HStack(spacing: 6) {
            Text(state.padLabel(state.selectedPad)).font(Theme.mono(12, .semibold)).foregroundStyle(accent)
            Text(cfg.sampleFile != nil ? cfg.name : "vide").font(Theme.mono(12)).foregroundStyle(Theme.text).lineLimit(1)
            Text(cfg.kind == .drum ? "· batterie" : "· mélodique").font(Theme.mono(11)).foregroundStyle(Theme.dim)
        }
    }

    private var soundsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                BankPicker()
                Spacer()
            }
            selectedTitle
            caption(state.samplingArmed ? "maintiens un pad pour sampler dedans"
                    : "pads 1-8 mélodiques, 9-16 batterie (découpés à l'enregistrement)")
        }
    }

    private var playBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            selectedTitle
            if state.selected.kind == .drum {
                caption("\(max(1, state.selected.slices.count)) chops · chaque pad joue un morceau")
            } else {
                caption("\(noteNames[state.project.scaleRoot].lowercased()) \(state.project.scaleType.rawValue.lowercased()) · change la gamme dans réglages")
            }
        }
    }

    private var stepsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BankPicker()
                Spacer()
                if state.patternLength > 16 {
                    ForEach(0..<((state.patternLength + 15) / 16), id: \.self) { p in
                        PillButton(title: "\(p + 1)", on: state.page == p, accent: accent) { state.page = p }
                    }
                }
                Menu {
                    ForEach([8, 12, 16, 24, 32, 48, 64], id: \.self) { n in
                        Button("\(n) pas") { state.setPatternLength(n) }
                    }
                    Divider()
                    Button("effacer la piste", role: .destructive) { state.clearTrack() }
                    Button("effacer le pattern", role: .destructive) { state.clearPattern() }
                } label: {
                    Text("\(state.patternLength) pas ▾")
                        .font(Theme.mono(11, .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(Theme.text)
                        .background(Theme.raised, in: Capsule())
                }
            }
            TrackStrip()
            HStack(spacing: 6) {
                Text("p\(state.pattern + 1)").font(Theme.mono(11, .semibold)).foregroundStyle(accent)
                selectedTitle
            }
        }
    }

    private var mixBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BankPicker()
                Spacer()
                PillButton(title: "solo", on: state.soloMode, accent: accent) { state.soloMode.toggle() }
                PillButton(title: "tout réactiver", accent: accent) { state.clearMutes() }
            }
            ScopeView()
                .frame(height: 50)
        }
    }

    private var patternsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PillButton(title: "chaîne", icon: "link", on: state.chainMode, accent: accent) { state.chainMode.toggle() }
                if !state.project.chain.isEmpty {
                    PillButton(title: "vider", accent: accent) { state.clearChain() }
                }
                Spacer()
                Menu {
                    ForEach(0..<Layout.patterns, id: \.self) { p in
                        if p != state.pattern {
                            Button("vers p\(p + 1)") { state.copyPattern(to: p) }
                        }
                    }
                } label: {
                    Text("copier p\(state.pattern + 1) ▾")
                        .font(Theme.mono(11, .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(Theme.text)
                        .background(Theme.raised, in: Capsule())
                }
            }
            caption(state.project.chain.isEmpty
                    ? (state.chainMode ? "touche les patterns dans l'ordre" : "touche un pattern : il démarre à la fin du pattern en cours")
                    : "chaîne : " + state.project.chain.map { "p\($0 + 1)" }.joined(separator: " "))
        }
    }
}

/// Choix de la piste en mode Pas : un carré par pad de la banque.
struct TrackStrip: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<Layout.padsPerBank, id: \.self) { i in
                let pad = state.padIndex(i)
                let selected = pad == state.selectedPad
                let used = state.trackHasSteps(pad)
                Button {
                    state.selectedPad = pad
                } label: {
                    Text("\(i + 1)")
                        .font(Theme.mono(10, .semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .foregroundStyle(selected ? Color.black : (used ? Theme.text : Theme.dim))
                        .background(selected ? state.accent.color : (used ? Theme.raised : Theme.surface),
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Forme d'onde du master sur la durée d'un pas.
struct ScopeView: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: AppState

    var body: some View {
        Canvas { context, size in
            let n = min(live.scopeMin.count, live.scopeMax.count)
            guard n > 0 else { return }
            let mid = size.height / 2
            var center = Path()
            center.move(to: CGPoint(x: 0, y: mid))
            center.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(center, with: .color(Theme.line), lineWidth: 1)
            var path = Path()
            for i in 0..<n {
                let x = (CGFloat(i) + 0.5) / CGFloat(n) * size.width
                let top = mid - CGFloat(min(1, max(-1, live.scopeMax[i]))) * mid
                let bottom = mid - CGFloat(min(1, max(-1, live.scopeMin[i]))) * mid
                path.move(to: CGPoint(x: x, y: top))
                path.addLine(to: CGPoint(x: x, y: max(bottom, top + 1)))
            }
            context.stroke(path, with: .color(state.accent.color), lineWidth: max(1, size.width / CGFloat(n) - 1))
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
    }
}
