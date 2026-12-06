import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var askSaveAs = false
    @State private var savedNote: String?
    @State private var saveAsName = ""

    private var tempo: Binding<Float> {
        Binding(get: { state.project.tempo }, set: { state.setTempo($0) })
    }

    private var swing: Binding<Float> {
        Binding(get: { state.project.swing }, set: { state.setSwing($0) })
    }

    private var transpose: Binding<Float> {
        Binding(get: { state.project.transpose }, set: { state.setTranspose($0) })
    }

    private static let delayChoices: [(String, Float)] = [("1/16", 1), ("1/8", 2), ("1/8 pointée", 3),
                                                           ("1/4", 4), ("1/4 pointée", 6), ("1/2", 8)]

    private func global(_ keyPath: WritableKeyPath<Project, Float>) -> Binding<Float> {
        Binding(get: { state.project[keyPath: keyPath] }, set: {
            state.project[keyPath: keyPath] = $0
            state.applyGlobals()
        })
    }

    private var delaySteps: Binding<Float> {
        Binding(get: { state.project.delaySteps }, set: {
            state.project.delaySteps = $0
            state.applyGlobals()
        })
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
            List {
                Section("Tempo") {
                    HStack {
                        Text(String(format: "%.1f BPM", state.project.tempo))
                            .font(.system(.title3, design: .monospaced))
                        Spacer()
                        Stepper("", value: tempo, in: 40...300, step: 1).labelsHidden()
                    }
                    Stepper(String(format: "Fin ±0,1"), value: tempo, in: 40...300, step: 0.1)
                    Slider(value: tempo, in: 60...220, step: 1)
                    ParamSlider(title: "Swing", value: swing, range: 0...0.5) { v in
                        String(format: "%.0f %%", v * 200)
                    }
                }

                Section("Transpo") {
                    ParamSlider(title: "Hauteur", value: transpose, range: -12...12, step: 1) { v in
                        String(format: "%+.0f demi-tons", v)
                    }
                }

                Section("Reverb · delay") {
                    ParamSlider(title: "Reverb", value: global(\.reverbDecay), range: 0.3...10) { v in
                        String(format: "%.1f s", v)
                    }
                    ParamSlider(title: "Amorti", value: global(\.reverbDamp), range: 0...0.9) { v in
                        String(format: "%.0f %%", v / 0.9 * 100)
                    }
                    Picker("Delay", selection: delaySteps) {
                        ForEach(Self.delayChoices.indices, id: \.self) { idx in
                            Text(Self.delayChoices[idx].0).tag(Self.delayChoices[idx].1)
                        }
                    }
                    ParamSlider(title: "Réinjection", value: global(\.delayFeedback), range: 0...0.95) { v in
                        String(format: "%.0f %%", v * 100)
                    }
                    ParamSlider(title: "Ton", value: global(\.delayTone), range: 0...1) { v in
                        String(format: "%.0f Hz", 500 * powf(36, v))
                    }
                    Toggle("Ping-pong", isOn: Binding(get: { state.project.delayPingPong }, set: {
                        state.project.delayPingPong = $0
                        state.applyGlobals()
                    }))
                }

                Section("Apparence") {
                    Picker("Thème", selection: $state.appearance) {
                        ForEach(Appearance.allCases) { a in Text(a.rawValue).tag(a) }
                    }
                    Picker("Accent", selection: $state.accent) {
                        ForEach(Accent.allCases) { a in Text(a.rawValue).tag(a) }
                    }
                }

                Section("Gamme") {
                    Picker("Tonique", selection: root) {
                        ForEach(0..<12, id: \.self) { i in Text(noteNames[i]).tag(i) }
                    }
                    Picker("Gamme", selection: scale) {
                        ForEach(ScaleType.allCases) { s in Text(s.rawValue).tag(s) }
                    }
                }

                Section("Jeu") {
                    Toggle("Vélocité au doigt", isOn: $state.velocityByPosition)
                    Toggle("Haptique", isOn: $state.haptics)
                    Toggle("Métronome", isOn: Binding(get: { state.metronome }, set: { state.setMetronome($0) }))
                }

                Section("Sampling") {
                    ParamSlider(title: "Seuil silence", value: $state.trimThresholdDb,
                                range: -80...(-20)) { v in String(format: "%.0f dB", v) }
                    Toggle("Normaliser", isOn: $state.normalizeRecordings)
                    LabeledContent("Entrée", value: state.audio.inputName)
                }

                Section("Audio") {
                    LabeledContent("Fréquence", value: String(format: "%.0f Hz", state.audio.sampleRate))
                    LabeledContent("Buffer", value: String(format: "%.1f ms", state.audio.bufferMs))
                    if let error = state.audio.lastError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }

                Section("Projet") {
                    TextField("nom", text: Binding(get: { state.project.name },
                                                   set: { state.project.name = $0; state.markDirty() }))
                    Button {
                        state.renameProject(state.project.name)
                        confirmSaved("enregistré")
                    } label: {
                        HStack {
                            Text("Enregistrer")
                            Spacer()
                            if let savedNote {
                                Text("✓ " + savedNote).foregroundStyle(state.accent.color)
                            }
                        }
                    }
                    Button("Enregistrer sous…") {
                        saveAsName = state.project.name + " v2"
                        askSaveAs = true
                    }
                    Button("Mes projets") {
                        dismiss()
                        state.closeProject()
                    }
                }
            }
            .listStyle(.plain)
            .font(Theme.mono(13))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .alert("Enregistrer sous", isPresented: $askSaveAs) {
                TextField("nom", text: $saveAsName)
                Button("Annuler", role: .cancel) {}
                Button("OK") {
                    state.saveAs(saveAsName)
                    confirmSaved("copie : " + state.project.name)
                }
            }
        }
    }

    /// Retour visible et haptique après une sauvegarde.
    private func confirmSaved(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        savedNote = text + " · " + f.string(from: Date())
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        Task {
            try? await Task.sleep(for: .seconds(4))
            savedNote = nil
        }
    }
}
