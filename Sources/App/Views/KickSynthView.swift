import SwiftUI

/// Écran du synthé de kick : grande forme d'onde, presets, réglages.
struct KickSynthView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int
    var showHeader = true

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
            if showHeader {
            HStack(alignment: .firstTextBaseline) {
                Text("kick").font(Theme.mono(22, .bold)).foregroundStyle(accent)
                Text(kick.preset.isEmpty ? "custom" : kick.preset).font(Theme.mono(13)).foregroundStyle(Theme.dim)
                Spacer()
                Text("\(kick.noteName) · \(String(format: "%.0f Hz", kick.tune))")
                    .font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
            }

            KickWaveView(peaks: state.peaks(for: pad), accent: accent)
                .frame(height: 130)
                .onTapGesture { state.preview(pad) }
            }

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

            if showHeader {
                HStack(spacing: 6) {
                    PillButton(title: "play", icon: "play.fill", on: true, accent: accent) { state.preview(pad) }
                }
            }

            group("body") {
                ParamSlider(title: "tune", value: bind(\.tune), range: 30...90) { v in
                    String(format: "%.0f Hz", v)
                }
                ParamSlider(title: "punch", value: bind(\.punch), range: 0...60, step: 1) { v in
                    String(format: "%.0f st", v)
                }
                ParamSlider(title: "pitch decay", value: bind(\.pitchDecay), range: 5...200) { v in
                    String(format: "%.0f ms", v)
                }
                ParamSlider(title: "length", value: bind(\.length), range: 100...1500) { v in
                    String(format: "%.0f ms", v)
                }
                ParamSlider(title: "curve", value: bind(\.curve), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "tail", value: bind(\.tail), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "tail tone", value: bind(\.tailTone), range: 0...1) { v in
                    v < 0.01 ? "off" : String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "click", value: bind(\.click), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
            }

            group("wave") {
                ParamSlider(title: "wave", value: bind(\.wave), range: 0...1) { v in
                    v < 0.02 ? "sine" : (abs(v - 0.5) < 0.02 ? "tri" : (v > 0.98 ? "saw" : String(format: "%.0f %%", v * 100)))
                }
                ParamSlider(title: "attack", value: bind(\.attack), range: 0...1) { v in
                    v < 0.01 ? "off" : String(format: "%.0f %%", v * 100)
                }
            }

            group("volume") {
                KickShapeEditor(shape: kick.shape, accent: accent) { newShape in
                    var k = kick
                    k.shape = newShape
                    k.preset = ""
                    state.setKick(k, pad: pad, audition: true)
                }
                .frame(height: 96)
                HStack(spacing: 6) {
                    PillButton(title: "flat", on: kick.shapeIsFlat, accent: accent) {
                        var k = kick
                        k.shape = KickParams.flatShape
                        k.preset = ""
                        state.setKick(k, pad: pad, audition: true)
                    }
                    PillButton(title: "double", on: kick.shape == KickParams.bounceShape, accent: accent) {
                        var k = kick
                        k.shape = KickParams.bounceShape
                        k.preset = ""
                        state.setKick(k, pad: pad, audition: true)
                    }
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
                ParamSlider(title: "tone", value: bind(\.tone), range: 0...1) { v in
                    v > 0.995 ? "open" : String(format: "%.0f Hz", 300 * powf(70, v))
                }
                ParamSlider(title: "mid", value: bind(\.midFreq), range: 200...4000) { v in
                    String(format: "%.0f Hz", v)
                }
                ParamSlider(title: "mid gain", value: bind(\.midGain), range: 0...18) { v in
                    v < 0.1 ? "off" : String(format: "+%.0f dB", v)
                }
            }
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
        .background(Theme.surface, in: Rectangle())
    }
}

/// Courbe de volume du kick sur un temps, dessinée au doigt (32 points, repères à chaque pas).
struct KickShapeEditor: View {
    let shape: [Float]
    let accent: Color
    let onCommit: ([Float]) -> Void

    @State private var draft: [Float]?
    @State private var last: (Int, Float)?

    var body: some View {
        GeometryReader { geo in
            let values = draft ?? shape
            let n = values.count
            Canvas { gc, size in
                // repères : les 4 pas du temps
                for k in 1..<4 {
                    let x = size.width * CGFloat(k) / 4
                    gc.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Theme.dim.opacity(0.35)))
                }
                guard n > 1 else { return }
                let w = size.width / CGFloat(n)
                var line = Path()
                for i in 0..<n {
                    let h = CGFloat(values[i]) * (size.height - 2)
                    gc.fill(Path(CGRect(x: CGFloat(i) * w + 1, y: size.height - h, width: max(1, w - 2), height: h)),
                            with: .color(accent.opacity(0.35)))
                    let p = CGPoint(x: (CGFloat(i) + 0.5) * w, y: size.height - 1 - h)
                    if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
                gc.stroke(line, with: .color(accent), lineWidth: 1.5)
            }
            .background(Theme.surface, in: Rectangle())
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        var v = draft ?? shape
                        guard v.count > 1 else { return }
                        let i = max(0, min(v.count - 1, Int(g.location.x / geo.size.width * CGFloat(v.count))))
                        let y = Float(max(0, min(1, 1 - g.location.y / max(1, geo.size.height))))
                        // relie au point précédent : pas de trou quand le doigt va vite
                        if let l = last, l.0 != i {
                            let li = l.0, ly = l.1
                            let lo = min(li, i), hi = max(li, i)
                            for k in lo...hi {
                                let u = Float(k - li) / Float(i - li)
                                v[k] = ly + (y - ly) * u
                            }
                        } else {
                            v[i] = y
                        }
                        last = (i, y)
                        draft = v
                    }
                    .onEnded { _ in
                        if let d = draft { onCommit(d) }
                        draft = nil
                        last = nil
                    }
            )
        }
    }
}
