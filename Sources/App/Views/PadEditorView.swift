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
                Text(title).font(.caption)
                Spacer()
                Text(display(value)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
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
    @State private var askEqualSlices = false
    @State private var askTransientSlices = false
    @State private var sensitivity: Float = 0.5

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

    private var reverse: Binding<Bool> {
        Binding(
            get: { state.project.pads[pad].reverse },
            set: { on in
                state.project.pads[pad].reverse = on
                state.applyParams(pad)
            }
        )
    }

    private var name: Binding<String> {
        Binding(
            get: { state.project.pads[pad].name },
            set: { text in
                state.project.pads[pad].name = text
                state.markDirty()
            }
        )
    }

    private var title: String {
        "Pad \(["A", "B", "C", "D"][pad / Layout.padsPerBank])\(pad % Layout.padsPerBank + 1)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if state.hasSample(pad) {
                        editor
                    } else {
                        Text("Pad vide. Arme « Sampler » puis maintiens ce pad pour enregistrer, ou utilise « Importer ».")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var editor: some View {
        Group {
        TextField("Nom", text: name)
            .textFieldStyle(.roundedBorder)

        WaveformView(peaks: state.peaks(for: pad), start: bind(\.start), end: bind(\.end))
            .frame(height: 110)
        Text(String(format: "Durée %.2f s · zone %.0f–%.0f %%", state.duration(for: pad),
                    min(state.project.pads[pad].start, state.project.pads[pad].end) * 100,
                    max(state.project.pads[pad].start, state.project.pads[pad].end) * 100))
            .font(.caption).foregroundStyle(.secondary)

        HStack {
            Button {
                state.preview(pad)
            } label: {
                Label("Écouter", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            Spacer()
            Toggle("Inversé", isOn: reverse)
                .fixedSize()
        }
        }

        Group {
            ParamSlider(title: "Volume", value: gainDb, range: -48...12) { db in
                db <= -47.5 ? "−∞" : String(format: "%+.1f dB", db)
            }
            ParamSlider(title: "Panoramique", value: bind(\.pan), range: -1...1) { v in
                abs(v) < 0.02 ? "C" : (v < 0 ? String(format: "G %.0f", -v * 100) : String(format: "D %.0f", v * 100))
            }
            ParamSlider(title: "Hauteur", value: bind(\.pitch), range: -24...24, step: 1) { v in
                String(format: "%+.0f demi-tons", v)
            }
            ParamSlider(title: "Filtre (gauche passe-bas, droite passe-haut)", value: bind(\.filter), range: -1...1) { v in
                if abs(v) < 0.01 { return "off" }
                if v < 0 { return String(format: "LP %.0f Hz", 20000 * powf(0.0015, -v)) }
                return String(format: "HP %.0f Hz", 20 * powf(1000, v))
            }
            ParamSlider(title: "Résonance", value: bind(\.reso), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
            ParamSlider(title: "Attaque", value: bind(\.attack), range: 0.5...500) { v in
                String(format: "%.1f ms", v)
            }
            ParamSlider(title: "Fondu de fin", value: bind(\.release), range: 1...2000) { v in
                String(format: "%.0f ms", v)
            }
            ParamSlider(title: "Envoi reverb", value: bind(\.reverb), range: 0...1) { v in
                String(format: "%.0f %%", v * 100)
            }
        }

        Group {
        Divider()
        Text("Découper la zone en slices (remplace les pads de la banque courante)")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Button("16 slices égales") { askEqualSlices = true }
                .buttonStyle(.bordered)
            Button("Aux transitoires") { askTransientSlices = true }
                .buttonStyle(.bordered)
        }
        ParamSlider(title: "Sensibilité des transitoires", value: $sensitivity, range: 0...1) { v in
            String(format: "%.0f %%", v * 100)
        }
        }

        Divider()
        HStack {
            Button("Normaliser") { state.normalizePad(pad) }
                .buttonStyle(.bordered)
            Spacer()
            Button("Vider le pad", role: .destructive) {
                state.clearPad(pad)
                dismiss()
            }
            .buttonStyle(.bordered)
        }
        .confirmationDialog("Remplacer les pads de la banque par 16 slices ?", isPresented: $askEqualSlices,
                            titleVisibility: .visible) {
            Button("Découper", role: .destructive) {
                state.slice(pad: pad, byTransients: false)
                dismiss()
            }
        }
        .confirmationDialog("Remplacer les pads de la banque par les slices détectées ?",
                            isPresented: $askTransientSlices, titleVisibility: .visible) {
            Button("Découper", role: .destructive) {
                state.slice(pad: pad, byTransients: true, sensitivity: sensitivity)
                dismiss()
            }
        }
    }
}
