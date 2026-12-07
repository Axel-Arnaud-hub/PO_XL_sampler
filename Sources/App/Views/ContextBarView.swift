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
            case .fx: fxBar
            case .mix: mixBar
            case .patterns: patternsBar
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accent: Color { state.accent.color }

    private func caption(_ text: String) -> some View {
        Text(text).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1)
    }

    private var selectedTitle: some View {
        let cfg = state.selected
        return HStack(spacing: 6) {
            Text(">").font(Theme.mono(12, .bold)).foregroundStyle(Theme.dim)
            Text(state.padLabel(state.selectedPad)).font(Theme.mono(12, .semibold)).foregroundStyle(accent)
            Text(cfg.hasContent ? cfg.name : "empty").font(Theme.mono(12)).foregroundStyle(Theme.text).lineLimit(1)
            Text((cfg.kind == .drum ? "· drum" : "· mel") + (cfg.poly > 1 ? " · poly \(cfg.poly)" : "")).font(Theme.mono(11)).foregroundStyle(Theme.dim)
        }
    }

    private var soundsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                BankPicker()
                Spacer()
            }
            if let src = state.copySource {
                HStack(spacing: 6) {
                    PillButton(title: "sound", on: !state.copyWithSteps, accent: accent) { state.copyWithSteps = false }
                    PillButton(title: "sound + steps", on: state.copyWithSteps, accent: accent) { state.copyWithSteps = true }
                    Spacer()
                    PillButton(title: "cancel", accent: accent) { state.cancelCopy() }
                }
                caption("> copy \(state.padLabel(src).lowercased()) →")
            } else if let stage = state.resampleStage {
                HStack(spacing: 6) {
                    ForEach(AppState.ResampleSource.allCases) { src in
                        PillButton(title: src.title, on: state.resampleSource == src, accent: accent) {
                            state.setResampleSource(src)
                        }
                    }
                    Spacer()
                }
                caption(resampleCaption(stage))
            } else {
                HStack(spacing: 6) {
                    selectedTitle
                    Spacer(minLength: 4)
                    if let pos = state.swapPosition(state.selectedPad) {
                        Text(pos).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                        PillButton(title: "◀", accent: accent) { state.swapSample(-1) }
                        PillButton(title: "▶", accent: accent) { state.swapSample(1) }
                    }
                }
            }
        }
    }

    private func resampleCaption(_ stage: AppState.ResampleStage) -> String {
        switch stage {
        case .source: return "> source ?"
        case .destination(let src):
            let what = state.resampleSource == .pattern ? "pattern \(state.pattern + 1)"
                                                         : state.padLabel(src).lowercased()
            return "> \(what) →"
        }
    }

    private var playBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            selectedTitle
            if state.selected.kind == .drum {
                caption("\(max(1, state.selected.slices.count)) chops")
            } else {
                caption("\(noteNames[state.project.scaleRoot]) \(state.project.scaleType.title)")
            }
            HStack(spacing: 6) {
                Text("arp").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                ForEach([(0, "off"), (1, "up"), (2, "down"), (3, "up-dn")], id: \.0) { m in
                    PillButton(title: m.1, on: state.project.arpMode == m.0, accent: accent) { state.setArp(mode: m.0) }
                }
                Spacer()
            }
            if state.project.arpMode > 0 {
                HStack(spacing: 6) {
                    ForEach([(Float(2), "1/8"), (Float(1), "1/16"), (Float(0.5), "1/32")], id: \.1) { r in
                        PillButton(title: r.1, on: state.project.arpRate == r.0, accent: accent) { state.setArp(rate: r.0) }
                    }
                    Spacer()
                }
            }
        }
    }

    private var stepsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BankPicker()
                Text("♪ " + state.activeNoteLabel(state.selectedPad))
                    .font(Theme.mono(11, .medium)).foregroundStyle(accent).lineLimit(1)
                Spacer()
                PillButton(title: "roll", on: state.rollView, accent: accent) { state.rollView.toggle() }
                if state.trackLength > 16 {
                    ForEach(0..<((state.trackLength + 15) / 16), id: \.self) { p in
                        PillButton(title: "\(p + 1)", on: state.page == p, accent: accent) { state.page = p }
                    }
                }
                Menu {
                    Section("track length \(state.padLabel(state.selectedPad).lowercased())") {
                        ForEach([3, 4, 5, 6, 7, 8, 12, 16, 24, 32, 48, 64], id: \.self) { n in
                            Button("\(n) steps") { state.setTrackLength(n) }
                        }
                    }
                    Menu("copy track → pattern") {
                        ForEach(0..<Layout.patterns, id: \.self) { p in
                            if p != state.pattern {
                                Button("p\(p + 1)") { state.copyTrack(to: p) }
                            }
                        }
                    }
                    Divider()
                    Button("clear track", role: .destructive) { state.clearTrack() }
                    Button("clear fx", role: .destructive) { state.clearFxAutomation() }
                    Button("clear pattern", role: .destructive) { state.clearPattern() }
                } label: {
                    Text("\(state.trackLength)/\(state.patternLength) steps ▾")
                        .font(Theme.mono(11, .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(Theme.text)
                        .termBox(Theme.lineStrong)
                }
            }
            TrackStrip()
            HStack(spacing: 6) {
                Text("p\(state.pattern + 1)").font(Theme.mono(11, .semibold)).foregroundStyle(accent)
                selectedTitle
            }
        }
    }

    /// Mode fx : « no fx » tenu coupe tout (et s'enregistre avec ●), comme sur le PO-33.
    private var fxBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Spacer()
                PillButton(title: "roll", on: state.fxRollView, accent: accent) {
                    state.fxRollView.toggle()
                    if state.fxRollView { state.fxEditMode = false }
                }
                if !state.fxRollView {
                    PillButton(title: "edit", on: state.fxEditMode, accent: accent) { state.fxEditMode.toggle() }
                }
            }
            .confirmationDialog("fx", isPresented: Binding(get: { state.fxSlotPicking != nil },
                                                          set: { if !$0 { state.fxSlotPicking = nil } })) {
                if let cell = state.fxSlotPicking {
                    ForEach(0..<fxCount, id: \.self) { fx in
                        Button((state.project.fxSlots.contains(fx) ? "· " : "") + fxNames[fx]) {
                            state.setFxSlot(cell, fx: fx)
                        }
                    }
                    Button("empty", role: .destructive) { state.setFxSlot(cell, fx: -1) }
                }
            }
            Text("no fx")
                .font(Theme.mono(13, .heavy))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(state.noFxHeld ? Theme.onAccent : Theme.text)
                .background(state.noFxHeld ? accent : Theme.background)
                .termBox(state.noFxHeld ? accent : Theme.lineStrong)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if !state.noFxHeld { state.setNoFx(true) } }
                        .onEnded { _ in state.setNoFx(false) }
                )
        }
    }

    private var mixBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BankPicker()
                Spacer()
                PillButton(title: "solo", on: state.soloMode, accent: accent) { state.soloMode.toggle() }
                PillButton(title: "unmute", accent: accent) { state.clearMutes() }
            }
            busRow
            ScopeView()
                .frame(height: 50)
        }
    }

    /// Bus d'effets : tap = muet, appui long = réglages, + = nouveau bus.
    private var busRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("bus").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                ForEach(state.project.buses) { b in
                    Text(b.name)
                        .font(Theme.mono(11, .medium))
                        .strikethrough(b.muted)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(b.muted ? Theme.dim : Theme.onAccent)
                        .background(b.muted ? Theme.background : accent)
                        .overlay(Rectangle().stroke(b.muted ? Theme.lineStrong : accent, lineWidth: 1))
                        .contentShape(Rectangle())
                        .onTapGesture { state.toggleBusMute(b.slot) }
                        .onLongPressGesture(minimumDuration: 0.4) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            state.editingBus = AppState.BusRef(slot: b.slot)
                        }
                }
                if state.project.buses.count < FxBus.maxBuses {
                    Menu {
                        ForEach(BusType.allCases) { t in
                            Button(t.title) { state.addBus(t) }
                        }
                    } label: {
                        Text("+")
                            .font(Theme.mono(13, .semibold))
                            .frame(width: 32, height: 28)
                            .foregroundStyle(Theme.text)
                            .overlay(Rectangle().stroke(Theme.lineStrong, lineWidth: 1))
                    }
                }
            }
        }
    }

    private var patternsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                PillButton(title: "chain", icon: "link", on: state.chainMode, accent: accent) { state.chainMode.toggle() }
                if !state.project.chain.isEmpty {
                    PillButton(title: "play chain", on: state.project.chainOn, accent: accent) { state.toggleChainPlayback() }
                    PillButton(title: "clear", accent: accent) { state.clearChain() }
                }
                Spacer()
                Menu {
                    ForEach(0..<Layout.patterns, id: \.self) { p in
                        if p != state.pattern {
                            Button("to p\(p + 1)") { state.copyPattern(to: p) }
                        }
                    }
                } label: {
                    Text("copy p\(state.pattern + 1) ▾")
                        .font(Theme.mono(11, .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(Theme.text)
                        .termBox(Theme.lineStrong)
                }
            }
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
                        .foregroundStyle(selected ? Theme.onAccent : (used ? Theme.text : Theme.dim))
                        .background(selected ? state.accent.color : (used ? Theme.raised : Theme.background))
                        .termBox()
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
        .background(Theme.background)
        .termBox()
    }
}
