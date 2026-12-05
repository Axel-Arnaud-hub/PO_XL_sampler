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
                                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            group("oscillateurs") {
                HStack(spacing: 6) {
                    ForEach(0..<BassParams.waveNames.count, id: \.self) { w in
                        PillButton(title: BassParams.waveNames[w], on: bass.wave == w, accent: accent) {
                            change { $0.wave = w }
                        }
                    }
                    Spacer()
                    ForEach([-2, -1, 0, 1], id: \.self) { o in
                        PillButton(title: o == 0 ? "oct 0" : String(format: "%+d", o), on: bass.octave == o, accent: accent) {
                            change { $0.octave = o }
                        }
                    }
                }
                ParamSlider(title: "désaccord (reese)", value: bind(\.detune), range: 0...50) { v in
                    String(format: "%.0f cents", v)
                }
                ParamSlider(title: "sub (sinus)", value: bind(\.sub), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "octave au-dessus", value: bind(\.octUp), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
            }

            group("rebond") {
                ParamSlider(title: "rebond de hauteur", value: bind(\.bounce), range: 0...36, step: 1) { v in
                    String(format: "%.0f st", v)
                }
                ParamSlider(title: "vitesse du rebond", value: bind(\.bounceTime), range: 3...200) { v in
                    String(format: "%.0f ms", v)
                }
            }

            group("filtre") {
                ParamSlider(title: "coupure", value: cutoff, range: 0...1) { _ in
                    String(format: "%.0f Hz", bass.cutoff)
                }
                ParamSlider(title: "résonance", value: bind(\.reso), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "enveloppe", value: bind(\.filterEnv), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "durée de l'enveloppe", value: bind(\.filterDecay), range: 5...800) { v in
                    String(format: "%.0f ms", v)
                }
            }

            group("volume") {
                PillButton(title: "enveloppe inversée (reverse bass)", icon: "arrow.left.arrow.right",
                           on: bass.reverse, accent: accent) {
                    change { $0.reverse.toggle() }
                }
                ParamSlider(title: "longueur", value: bind(\.length), range: 40...2000) { v in
                    String(format: "%.0f ms", v)
                }
                ParamSlider(title: "courbe  (← tenu · sec →)", value: bind(\.curve), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "attaque", value: bind(\.attack), range: 0.5...100) { v in
                    String(format: "%.1f ms", v)
                }
                ParamSlider(title: "drive", value: bind(\.drive), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "niveau", value: bind(\.level), range: 0...2) { v in
                    String(format: "%.0f %%", v * 100)
                }
            }

            Text("la basse est jouée en temps réel : en mode jouer, chaque pad est une note de la gamme, sans changer la durée. pour le style B3K, alterne la tonique et son octave dans le séquenceur.")
                .font(Theme.mono(10)).foregroundStyle(Theme.dim)
        }
    }

    private static let keys: [(Int, String)] = [(-12, "do −8"), (0, "do"), (3, "ré#"), (5, "fa"), (7, "sol"),
                                                 (12, "do +8"), (15, "ré# +8")]

    /// Curseur logarithmique 30 Hz .. 8 kHz.
    private var cutoff: Binding<Float> {
        Binding(
            get: { log(bass.cutoff / 30) / log(8000 / 30) },
            set: { x in
                var b = bass
                b.cutoff = 30 * powf(8000 / 30, x)
                b.preset = ""
                state.setBass(b, pad: pad)
            }
        )
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            content()
        }
    }
}
