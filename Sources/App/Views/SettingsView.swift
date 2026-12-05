import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var askNewProject = false

    private var tempo: Binding<Float> {
        Binding(get: { state.project.tempo }, set: { state.setTempo($0) })
    }

    private var swing: Binding<Float> {
        Binding(get: { state.project.swing }, set: { state.setSwing($0) })
    }

    private var root: Binding<Int> {
        Binding(get: { state.project.scaleRoot }, set: {
            state.project.scaleRoot = $0
            state.markDirty()
        })
    }

    private var scale: Binding<ScaleType> {
        Binding(get: { state.project.scaleType }, set: {
            state.project.scaleType = $0
            state.markDirty()
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Tempo") {
                    HStack {
                        Text(String(format: "%.1f BPM", state.project.tempo))
                            .font(.system(.title3, design: .monospaced))
                        Spacer()
                        Stepper("", value: tempo, in: 40...300, step: 1).labelsHidden()
                    }
                    Stepper(String(format: "Réglage fin ±0,1"), value: tempo, in: 40...300, step: 0.1)
                    Slider(value: tempo, in: 60...220, step: 1)
                    ParamSlider(title: "Swing", value: swing, range: 0...0.5) { v in
                        String(format: "%.0f %%", v * 200)
                    }
                }

                Section("Gamme du mode Clavier") {
                    Picker("Tonique", selection: root) {
                        ForEach(0..<12, id: \.self) { i in Text(noteNames[i]).tag(i) }
                    }
                    Picker("Gamme", selection: scale) {
                        ForEach(ScaleType.allCases) { s in Text(s.rawValue).tag(s) }
                    }
                    Text("Le sample est supposé être en Do. Règle sa hauteur dans l'éditeur du pad si besoin.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Jeu") {
                    Toggle("Vélocité selon la position du doigt", isOn: $state.velocityByPosition)
                    Toggle("Métronome", isOn: Binding(get: { state.metronome }, set: { state.setMetronome($0) }))
                }

                Section("Sampling") {
                    ParamSlider(title: "Seuil de coupure du silence au début", value: $state.trimThresholdDb,
                                range: -80...(-20)) { v in String(format: "%.0f dB", v) }
                    Toggle("Normaliser les enregistrements", isOn: $state.normalizeRecordings)
                    LabeledContent("Entrée active", value: state.audio.inputName)
                }

                Section("Audio") {
                    LabeledContent("Fréquence", value: String(format: "%.0f Hz", state.audio.sampleRate))
                    LabeledContent("Buffer", value: String(format: "%.1f ms", state.audio.bufferMs))
                    if let error = state.audio.lastError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }

                Section("Projet") {
                    Button("Sauvegarder maintenant") {
                        state.save()
                        state.message = "Projet sauvegardé"
                    }
                    Button("Nouveau projet (efface tout)", role: .destructive) { askNewProject = true }
                    Text("Samples et journal : app Fichiers > Sur mon iPhone > Sampler.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .confirmationDialog("Effacer tous les pads et patterns ?", isPresented: $askNewProject,
                                titleVisibility: .visible) {
                Button("Tout effacer", role: .destructive) { state.newProject() }
            }
        }
    }
}
