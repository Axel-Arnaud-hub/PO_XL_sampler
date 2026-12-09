import SwiftUI

/// Réglages d'un bus d'effets (appui long sur le bus dans l'onglet mix).
struct BusEditorView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    let slot: Int
    @State private var showIRPicker = false

    private var accent: Color { state.accent.color }
    private var bus: FxBus? { state.bus(slot) }

    // MARK: liaisons

    private func bind(_ p: BusParam) -> Binding<Float> {
        Binding(get: { state.bus(slot)?[p] ?? FxBus.defaults[p.rawValue] },
                set: { state.setBusParam(slot, p, $0) })
    }

    /// Curseur logarithmique (fréquences, durées).
    private func logBind(_ p: BusParam, _ lo: Float, _ hi: Float) -> Binding<Float> {
        Binding(get: { logf(max(lo, state.bus(slot)?[p] ?? lo) / lo) / logf(hi / lo) },
                set: { state.setBusParam(slot, p, lo * powf(hi / lo, $0)) })
    }

    private func toggle(_ p: BusParam) -> Binding<Bool> {
        Binding(get: { (state.bus(slot)?[p] ?? 0) > 0.5 }, set: { state.setBusParam(slot, p, $0 ? 1 : 0) })
    }

    private var name: Binding<String> {
        Binding(get: { state.bus(slot)?.name ?? "" }, set: { text in
            state.updateBus(slot) { $0.name = String(text.prefix(10)) }
        })
    }

    private static func hz(_ v: Float) -> String {
        v >= 1000 ? String(format: "%.1f kHz", v / 1000) : String(format: "%.0f Hz", v)
    }

    private static let delayNotes: [(String, Float)] = [
        ("1/32", 0.5), ("1/16", 1), ("1/8 t", 4.0 / 3), ("1/16 p", 1.5), ("1/8", 2), ("1/4 t", 8.0 / 3),
        ("1/8.", 3), ("1/4", 4), ("1/4.", 6), ("1/2", 8), ("1/2.", 12), ("1 bar", 16),
    ]

    // MARK: vue

    var body: some View {
        NavigationStack {
            ScrollView {
                if let b = bus {
                    VStack(alignment: .leading, spacing: 18) {
                        header(b)
                        switch b.type {
                        case .reverb: reverbSection
                        case .convo: convoSection(b)
                        case .delay: delaySection
                        }
                        commonSection(b)
                        sidechainSection(b)
                        Button(role: .destructive) {
                            state.removeBus(slot)
                            dismiss()
                        } label: {
                            Text("delete bus").font(Theme.mono(12)).foregroundStyle(.red)
                        }
                        .padding(.top, 8)
                    }
                    .padding(16)
                }
            }
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("ok") { dismiss() }.font(Theme.mono(13, .semibold))
                }
            }
        }
        .sheet(isPresented: $showIRPicker) {
            AudioPicker(directory: state.importDirectory) { urls in
                if let url = urls.first { state.importIR(url, slot: slot) }
            }
            .ignoresSafeArea()
        }
    }

    private func header(_ b: FxBus) -> some View {
        HStack(spacing: 8) {
            TextField("name", text: name)
                .font(Theme.mono(15, .semibold))
                .padding(8)
                .background(Theme.surface, in: Rectangle())
            Text(b.type.title).font(Theme.mono(11)).foregroundStyle(Theme.dim)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
    }

    private var reverbSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("reverb")
            ParamSlider(title: "size", value: bind(.size), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            HStack {
                Spacer()
                PillButton(title: "shimmer preset", accent: accent) {
                    state.updateBus(slot) { b in
                        b[.size] = 1; b[.decay] = 18; b[.predelay] = 40; b[.damp] = 0.35
                        b[.diffusion] = 0.9; b[.mod] = 0.6; b[.shimmer] = 0.6; b[.freeze] = 0
                        b[.lowcut] = 200; b[.highcut] = 9000
                    }
                }
            }
            ParamSlider(title: "decay", value: logBind(.decay, 0.2, 60), range: 0...1) { x in
                String(format: "%.1f s", 0.2 * powf(300, x))
            }
            ParamSlider(title: "shimmer", value: bind(.shimmer), range: 0...1) { $0 < 0.005 ? "off" : String(format: "%.0f %%", $0 * 100) }
            ParamSlider(title: "predelay", value: bind(.predelay), range: 0...250) { String(format: "%.0f ms", $0) }
            ParamSlider(title: "damp", value: bind(.damp), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            ParamSlider(title: "diffusion", value: bind(.diffusion), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            ParamSlider(title: "modulation", value: bind(.mod), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            Toggle("freeze", isOn: toggle(.freeze)).font(Theme.mono(12)).tint(accent)
        }
    }

    private func convoSection(_ b: FxBus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("convolution")
            HStack(spacing: 6) {
                Menu {
                    ForEach(irNames.indices, id: \.self) { i in
                        Button(irNames[i]) { state.updateBus(slot) { $0.irKind = i } }
                    }
                    if b.irFile != nil {
                        Button(b.irName ?? "file") { state.updateBus(slot) { $0.irKind = -1 } }
                    }
                } label: {
                    Text("IR: \(b.irKind >= 0 ? irNames[b.irKind] : (b.irName ?? "file")) ▾")
                        .font(Theme.mono(12, .medium))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .overlay(Rectangle().stroke(Theme.lineStrong, lineWidth: 1))
                }
                PillButton(title: "import", icon: "square.and.arrow.down", accent: accent) { showIRPicker = true }
            }
            ParamSlider(title: "length", value: Binding(
                get: { state.bus(slot)?.irLength ?? 1 },
                set: { v in state.updateBus(slot) { $0.irLength = v } }), range: 0.05...1) { v in
                b.irKind >= 0 ? String(format: "%.1f s", 4 * v) : String(format: "%.0f %%", v * 100)
            }
            Toggle("reverse", isOn: Binding(get: { state.bus(slot)?.irReverse ?? false },
                                             set: { v in state.updateBus(slot) { $0.irReverse = v } }))
                .font(Theme.mono(12)).tint(accent)
            ParamSlider(title: "predelay", value: bind(.predelay), range: 0...250) { String(format: "%.0f ms", $0) }
        }
    }

    private var delaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("delay")
            Toggle("sync", isOn: toggle(.sync)).font(Theme.mono(12)).tint(accent)
            if (bus?[.sync] ?? 1) > 0.5 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.delayNotes, id: \.0) { note in
                            PillButton(title: note.0, on: abs((bus?[.time] ?? 0) - note.1) < 0.01, accent: accent) {
                                state.setBusParam(slot, .time, note.1)
                            }
                        }
                    }
                }
            } else {
                ParamSlider(title: "time", value: logBind(.timeMs, 1, 2000), range: 0...1) { x in
                    String(format: "%.0f ms", powf(2000, x))
                }
            }
            ParamSlider(title: "feedback", value: bind(.feedback), range: 0...1.1) { String(format: "%.0f %%", $0 * 100) }
            Toggle("ping-pong", isOn: toggle(.pingpong)).font(Theme.mono(12)).tint(accent)
            ParamSlider(title: "wow", value: bind(.mod), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            ParamSlider(title: "saturation", value: bind(.drive), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
        }
    }

    private func commonSection(_ b: FxBus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("output")
            ParamSlider(title: "return", value: bind(.level), range: 0...1.5) { v in
                v < 0.001 ? "−∞" : String(format: "%+.1f dB", 20 * log10f(v))
            }
            ParamSlider(title: b.type == .delay ? "low cut (loop)" : "low cut", value: logBind(.lowcut, 20, 2000),
                        range: 0...1) { x in Self.hz(20 * powf(100, x)) }
            ParamSlider(title: b.type == .delay ? "high cut (loop)" : "high cut", value: logBind(.highcut, 500, 20000),
                        range: 0...1) { x in Self.hz(500 * powf(40, x)) }
            ParamSlider(title: "width", value: bind(.width), range: 0...1.5) { String(format: "%.0f %%", $0 * 100) }
            ParamSlider(title: "ducking", value: bind(.duck), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            Toggle("mute", isOn: toggle(.mute)).font(Theme.mono(12)).tint(accent)
        }
    }

    // MARK: sidechain du retour

    private static let scLengths: [(String, Float)] = [("1/4 st", 0.25), ("1/2 st", 0.5), ("1 st", 1),
                                                         ("2 st", 2), ("1 beat", 4), ("2 beats", 8)]
    private static let scMasks: [(String, Int)] = [("1/4", 0x1111), ("1/8", 0x5555),
                                                     ("offbeat", 0x4444), ("1 & 3", 0x0101), ("all", 0xFFFF)]

    private var scMask: Int { Int(state.bus(slot)?[.scMask] ?? 4369) }

    private func setMask(_ m: Int) { state.setBusParam(slot, .scMask, Float(m)) }

    private func sidechainSection(_ b: FxBus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("sidechain")
            SidechainCurveView(values: state.sidechainCurve(depth: max(b[.scDepth], 0.0001), curve: b[.scCurve]),
                               accent: accent)
                .frame(height: 56)
            ParamSlider(title: "depth", value: bind(.scDepth), range: 0...1) { v in
                v < 0.001 ? "off" : String(format: "%.0f %%", v * 100)
            }
            ParamSlider(title: "curve", value: bind(.scCurve), range: 0...1) { String(format: "%.0f %%", $0 * 100) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text("length").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    ForEach(Self.scLengths.indices, id: \.self) { idx in
                        let item = Self.scLengths[idx]
                        PillButton(title: item.0, on: abs(b[.scLength] - item.1) < 0.01, accent: accent) {
                            state.setBusParam(slot, .scLength, item.1)
                        }
                    }
                }
            }
            Text("trigger steps").font(Theme.mono(10)).foregroundStyle(Theme.dim)
            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { i in
                    let on = scMask & (1 << i) != 0
                    Button {
                        setMask(scMask ^ (1 << i))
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
                    ForEach(Self.scMasks.indices, id: \.self) { idx in
                        let item = Self.scMasks[idx]
                        PillButton(title: item.0, on: scMask == item.1, accent: accent) { setMask(item.1) }
                    }
                }
            }
        }
    }
}
