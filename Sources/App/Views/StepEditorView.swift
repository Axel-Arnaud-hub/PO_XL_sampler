import SwiftUI

/// Réglages d'un pas (appui long en mode pas) : note ou chop, vélocité, début et fin du sample, retrigger.
struct StepEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let ref: AppState.StepRef

    @State private var note = 0
    @State private var velocity: Float = 1
    @State private var custom = false     // début et fin propres au pas
    @State private var start: Float = 0
    @State private var end: Float = 1
    @State private var retrig = 1
    @State private var loaded = false
    @State private var chord: [Int] = []  // notes jouées en plus sur ce pas

    private var cfg: PadConfig { state.project.pads[ref.pad] }
    private var accent: Color { state.accent.color }
    private var drum: Bool { cfg.kind == .drum }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("> step \(ref.step + 1) · \(state.padLabel(ref.pad).lowercased()) \(cfg.name)")
                    .font(Theme.mono(13, .bold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                PillButton(title: "play", icon: "play.fill", on: true, accent: accent) {
                    commit()
                    state.auditionStep(ref)
                }
            }

            // note (pad mélodique) ou chop (pad batterie)
            HStack(spacing: 6) {
                Text(drum ? "chop" : "note").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                PillButton(title: "−", accent: accent) { note = max(drum ? 0 : -48, note - 1); commit() }
                Text(drum ? "\(note + 1)" : state.noteLabel(note))
                    .font(Theme.mono(15, .heavy)).foregroundStyle(accent)
                    .frame(minWidth: 56)
                PillButton(title: "+", accent: accent) {
                    note = min(drum ? max(0, cfg.slices.count - 1) : 48, note + 1)
                    commit()
                }
                if !drum {
                    PillButton(title: "−12", accent: accent) { note = max(-48, note - 12); commit() }
                    PillButton(title: "+12", accent: accent) { note = min(48, note + 12); commit() }
                }
                Spacer()
            }

            // accord : notes (ou chops) jouées en même temps
            ForEach(chord.indices, id: \.self) { i in
                HStack(spacing: 6) {
                    Text("+").font(Theme.mono(11)).foregroundStyle(Theme.dim).frame(width: 30, alignment: .leading)
                    PillButton(title: "−", accent: accent) { moveChord(i, -1) }
                    Text(drum ? "\(chord[i] + 1)" : state.noteLabel(chord[i]))
                        .font(Theme.mono(15, .heavy)).foregroundStyle(accent)
                        .frame(minWidth: 56)
                    PillButton(title: "+", accent: accent) { moveChord(i, 1) }
                    if !drum {
                        PillButton(title: "−12", accent: accent) { moveChord(i, -12) }
                        PillButton(title: "+12", accent: accent) { moveChord(i, 12) }
                    }
                    PillButton(title: "✕", accent: accent) {
                        chord.remove(at: i)
                        state.setStepChord(ref, chord)
                    }
                    Spacer()
                }
            }
            if chord.count < 3 {
                PillButton(title: "+ note", accent: accent) {
                    let base = chord.last ?? note
                    let next = drum ? min(max(0, cfg.slices.count - 1), base + 1) : min(48, base + 4)
                    chord.append(next)
                    state.setStepChord(ref, chord)
                }
            }

            ParamSlider(title: "velocity", value: Binding(get: { velocity }, set: { velocity = $0; commit() }),
                        range: 0...1) { v in String(format: "%.0f %%", v * 100) }

            // début et fin du sample pour ce pas
            HStack(spacing: 6) {
                PillButton(title: "pad start/end", on: !custom, accent: accent) { custom = false; commit() }
                PillButton(title: "per step", on: custom, accent: accent) {
                    if !custom {
                        custom = true
                        start = cfg.start
                        end = cfg.end
                    }
                    commit()
                }
                Spacer()
            }
            if custom && cfg.sampleFile != nil {
                WaveformView(peaks: state.peaks(for: ref.pad),
                             start: Binding(get: { start }, set: { start = $0; commit() }),
                             end: Binding(get: { end }, set: { end = $0; commit() }),
                             accent: accent,
                             detail: { lo, hi in state.zoomPeaks(ref.pad, from: lo, to: hi, normalize: false) })
                    .frame(height: 96)
            }

            HStack(spacing: 6) {
                Text("retrig").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                ForEach([1, 2, 3, 4, 6, 8], id: \.self) { n in
                    PillButton(title: n == 1 ? "off" : "×\(n)", on: retrig == n, accent: accent) {
                        retrig = n
                        commit()
                    }
                }
                Spacer()
            }

            HStack {
                Button(role: .destructive) {
                    sc_set_step(state.core, Int32(ref.pattern), Int32(ref.pad), Int32(ref.step), 0, 0)
                    sc_set_step_detail(state.core, Int32(ref.pattern), Int32(ref.pad), Int32(ref.step), -1, -1, 0)
                    state.stepsVersion &+= 1
                    state.markDirty()
                    dismiss()
                } label: {
                    Text("clear step").font(Theme.mono(11, .medium))
                }
                Spacer()
                Button("ok") { dismiss() }.font(Theme.mono(13, .bold))
            }
        }
        .padding()
        .background(Theme.background)
        .presentationDetents([.height(custom ? 460 : 370)])
        .presentationBackground(Theme.background)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        let d = state.stepDetail(ref)
        note = d.note
        velocity = d.velocity < 0.006 ? 0 : d.velocity
        custom = d.start >= 0 || d.end >= 0
        start = d.start >= 0 ? d.start : cfg.start
        end = d.end >= 0 ? d.end : cfg.end
        retrig = max(1, d.retrig)
        chord = state.stepChord(ref)
        loaded = true
    }

    private func moveChord(_ i: Int, _ delta: Int) {
        guard chord.indices.contains(i) else { return }
        let lo = drum ? 0 : -48, hi = drum ? max(0, cfg.slices.count - 1) : 48
        chord[i] = min(hi, max(lo, chord[i] + delta))
        state.setStepChord(ref, chord)
    }

    private func commit() {
        guard loaded else { return }
        // 0 % : pas muet (coupe un pad mono), gardé allumé avec la plus petite vélocité
        state.setStepDetail(ref, note: note, velocity: max(0.001, velocity),
                            start: custom ? start : -1, end: custom ? end : -1,
                            retrig: retrig > 1 ? retrig : 0)
    }
}
