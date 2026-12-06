import SwiftUI

/// Effets d'insert d'un pad : saturation, lofi, envois, sidechain.
struct PadFxView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int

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

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            driveSection
            lofiSection
            sendsSection
            sidechainSection
            HStack {
                Spacer()
                PillButton(title: "copier → banque", icon: "doc.on.doc", accent: accent) {
                    state.copyFxToBank(from: pad)
                }
            }
        }
    }

    private func header(_ title: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(on ? accent : Theme.line).frame(width: 7, height: 7)
            Text(title).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
        }
    }

    // MARK: saturation

    private var driveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("saturation", on: cfg.driveType > 0)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DriveType.allCases) { t in
                        PillButton(title: t.title, on: cfg.driveType == t.rawValue, accent: accent) {
                            update { $0.driveType = t.rawValue }
                        }
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("presets").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    ForEach(DrivePreset.all) { preset in
                        PillButton(title: preset.name, accent: accent) { state.applyPreset(preset, pad: pad) }
                    }
                }
            }
            if cfg.driveType > 0 {
                ParamSlider(title: "drive", value: bind(\.drive), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
                ParamSlider(title: "tonalité", value: bind(\.driveTone), range: 0...1) { v in
                    v > 0.995 ? "ouverte" : String(format: "%.0f Hz", 600 * powf(35, v))
                }
                ParamSlider(title: "mix", value: bind(\.driveMix), range: 0...1) { v in
                    String(format: "%.0f %%", v * 100)
                }
            }
        }
    }

    // MARK: lofi

    private var lofiSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("lofi", on: cfg.lofiBits < 23.5 || cfg.lofiRate < 47_900)
            ParamSlider(title: "bits", value: bind(\.lofiBits), range: 3...24, step: 1) { v in
                v >= 23.5 ? "off" : String(format: "%.0f bits", v)
            }
            ParamSlider(title: "fréquence", value: lofiRate, range: 0...1) { _ in
                cfg.lofiRate >= 47_900 ? "off" : String(format: "%.0f Hz", cfg.lofiRate)
            }
        }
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

    // MARK: envois

    private var sendsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("envois", on: cfg.reverb > 0 || cfg.delay > 0)
            sendRow(reverb: true)
            sendRow(reverb: false)
        }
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

    // MARK: sidechain

    private static let lengths: [(String, Float)] = [("1/4 pas", 0.25), ("1/2 pas", 0.5), ("1 pas", 1),
                                                       ("2 pas", 2), ("1 temps", 4), ("2 temps", 8)]
    private static let maskPresets: [(String, Int)] = [("noires", 0x1111), ("croches", 0x5555),
                                                         ("contretemps", 0x4444), ("1 et 3", 0x0101),
                                                         ("tous", 0xFFFF)]

    private var sidechainSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("sidechain", on: cfg.scDepth > 0)
            SidechainCurveView(values: state.sidechainCurve(depth: max(cfg.scDepth, 0.0001), curve: cfg.scCurve),
                               accent: accent)
                .frame(height: 56)
            ParamSlider(title: "profondeur", value: bind(\.scDepth), range: 0...1) { v in
                v < 0.001 ? "off" : String(format: "%.0f %%", v * 100)
            }
            ParamSlider(title: "courbe  (← remonte vite · creux long →)", value: bind(\.scCurve), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("durée").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    ForEach(Self.lengths.indices, id: \.self) { idx in
                        let item = Self.lengths[idx]
                        PillButton(title: item.0, on: abs(cfg.scLength - item.1) < 0.01, accent: accent) {
                            update { $0.scLength = item.1 }
                        }
                    }
                }
            }
            Text("pas déclencheurs").font(Theme.mono(10)).foregroundStyle(Theme.dim)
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
