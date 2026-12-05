import SwiftUI

/// Écran du synthé de kick : grande forme d'onde, presets, réglages.
struct KickSynthView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int

    private var accent: Color { state.accent.color }
    private var kick: KickParams { state.project.pads[pad].kick ?? KickParams() }

    private func bind(_ keyPath: WritableKeyPath<KickParams, Float>) -> Binding<Float> {
        Binding(
            get: { kick[keyPath: keyPath] },
            set: { newValue in
                var k = kick
                k[keyPath: keyPath] = newValue
                k.preset = ""
                state.setKick(k, pad: pad)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("kick").font(Theme.mono(22, .bold)).foregroundStyle(accent)
                Text(kick.preset.isEmpty ? "perso" : kick.preset).font(Theme.mono(13)).foregroundStyle(Theme.dim)
                Spacer()
                Text("\(kick.noteName) · \(String(format: "%.0f Hz", kick.tune))")
                    .font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
            }

            KickWaveView(peaks: state.peaks(for: pad), accent: accent)
                .frame(height: 130)
                .onTapGesture { state.preview(pad) }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(KickParams.presets.indices, id: \.self) { i in
                        let preset = KickParams.presets[i]
                        PillButton(title: preset.preset, on: kick.preset == preset.preset, accent: accent) {
                            state.setKick(preset, pad: pad, audition: true)
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                PillButton(title: "écouter", icon: "play.fill", on: true, accent: accent) { state.preview(pad) }
                Text("touche l'onde pour écouter").font(Theme.mono(10)).foregroundStyle(Theme.dim)
            }

            group("corps") {
                ParamSlider(title: "accord", value: bind(\.tune), range: 30...90) { v in
                    String(format: "%.0f Hz", v)
                }
                ParamSlider(title: "punch (chute de hauteur)", value: bind(\.punch), range: 0...60, step: 1) { v in
                    String(format: "%.0f st", v)
                }
                ParamSlider(title: "vitesse de la chute", value: bind(\.pitchDecay), range: 5...200) { v in
                    String(format: "%.0f ms", v)
                }
                ParamSlider(title: "longueur", value: bind(\.length), range: 100...1500) { v in
                    String(format: "%.0f ms", v)
                }
                ParamSlider(title: "courbe  (← bouncy · tenu →)", value: bind(\.curve), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "grondement de la queue", value: bind(\.tail), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "click", value: bind(\.click), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
            }

            group("saturation") {
                HStack(spacing: 6) {
                    ForEach(0..<KickParams.driveNames.count, id: \.self) { t in
                        PillButton(title: KickParams.driveNames[t], on: kick.driveType == t, accent: accent) {
                            var k = kick
                            k.driveType = t
                            k.preset = ""
                            state.setKick(k, pad: pad, audition: true)
                        }
                    }
                }
                ParamSlider(title: "drive", value: bind(\.drive), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "tonalité", value: bind(\.tone), range: 0...1) { v in
                    v > 0.995 ? "ouverte" : String(format: "%.0f Hz", 300 * powf(70, v))
                }
            }

            Text("le kick est calculé à 4x la fréquence puis filtré : aucune distorsion parasite, même en gabber. joue-le en mode jouer pour l'accorder sur la gamme.")
                .font(Theme.mono(10)).foregroundStyle(Theme.dim)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            content()
        }
    }
}

/// Forme d'onde pleine, symétrique.
struct KickWaveView: View {
    let peaks: [Float]
    let accent: Color

    var body: some View {
        Canvas { context, size in
            guard peaks.count > 1 else { return }
            let mid = size.height / 2
            var path = Path()
            path.move(to: CGPoint(x: 0, y: mid))
            for (i, p) in peaks.enumerated() {
                let x = CGFloat(i) / CGFloat(peaks.count - 1) * size.width
                path.addLine(to: CGPoint(x: x, y: mid - CGFloat(min(1, p)) * mid * 0.95))
            }
            for (i, p) in peaks.enumerated().reversed() {
                let x = CGFloat(i) / CGFloat(peaks.count - 1) * size.width
                path.addLine(to: CGPoint(x: x, y: mid + CGFloat(min(1, p)) * mid * 0.95))
            }
            path.closeSubpath()
            context.fill(path, with: .color(accent.opacity(0.8)))
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
