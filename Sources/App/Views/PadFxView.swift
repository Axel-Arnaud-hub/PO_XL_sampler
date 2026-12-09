import SwiftUI

/// Effets d'insert d'un pad : saturation, lofi, envois, sidechain.
struct PadFxView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int
    @State private var open: PadFx?
    @State private var picking = false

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

    private func update(_ change: (inout PadConfig) -> Void) {
        change(&state.project.pads[pad])
        state.applyParams(pad)
    }

    private func pct(_ v: Float) -> String { String(format: "%.0f %%", v * 100) }
    private func db(_ v: Float) -> String { String(format: "%+.1f dB", v) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(cfg.rack) { fx in card(fx) }
            Button { picking = true } label: {
                Text("+ fx")
                    .font(Theme.mono(12, .bold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .overlay(Rectangle().stroke(Theme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(Theme.line).frame(height: 1).padding(.top, 8)
            ParamSlider(title: "out level", value: levelDb, range: -48...6) { v in
                v <= -47.5 ? "−∞" : db(v)
            }
            HStack {
                Spacer()
                PillButton(title: "copy → bank", icon: "doc.on.doc", accent: accent) {
                    state.copyFxToBank(from: pad)
                }
            }
            .padding(.top, 8)
        }
        .sheet(isPresented: $picking) { picker }
    }

    // MARK: rack

    private func card(_ fx: PadFx) -> some View {
        let isOpen = open == fx
        let off = cfg.bypassed(fx)
        return VStack(alignment: .leading, spacing: 0) {
            Button { open = isOpen ? nil : fx } label: {
                HStack(spacing: 8) {
                    Rectangle().fill(off ? Theme.line : accent).frame(width: 7, height: 7)
                    Text(fx.rawValue).font(Theme.mono(12, .bold)).foregroundStyle(off ? Theme.dim : Theme.text)
                    Spacer(minLength: 6)
                    Text(off ? "bypass" : cfg.fxSummary(fx)).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1)
                    Text(isOpen ? "▾" : "▸").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    content(fx)
                    HStack(spacing: 6) {
                        Spacer()
                        PillButton(title: "bypass", on: off, accent: accent) { update { $0.toggleBypass(fx) } }
                        PillButton(title: "✕ remove", accent: accent) {
                            update { $0.removeFx(fx) }
                            open = nil
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
                .padding(.top, 4)
            }
        }
        .overlay(Rectangle().stroke(Theme.lineStrong, lineWidth: 1))
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("add fx").font(Theme.mono(13, .bold)).foregroundStyle(Theme.text)
                Spacer()
                Button("close") { picking = false }
                    .font(Theme.mono(12, .bold)).foregroundStyle(accent)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(PadFx.allCases) { fx in
                    let on = cfg.inRack(fx)
                    Button {
                        if !on { update { $0.addFx(fx) } }
                        open = fx
                        picking = false
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(fx.rawValue).font(Theme.mono(12, .bold))
                            Text(on ? "on" : "+").font(Theme.mono(10)).opacity(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .padding(.horizontal, 8)
                        .foregroundStyle(on ? Theme.onAccent : Theme.text)
                        .background(on ? accent : Theme.background)
                        .overlay(Rectangle().stroke(on ? accent : Theme.lineStrong, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
        .padding(20)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.medium])
    }

    // MARK: réglages de chaque effet

    @ViewBuilder
    private func content(_ fx: PadFx) -> some View {
        switch fx {
        case .eq:
            ParamSlider(title: "low", value: bind(\.eqLow), range: -12...12) { db($0) }
            ParamSlider(title: "mid", value: bind(\.eqMid), range: -12...12) { db($0) }
            ParamSlider(title: "mid freq", value: eqFreq, range: 0...1) { _ in
                cfg.eqMidFreq >= 1000 ? String(format: "%.1f kHz", cfg.eqMidFreq / 1000) : String(format: "%.0f Hz", cfg.eqMidFreq)
            }
            ParamSlider(title: "high", value: bind(\.eqHigh), range: -12...12) { db($0) }
        case .drive:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DriveType.allCases.filter { $0 != .off }) { t in
                        PillButton(title: t.title, on: cfg.driveType == t.rawValue, accent: accent) {
                            update { $0.driveType = t.rawValue }
                        }
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DrivePreset.all) { preset in
                        PillButton(title: preset.name, accent: accent) { state.applyPreset(preset, pad: pad) }
                    }
                }
            }
            ParamSlider(title: "drive", value: bind(\.drive), range: 0...1) { pct($0) }
            ParamSlider(title: "tone", value: bind(\.driveTone), range: 0...1) { v in
                v > 0.995 ? "open" : String(format: "%.0f Hz", 600 * powf(35, v))
            }
            ParamSlider(title: "mix", value: bind(\.driveMix), range: 0...1) { pct($0) }
        case .lofi:
            ParamSlider(title: "bits", value: bind(\.lofiBits), range: 3...24, step: 1) { v in
                v >= 23.5 ? "off" : String(format: "%.0f bits", v)
            }
            ParamSlider(title: "rate", value: lofiRate, range: 0...1) { _ in
                cfg.lofiRate >= 47_900 ? "off" : String(format: "%.0f Hz", cfg.lofiRate)
            }
        case .comp:
            ParamSlider(title: "amount", value: bind(\.comp), range: 0...1) { pct($0) }
            ParamSlider(title: "punch", value: bind(\.compPunch), range: 0...1) { pct($0) }
        case .ott:
            ParamSlider(title: "depth", value: bind(\.ott), range: 0...1) { pct($0) }
            ParamSlider(title: "time", value: bind(\.ottTime), range: 0...1) { pct($0) }
            ParamSlider(title: "in", value: bind(\.ottIn), range: -24...24) { db($0) }
            ParamSlider(title: "out", value: bind(\.ottOut), range: -24...24) { db($0) }
            ParamSlider(title: "upward", value: bind(\.ottUp), range: 0...1) { pct($0) }
            ParamSlider(title: "downward", value: bind(\.ottDown), range: 0...1) { pct($0) }
            HStack(spacing: 10) {
                ParamSlider(title: "L", value: bind(\.ottLow), range: -24...24) { String(format: "%+.1f", $0) }
                ParamSlider(title: "M", value: bind(\.ottMid), range: -24...24) { String(format: "%+.1f", $0) }
                ParamSlider(title: "H", value: bind(\.ottHigh), range: -24...24) { String(format: "%+.1f", $0) }
            }
        case .chorus:
            ParamSlider(title: "mix", value: bind(\.chorus), range: 0...1) { pct($0) }
            ParamSlider(title: "rate", value: bind(\.chorusRate), range: 0.1...5) { String(format: "%.1f Hz", $0) }
        case .res:
            HStack(spacing: 6) {
                ForEach(resNotes, id: \.self) { n in
                    Text(n).font(Theme.mono(11, .medium)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 8).frame(height: 26)
                        .overlay(Rectangle().stroke(Theme.lineStrong, lineWidth: 1))
                }
                Text(state.project.scaleType.title).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                Spacer()
                PillButton(title: "−", accent: accent) { update { $0.resOctave = max(1, $0.resOctave - 1) } }
                PillButton(title: "+", accent: accent) { update { $0.resOctave = min(6, $0.resOctave + 1) } }
            }
            ParamSlider(title: "mix", value: bind(\.res), range: 0...1) { pct($0) }
            ParamSlider(title: "decay", value: bind(\.resDecay), range: 0...1) { pct($0) }
        case .sends:
            sendRow(reverb: true)
            sendRow(reverb: false)
        case .sidechain:
            sidechainContent
        }
    }

    /// Notes du résonateur : fondamentale (octave réglable), tierce et quinte de la gamme du projet.
    private var resNotes: [String] {
        let root = state.project.scaleRoot
        let (t, f) = state.project.scaleType.resonatorIntervals
        return [0, t, f].map { i in
            let n = root + i
            return "\(noteNames[n % 12])\(cfg.resOctave + n / 12)"
        }
    }

    /// Curseur logarithmique 200 Hz .. 6 kHz.
    private var eqFreq: Binding<Float> {
        Binding(
            get: { log(state.project.pads[pad].eqMidFreq / 200) / log(30) },
            set: { x in
                state.project.pads[pad].eqMidFreq = 200 * powf(30, x)
                state.applyParams(pad)
            }
        )
    }

    private var levelDb: Binding<Float> {
        Binding(
            get: { 20 * log10(max(0.0001, state.project.pads[pad].level)) },
            set: { v in
                state.project.pads[pad].level = v <= -47.5 ? 0 : powf(10, v / 20)
                state.applyParams(pad)
            }
        )
    }

    /// Curseur logarithmique 500 Hz .. 48 kHz.
    private var lofiRate: Binding<Float> {
        Binding(
            get: { log(state.project.pads[pad].lofiRate / 500) / log(96) },
            set: { x in
                state.project.pads[pad].lofiRate = 500 * powf(96, x)
                state.applyParams(pad)
            }
        )
    }

    /// Potard d'envoi + choix du bus qui le reçoit.
    private func sendRow(reverb: Bool) -> some View {
        let targets = state.sendTargets(reverb: reverb)
        let current = reverb ? cfg.reverbBus : cfg.delayBus
        let name = state.bus(current)?.name ?? "—"
        return HStack(alignment: .bottom, spacing: 8) {
            ParamSlider(title: reverb ? "reverb" : "delay", value: bind(reverb ? \.reverb : \.delay), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            Menu {
                ForEach(targets) { b in
                    Button(b.name) { state.setSendBus(pad: pad, reverb: reverb, slot: b.slot) }
                }
            } label: {
                Text("→ \(name) ▾")
                    .font(Theme.mono(11, .medium))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .overlay(Rectangle().stroke(Theme.lineStrong, lineWidth: 1))
            }
        }
    }

    private static let lengths: [(String, Float)] = [("1/4 st", 0.25), ("1/2 st", 0.5), ("1 st", 1),
                                                       ("2 st", 2), ("1 beat", 4), ("2 beats", 8)]
    private static let maskPresets: [(String, Int)] = [("1/4", 0x1111), ("1/8", 0x5555),
                                                         ("offbeat", 0x4444), ("1 & 3", 0x0101),
                                                         ("all", 0xFFFF)]

    @ViewBuilder
    private var sidechainContent: some View {
            SidechainCurveView(values: state.sidechainCurve(depth: max(cfg.scDepth, 0.0001), curve: cfg.scCurve),
                               accent: accent)
                .frame(height: 56)
            ParamSlider(title: "depth", value: bind(\.scDepth), range: 0...1) { v in
                v < 0.001 ? "off" : String(format: "%.0f %%", v * 100)
            }
            ParamSlider(title: "curve", value: bind(\.scCurve), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("length").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    ForEach(Self.lengths.indices, id: \.self) { idx in
                        let item = Self.lengths[idx]
                        PillButton(title: item.0, on: abs(cfg.scLength - item.1) < 0.01, accent: accent) {
                            update { $0.scLength = item.1 }
                        }
                    }
                }
            }
            Text("trigger steps").font(Theme.mono(10)).foregroundStyle(Theme.dim)
            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { i in
                    let on = cfg.scMask & (1 << i) != 0
                    Button {
                        update { $0.scMask ^= (1 << i) }
                    } label: {
                        Text("\(i + 1)")
                            .font(Theme.mono(9, .semibold))
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .foregroundStyle(on ? Theme.onAccent : (i % 4 == 0 ? Theme.text : Theme.dim))
                            .background(on ? accent : Theme.raised, in: Rectangle())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.maskPresets.indices, id: \.self) { idx in
                        let item = Self.maskPresets[idx]
                        PillButton(title: item.0, on: cfg.scMask == item.1, accent: accent) {
                            update { $0.scMask = item.1 }
                        }
                    }
                }
            }
    }
}

/// Aperçu de la courbe de gain du sidechain.
struct SidechainCurveView: View {
    let values: [Float]
    let accent: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            var line = Path()
            var fill = Path()
            fill.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in values.enumerated() {
                let x = CGFloat(i) / CGFloat(values.count - 1) * size.width
                let y = (1 - CGFloat(min(1, max(0, v)))) * (size.height - 4) + 2
                if i == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                fill.addLine(to: CGPoint(x: x, y: y))
            }
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(accent.opacity(0.15)))
            context.stroke(line, with: .color(accent), lineWidth: 2)
        }
        .background(Theme.surface, in: Rectangle())
    }
}
