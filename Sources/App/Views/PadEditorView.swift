import SwiftUI

struct ParamSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    var step: Float?
    let display: (Float) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                Spacer()
                Text(display(value)).font(Theme.mono(11)).foregroundStyle(Theme.text)
            }
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
    }
}

struct PadEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let pad: Int
    @State private var sensitivity: Float = 0.5
    @State private var tab = 0

    private var accent: Color { state.accent.color }
    private var cfg: PadConfig { state.project.pads[pad] }

    private func bind(_ keyPath: WritableKeyPath<PadConfig, Float>) -> Binding<Float> {
        Binding(
            get: { state.project.pads[pad][keyPath: keyPath] },
            set: { newValue in
                state.project.pads[pad][keyPath: keyPath] = newValue
                state.applyParams(pad)
            }
        )
    }

    private var gainDb: Binding<Float> {
        Binding(
            get: { 20 * log10(max(0.0001, state.project.pads[pad].gain)) },
            set: { db in
                state.project.pads[pad].gain = db <= -47.5 ? 0 : powf(10, db / 20)
                state.applyParams(pad)
            }
        )
    }

    private var name: Binding<String> {
        Binding(get: { state.project.pads[pad].name }, set: { text in
            state.project.pads[pad].name = text
            state.markDirty()
        })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        PillButton(title: "son", icon: "waveform", on: tab == 0, accent: accent) { tab = 0 }
                        PillButton(title: "effets", icon: "dial.medium", on: tab == 1, accent: accent) { tab = 1 }
                        Spacer()
                    }
                    if tab == 1 {
                        PadFxView(pad: pad)
                    } else if state.isBass(pad) {
                        BassSynthView(pad: pad)
                        polyPicker
                        basicSection
                        footer
                    } else if state.isKick(pad) {
                        KickSynthView(pad: pad)
                        polyPicker
                        paramsSection
                        footer
                    } else if state.hasSample(pad) {
                        kindPicker
                        waveformSection
                        if cfg.kind == .drum { chopSection }
                        polyPicker
                        paramsSection
                        footer
                    } else {
                        kindPicker
                        HStack(spacing: 6) {
                            PillButton(title: "synthé de kick", icon: "waveform.path", on: true, accent: accent) {
                                state.makeKick(pad: pad)
                            }
                            PillButton(title: "synthé de basse", icon: "waveform", on: true, accent: accent) {
                                state.makeBass(pad: pad)
                            }
                        }
                        Text("vide")
                            .font(Theme.mono(12)).foregroundStyle(Theme.dim)
                    }
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("pad \(state.padLabel(pad).lowercased())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("ok") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.background)
    }

    /// Voix simultanées. Les points du pad montrent les voix qui sonnent.
    private var polyPicker: some View {
        HStack(spacing: 6) {
            Text("voix").font(Theme.mono(11)).foregroundStyle(Theme.dim)
            ForEach([1, 2, 4, 8], id: \.self) { n in
                PillButton(title: n == 1 ? "mono" : "\(n)", on: cfg.poly == n, accent: accent) {
                    state.setPoly(n, pad: pad)
                }
            }
            Spacer()
        }
    }

    private var kindPicker: some View {
        HStack(spacing: 6) {
            ForEach(PadKind.allCases) { kind in
                PillButton(title: kind.title.lowercased(), icon: kind == .drum ? "square.split.2x2" : "music.note",
                           on: cfg.kind == kind, accent: accent) {
                    state.setKind(kind, pad: pad)
                }
            }
            Spacer()
        }
    }

    private var waveformSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("nom", text: name)
                .font(Theme.mono(14))
                .padding(8)
                .background(Theme.surface, in: Rectangle())
            WaveformView(peaks: state.peaks(for: pad), start: bind(\.start), end: bind(\.end),
                         slices: cfg.kind == .drum ? cfg.slices : [], accent: accent)
                .frame(height: 110)
            HStack {
                Text(String(format: "%.2f s", state.duration(for: pad)))
                    .font(Theme.mono(11)).foregroundStyle(Theme.dim)
                Spacer()
                PillButton(title: "inversé", icon: "arrow.left.arrow.right", on: cfg.reverse, accent: accent) {
                    state.project.pads[pad].reverse.toggle()
                    state.applyParams(pad)
                }
                PillButton(title: "écouter", icon: "play.fill", on: true, accent: accent) { state.preview(pad) }
            }
        }
    }

    private var chopSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("découpe · \(cfg.slices.count) chops").font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            HStack(spacing: 6) {
                PillButton(title: "aux attaques", accent: accent) {
                    state.rechop(pad: pad, method: .transients(sensitivity))
                }
                PillButton(title: "8 égaux", accent: accent) { state.rechop(pad: pad, method: .equal(8)) }
                PillButton(title: "16 égaux", accent: accent) { state.rechop(pad: pad, method: .equal(16)) }
            }
            ParamSlider(title: "sensibilité", value: $sensitivity, range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
        }
    }

    /// Réglages communs d'un pad synthé de basse.
    private var basicSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ParamSlider(title: "volume du pad", value: gainDb, range: -48...12) { db in
                db <= -47.5 ? "−∞" : String(format: "%+.1f dB", db)
            }
            ParamSlider(title: "pan", value: bind(\.pan), range: -1...1) { v in
                abs(v) < 0.02 ? "c" : (v < 0 ? String(format: "g %.0f", -v * 100) : String(format: "d %.0f", v * 100))
            }
            ParamSlider(title: "transposition", value: bind(\.pitch), range: -24...24, step: 1) { v in
                String(format: "%+.0f st", v)
            }
        }
    }

    private var paramsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ParamSlider(title: "volume", value: gainDb, range: -48...12) { db in
                db <= -47.5 ? "−∞" : String(format: "%+.1f dB", db)
            }
            ParamSlider(title: "pan", value: bind(\.pan), range: -1...1) { v in
                abs(v) < 0.02 ? "c" : (v < 0 ? String(format: "g %.0f", -v * 100) : String(format: "d %.0f", v * 100))
            }
            ParamSlider(title: "hauteur", value: bind(\.pitch), range: -24...24, step: 1) { v in
                String(format: "%+.0f st", v)
            }
            ParamSlider(title: "filtre", value: bind(\.filter), range: -1...1) { v in
                if abs(v) < 0.01 { return "off" }
                if v < 0 { return String(format: "lp %.0f Hz", 20000 * powf(0.0015, -v)) }
                return String(format: "hp %.0f Hz", 20 * powf(1000, v))
            }
            ParamSlider(title: "résonance", value: bind(\.reso), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            ParamSlider(title: "attaque", value: bind(\.attack), range: 0.5...500) { v in
                String(format: "%.1f ms", v)
            }
            ParamSlider(title: "fondu de fin", value: bind(\.release), range: 1...2000) { v in
                String(format: "%.0f ms", v)
            }
        }
    }

    private var footer: some View {
        HStack {
            if state.isKick(pad) || state.isBass(pad) {
                Text("vider = retour sample").font(Theme.mono(10)).foregroundStyle(Theme.dim)
            } else {
                PillButton(title: "normaliser", accent: accent) { state.normalizePad(pad) }
                PillButton(title: "→ synthé kick", accent: accent) { state.makeKick(pad: pad) }
            }
            Spacer()
            Button(role: .destructive) {
                state.clearPad(pad)
                dismiss()
            } label: {
                Text("vider le pad").font(Theme.mono(11, .medium))
            }
        }
    }
}
