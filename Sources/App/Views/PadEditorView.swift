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
    @State private var open: EditorSection? = .main
    @State private var askExport = false
    @State private var exportName = ""
    @State private var exportFile: ExportFile?

    struct ExportFile: Identifiable {
        let url: URL
        var id: String { url.path }
    }

    enum EditorSection: String, CaseIterable, Identifiable {
        case synth, main, play, chop, filter, env, voices, fx, tools
        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
    }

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

    private var isSynth: Bool { state.isKick(pad) || state.isBass(pad) }

    /// Sections proposées selon le type de pad.
    private var sections: [EditorSection] {
        if state.isBass(pad) { return [.synth, .main, .filter, .voices, .fx, .tools] }
        if state.isKick(pad) { return [.synth, .main, .filter, .env, .voices, .fx, .tools] }
        var list: [EditorSection] = [.main, .play]
        if cfg.kind == .drum { list.append(.chop) }
        list += [.filter, .env, .voices, .fx, .tools]
        return list
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                if state.hasSample(pad) || isSynth {
                    header
                    sectionGrid
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let s = open, sections.contains(s) {
                                Text("> " + s.rawValue).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                                content(s)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .termBox()
                } else {
                    emptyPad
                    Spacer()
                }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .background(Theme.background)
            .navigationTitle("pad \(state.padLabel(pad))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(Theme.background)
        .alert("export", isPresented: $askExport) {
            TextField("name", text: $exportName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("cancel", role: .cancel) {}
            Button("export") {
                if let url = state.exportSample(pad, name: exportName) { exportFile = ExportFile(url: url) }
            }
        }
        .sheet(item: $exportFile) { file in
            ExportPicker(urls: [file.url]).ignoresSafeArea()
        }
    }

    // MARK: en-tête fixe : nom + forme d'onde

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("name", text: name)
                    .font(Theme.mono(14))
                Text(headerInfo).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            }
            if state.isBass(pad) {
                KickWaveView(peaks: state.bassPreview(pad), accent: accent)
                    .frame(height: 96)
                    .onTapGesture { state.preview(pad) }
            } else if state.isKick(pad) {
                KickWaveView(peaks: state.peaks(for: pad), accent: accent)
                    .frame(height: 96)
                    .onTapGesture { state.preview(pad) }
            } else {
                WaveformView(peaks: state.peaks(for: pad), start: bind(\.start), end: bind(\.end),
                             slices: cfg.kind == .drum ? cfg.slices : [], accent: accent,
                             loopStart: showLoop ? bind(\.loopStart) : nil,
                             loopEnd: showLoop ? bind(\.loopEnd) : nil,
                             detail: { lo, hi in state.zoomPeaks(pad, from: lo, to: hi, normalize: false) })
                    .frame(height: 112)
            }
            HStack(spacing: 6) {
                Spacer()
                if !isSynth {
                    PillButton(title: "reverse", icon: "arrow.left.arrow.right", on: cfg.reverse, accent: accent) {
                        state.project.pads[pad].reverse.toggle()
                        state.applyParams(pad)
                    }
                }
                PillButton(title: "play", icon: "play.fill", on: true, accent: accent) { state.preview(pad) }
            }
        }
        .padding(10)
        .termBox()
    }

    private var headerInfo: String {
        if state.isBass(pad) { return "bass" }
        if state.isKick(pad) { return "kick · \(state.project.pads[pad].kick?.noteName ?? "")" }
        return "\(cfg.kind.title) · " + String(format: "%.2f s", state.duration(for: pad))
    }

    // MARK: boutons de section

    private var sectionGrid: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)
        return LazyVGrid(columns: cols, spacing: 6) {
            ForEach(sections) { s in
                let on = open == s
                Button {
                    open = on ? nil : s
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(Theme.mono(11, .bold))
                        Text(summary(s)).font(Theme.mono(9)).lineLimit(1).opacity(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 7)
                    .foregroundStyle(on ? Theme.onAccent : Theme.text)
                    .background(on ? accent : Theme.background)
                    .termBox(on ? accent : Theme.lineStrong)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var stepMs: Float { 60000 / max(1, state.project.tempo) / 4 }

    private func summary(_ s: EditorSection) -> String {
        switch s {
        case .synth:
            if let b = cfg.bass { return b.preset.isEmpty ? "custom" : b.preset }
            if let k = cfg.kick { return k.preset.isEmpty ? "custom" : k.preset }
            return ""
        case .main:
            let db = 20 * log10(max(0.0001, cfg.gain))
            let vol = cfg.gain <= 0 ? "−∞" : String(format: "%+.1f dB", db)
            return abs(cfg.nudge) < 0.005 ? vol : vol + String(format: " · %+.0f%%", cfg.nudge * 100)
        case .play: return cfg.playMode.title + (cfg.loop ? " · loop" : "")
        case .chop: return "\(cfg.slices.count) chops"
        case .filter:
            if abs(cfg.filter) < 0.01 { return "off" }
            if cfg.filter < 0 { return String(format: "lp %.0f", 20000 * powf(0.0015, -cfg.filter)) }
            return String(format: "hp %.0f", 20 * powf(1000, cfg.filter))
        case .env: return String(format: "%.0f / %.0f", cfg.attack, cfg.release)
        case .voices: return cfg.poly == 1 ? "mono" : "\(cfg.poly)"
        case .fx:
            var on: [String] = []
            if cfg.driveType > 0 { on.append("drive") }
            if cfg.lofiBits < 23.5 || cfg.lofiRate < 47_900 { on.append("lofi") }
            if cfg.reverb > 0 || cfg.delay > 0 { on.append("send") }
            if cfg.scDepth > 0 { on.append("sc") }
            return on.isEmpty ? "off" : on.joined(separator: " ")
        case .tools: return isSynth ? "" : cfg.kind.title
        }
    }

    @ViewBuilder
    private func content(_ s: EditorSection) -> some View {
        switch s {
        case .synth:
            if state.isBass(pad) { BassSynthView(pad: pad, showHeader: false) }
            else { KickSynthView(pad: pad, showHeader: false) }
        case .main: mainSection
        case .play: playSection
        case .chop: chopSection
        case .filter: filterSection
        case .env: envSection
        case .voices: polyPicker
        case .fx: PadFxView(pad: pad)
        case .tools: toolsSection
        }
    }

    // MARK: MAIN

    private var mainSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ParamSlider(title: "volume", value: gainDb, range: -48...12) { db in
                db <= -47.5 ? "−∞" : String(format: "%+.1f dB", db)
            }
            ParamSlider(title: "pan", value: bind(\.pan), range: -1...1) { v in
                abs(v) < 0.02 ? "C" : (v < 0 ? String(format: "L %.0f", -v * 100) : String(format: "R %.0f", v * 100))
            }
            ParamSlider(title: "pitch", value: bind(\.pitch), range: -24...24, step: 1) { v in
                String(format: "%+.0f st", v)
            }
            ParamSlider(title: "nudge", value: bind(\.nudge), range: -0.5...0.5, step: 0.01) { v in
                abs(v) < 0.005 ? "0" : String(format: "%+.0f %% · %+.0f ms", v * 100, v * stepMs)
            }
        }
    }

    // MARK: PLAY

    private var showLoop: Bool { cfg.loop && cfg.playMode != .grain && cfg.kind == .melodic }

    private func pills(_ title: String, _ options: [(String, Float)], _ keyPath: WritableKeyPath<PadConfig, Float>) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            ForEach(options.indices, id: \.self) { i in
                PillButton(title: options[i].0, on: cfg[keyPath: keyPath] == options[i].1, accent: accent) {
                    state.project.pads[pad][keyPath: keyPath] = options[i].1
                    state.applyParams(pad)
                }
            }
            Spacer()
        }
    }

    private var playSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(PlayMode.allCases) { m in
                    PillButton(title: m.title, on: cfg.playMode == m, accent: accent) {
                        // stretch posé au tempo actuel : la boucle suivra ensuite le tempo du projet
                        if m == .stretch && cfg.playMode != .stretch { state.project.pads[pad].stretchBpm = state.project.tempo }
                        state.project.pads[pad].playMode = m
                        state.applyParams(pad)
                    }
                }
                Spacer()
            }
            switch cfg.playMode {
            case .resample:
                EmptyView()
            case .stretch:
                if cfg.sync == 0 {
                    ParamSlider(title: "speed", value: bind(\.speed), range: 0.1...4) { v in String(format: "x%.2f", v) }
                    HStack(spacing: 6) {
                        Text("follow").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                        PillButton(title: cfg.stretchBpm > 0 ? String(format: "%.1f bpm", cfg.stretchBpm) : "off",
                                   on: cfg.stretchBpm > 0, accent: accent) {
                            state.project.pads[pad].stretchBpm = cfg.stretchBpm > 0 ? 0 : state.project.tempo
                            state.applyParams(pad)
                        }
                        Spacer()
                    }
                }
                pills("sync", [("off", 0), ("4", 4), ("8", 8), ("16", 16), ("32", 32), ("64", 64)], \.sync)
            case .grain:
                ParamSlider(title: "size", value: bind(\.grainSize), range: 10...500) { v in String(format: "%.0f ms", v) }
                ParamSlider(title: "density", value: bind(\.grainDensity), range: 1...8) { v in String(format: "%.1f", v) }
                ParamSlider(title: "position", value: bind(\.grainSpray), range: 0...1) { v in String(format: "± %.0f %%", v * 100) }
                ParamSlider(title: "scan", value: bind(\.grainScan), range: -2...2) { v in
                    abs(v) < 0.03 ? "frozen" : String(format: "x%.2f", v)
                }
                ParamSlider(title: "spread", value: bind(\.grainSpread), range: 0...1) { v in String(format: "%.0f %%", v * 100) }
            }
            if cfg.playMode != .grain && cfg.kind == .melodic {
                HStack(spacing: 6) {
                    PillButton(title: "loop", icon: "repeat", on: cfg.loop, accent: accent) {
                        state.project.pads[pad].loop.toggle()
                        state.applyParams(pad)
                    }
                    Spacer()
                }
            }
            if cfg.loop || cfg.playMode == .grain {
                pills("hold", [("finger", 0), ("1", 1), ("2", 2), ("4", 4), ("8", 8), ("16", 16)], \.holdSteps)
            }
        }
    }

    // MARK: CHOP

    private var chopSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(cfg.chopBpm > 0 ? "\(cfg.slices.count) chops · \(Int(cfg.chopBpm.rounded())) bpm"
                                 : "\(cfg.slices.count) chops")
                .font(Theme.mono(12, .semibold)).foregroundStyle(Theme.text)
            HStack(spacing: 6) {
                PillButton(title: "beats", accent: accent) { state.rechop(pad: pad, method: .beats) }
                PillButton(title: "transients", accent: accent) {
                    state.rechop(pad: pad, method: .transients(sensitivity))
                }
                PillButton(title: "8", accent: accent) { state.rechop(pad: pad, method: .equal(8)) }
                PillButton(title: "16", accent: accent) { state.rechop(pad: pad, method: .equal(16)) }
            }
            ParamSlider(title: "sensitivity", value: $sensitivity, range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            if !cfg.slices.isEmpty {
                SliceEditorView(pad: pad, accent: accent)
            }
        }
    }

    // MARK: FILTER · ENV · VOICES

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ParamSlider(title: "filter", value: bind(\.filter), range: -1...1) { v in
                if abs(v) < 0.01 { return "off" }
                if v < 0 { return String(format: "lp %.0f Hz", 20000 * powf(0.0015, -v)) }
                return String(format: "hp %.0f Hz", 20 * powf(1000, v))
            }
            ParamSlider(title: "resonance", value: bind(\.reso), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
        }
    }

    private var envSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            ParamSlider(title: "attack", value: bind(\.attack), range: 0.5...500) { v in
                String(format: "%.1f ms", v)
            }
            ParamSlider(title: "release", value: bind(\.release), range: 1...2000) { v in
                String(format: "%.0f ms", v)
            }
        }
    }

    /// Voix simultanées. Les points du pad montrent les voix qui sonnent.
    private var polyPicker: some View {
        HStack(spacing: 6) {
            ForEach([1, 2, 4, 8], id: \.self) { n in
                PillButton(title: n == 1 ? "mono" : "\(n)", on: cfg.poly == n, accent: accent) {
                    state.setPoly(n, pad: pad)
                }
            }
            Spacer()
        }
    }

    // MARK: TOOLS

    private var kindPicker: some View {
        HStack(spacing: 6) {
            ForEach(PadKind.allCases) { kind in
                PillButton(title: kind.title, icon: kind == .drum ? "square.split.2x2" : "music.note",
                           on: cfg.kind == kind, accent: accent) {
                    state.setKind(kind, pad: pad)
                }
            }
            Spacer()
        }
    }

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isSynth { kindPicker }
            if !isSynth {
                HStack(spacing: 6) {
                    PillButton(title: "normalize", accent: accent) { state.normalizePad(pad) }
                    PillButton(title: "→ kick synth", accent: accent) { state.makeKick(pad: pad) }
                    Spacer()
                }
            }
            HStack(spacing: 6) {
                PillButton(title: "copy", icon: "doc.on.doc", accent: accent) {
                    state.beginCopy(from: pad)
                    dismiss()
                }
                if state.hasSample(pad) {
                    PillButton(title: "export", icon: "square.and.arrow.up", accent: accent) {
                        let n = cfg.name.trimmingCharacters(in: .whitespaces)
                        exportName = n.isEmpty ? "pad \(state.padLabel(pad))" : n
                        askExport = true
                    }
                }
                Spacer()
            }
            Button(role: .destructive) {
                state.clearPad(pad)
                dismiss()
            } label: {
                Text("clear pad").font(Theme.mono(11, .medium))
            }
        }
    }

    // MARK: pad vide

    private var emptyPad: some View {
        VStack(alignment: .leading, spacing: 12) {
            kindPicker
            HStack(spacing: 6) {
                PillButton(title: "kick synth", icon: "waveform.path", on: true, accent: accent) {
                    state.makeKick(pad: pad)
                }
                PillButton(title: "bass synth", icon: "waveform", on: true, accent: accent) {
                    state.makeBass(pad: pad)
                }
            }
            Text("empty").font(Theme.mono(12)).foregroundStyle(Theme.dim)
        }
    }
}
