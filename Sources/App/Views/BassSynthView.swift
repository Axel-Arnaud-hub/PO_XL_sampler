import SwiftUI

/// Écran du synthé de basse : forme d'onde d'une note, presets, mini-clavier, réglages.
struct BassSynthView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int

    private var accent: Color { state.accent.color }
    private var bass: BassParams { state.project.pads[pad].bass ?? BassParams() }

    private func bind(_ keyPath: WritableKeyPath<BassParams, Float>) -> Binding<Float> {
        Binding(
            get: { bass[keyPath: keyPath] },
            set: { newValue in
                var b = bass
                b[keyPath: keyPath] = newValue
                b.preset = ""
                state.setBass(b, pad: pad)
            }
        )
    }

    private func change(_ edit: (inout BassParams) -> Void) {
        var b = bass
        edit(&b)
        b.preset = ""
        state.setBass(b, pad: pad, audition: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("basse").font(Theme.mono(22, .bold)).foregroundStyle(accent)
                Text(bass.preset.isEmpty ? "perso" : bass.preset).font(Theme.mono(13)).foregroundStyle(Theme.dim)
                Spacer()
            }

            KickWaveView(peaks: state.bassPreview(pad), accent: accent)
                .frame(height: 110)
                .onTapGesture { state.preview(pad) }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BassParams.presets.indices, id: \.self) { i in
                        let preset = BassParams.presets[i]
                        PillButton(title: preset.preset, on: bass.preset == preset.preset, accent: accent) {
                            state.setBass(preset, pad: pad, audition: true)
                        }
                    }
                }
            }

            // mini-clavier pour essayer les sauts d'octave sans quitter l'écran
            VStack(alignment: .leading, spacing: 4) {
                Text("essayer").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                HStack(spacing: 4) {
                    ForEach(Self.keys.indices, id: \.self) { idx in
                        let item = Self.keys[idx]
                        Button {
                            sc_trigger(state.core, Int32(pad), 1, Float(item.0), -1)
                        } label: {
                            Text(item.1)
                                .font(Theme.mono(10, .semibold))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(Theme.text)
                                .background(Theme.raised, in: Rectangle())
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 16) {
            group("oscillateurs") {
                picker(BassParams.waveNames, bass.wave) { w in change { $0.wave = w } }
                HStack(spacing: 6) {
                    Text("octave").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                    Spacer()
                    ForEach([-2, -1, 0, 1], id: \.self) { o in
                        PillButton(title: o == 0 ? "0" : String(format: "%+d", o), on: bass.octave == o, accent: accent) {
                            change { $0.octave = o }
                        }
                    }
                }
                if bass.wave == 1 {
                    ParamSlider(title: "largeur", value: bind(\.pwm), range: 0.05...0.95) { String(format: "%.0f %%", $0 * 100) }
                }
                ParamSlider(title: "unisson", value: intBind(\.unison), range: 1...7, step: 1) { String(format: "%.0f", $0) }
                if bass.unison > 1 {
                    ParamSlider(title: "écart", value: bind(\.spread), range: 0...60) { String(format: "%.0f cents", $0) }
                }
                HStack(spacing: 6) {
                    Text("osc 2").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                    Spacer()
                    ForEach([-1, 0, 1], id: \.self) { o in
                        PillButton(title: o == 0 ? "0" : String(format: "%+d", o), on: bass.osc2Oct == o, accent: accent) {
                            change { $0.osc2Oct = o }
                        }
                    }
                }
                ParamSlider(title: "osc 2 niveau", value: Binding(
                    get: { max(0, bass.osc2Level) },
                    set: { v in var b = bass; b.osc2Level = v; b.preset = ""; state.setBass(b, pad: pad) }),
                    range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "désaccord", value: bind(\.detune), range: 0...100) { String(format: "%.0f cents", $0) }
                ParamSlider(title: "octave +", value: bind(\.octUp), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "bruit", value: bind(\.noise), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            }

            group("sub") {
                ParamSlider(title: "sub", value: bind(\.sub), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                picker(["fond.", "−1 oct"], bass.subOct) { o in change { $0.subOct = o } }
                ParamSlider(title: "coupe-bas corps", value: logBind(\.hpf, 10, 400), range: 0...1) { x in
                    String(format: "%.0f Hz", 10 * powf(40, x))
                }
            }

            group("filtre") {
                picker(BassParams.filterNames, bass.filterType) { t in change { $0.filterType = t } }
                ParamSlider(title: "coupure", value: logBind(\.cutoff, 30, 12000), range: 0...1) { _ in
                    String(format: "%.0f Hz", bass.cutoff)
                }
                ParamSlider(title: "résonance", value: bind(\.reso), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "enveloppe", value: bind(\.filterEnv), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "déclin env.", value: bind(\.filterDecay), range: 5...800) { String(format: "%.0f ms", $0) }
                ParamSlider(title: "suivi clavier", value: bind(\.keytrack), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "accent", value: bind(\.accent), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            }

            group("hauteur") {
                ParamSlider(title: "rebond", value: bind(\.bounce), range: -12...36, step: 1) { String(format: "%+.0f st", $0) }
                ParamSlider(title: "durée rebond", value: bind(\.bounceTime), range: 3...200) { String(format: "%.0f ms", $0) }
                ParamSlider(title: "plongée", value: bind(\.dive), range: 0...24, step: 1) { String(format: "%.0f st", $0) }
                ParamSlider(title: "durée plongée", value: bind(\.diveTime), range: 20...2000) { String(format: "%.0f ms", $0) }
                ParamSlider(title: "glissando", value: bind(\.glide), range: 0...400) { v in
                    v < 1 ? "off" : String(format: "%.0f ms", v)
                }
            }

            group("volume") {
                PillButton(title: "reverse", icon: "arrow.left.arrow.right", on: bass.reverse, accent: accent) {
                    change { $0.reverse.toggle() }
                }
                ParamSlider(title: "longueur", value: bind(\.length), range: 40...4000) { String(format: "%.0f ms", $0) }
                ParamSlider(title: "courbe", value: bind(\.curve), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "attaque", value: bind(\.attack), range: 0.5...100) { String(format: "%.1f ms", $0) }
            }

            group("saturation") {
                picker(BassParams.driveNames, bass.driveType) { t in change { $0.driveType = t } }
                ParamSlider(title: "drive", value: bind(\.drive), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "repli", value: bind(\.fold), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            }

            group("lfo") {
                picker(BassParams.lfoDestNames, bass.lfoDest) { d in change { $0.lfoDest = d } }
                PillButton(title: "synchro", on: bass.lfoSync, accent: accent) { change { $0.lfoSync.toggle() } }
                if bass.lfoSync {
                    ParamSlider(title: "cycle", value: bind(\.lfoRate), range: 0.25...32) { String(format: "%.2g pas", $0) }
                } else {
                    ParamSlider(title: "vitesse", value: bind(\.lfoRate), range: 0.05...20) { String(format: "%.2f Hz", $0) }
                }
                ParamSlider(title: "profondeur", value: bind(\.lfoDepth), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            }

            group("caractère") {
                ParamSlider(title: "dérive analogique", value: bind(\.drift), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
                ParamSlider(title: "niveau", value: bind(\.level), range: 0...2) { String(format: "%.0f %%", $0 * 100) }
            }
            }
        }
    }

    private func picker(_ names: [String], _ current: Int, _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(names.indices, id: \.self) { i in
                PillButton(title: names[i], on: current == i, accent: accent) { pick(i) }
            }
            Spacer()
        }
    }

    private func intBind(_ keyPath: WritableKeyPath<BassParams, Int>) -> Binding<Float> {
        Binding(get: { Float(bass[keyPath: keyPath]) }, set: { v in
            var b = bass
            b[keyPath: keyPath] = Int(v.rounded())
            b.preset = ""
            state.setBass(b, pad: pad)
        })
    }

    /// Curseur logarithmique lo .. hi.
    private func logBind(_ keyPath: WritableKeyPath<BassParams, Float>, _ lo: Float, _ hi: Float) -> Binding<Float> {
        Binding(get: { logf(max(lo, bass[keyPath: keyPath]) / lo) / logf(hi / lo) }, set: { x in
            var b = bass
            b[keyPath: keyPath] = lo * powf(hi / lo, x)
            b.preset = ""
            state.setBass(b, pad: pad)
        })
    }

    private static let keys: [(Int, String)] = [(-12, "do −8"), (0, "do"), (3, "ré#"), (5, "fa"), (7, "sol"),
                                                 (12, "do +8"), (15, "ré# +8")]

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            content()
        }
    }
}
