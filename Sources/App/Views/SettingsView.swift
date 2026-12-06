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

    private static let delayChoices: [(String, Float)] = [("1/16", 1), ("1/8", 2), ("1/8.", 3),
                                                           ("1/4", 4), ("1/4.", 6), ("1/2", 8)]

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
                    Stepper(String(format: "Fine ±0.1"), value: tempo, in: 40...300, step: 0.1)
                    Slider(value: tempo, in: 60...220, step: 1)
                    ParamSlider(title: "Swing", value: swing, range: 0...0.5) { v in
                        String(format: "%.0f %%", v * 200)
                    }
                }

                Section("Transpose") {
                    ParamSlider(title: "Pitch", value: transpose, range: -12...12, step: 1) { v in
                        String(format: "%+.0f st", v)
                    }
                }


                Section("Appearance") {
                    Picker("Theme", selection: $state.appearance) {
                        ForEach(Appearance.allCases) { a in Text(a.title).tag(a) }
                    }
                    Picker("Accent", selection: $state.accent) {
                        ForEach(Accent.allCases) { a in Text(a.title).tag(a) }
                    }
                }

                Section("Scale") {
                    Picker("Root", selection: root) {
                        ForEach(0..<12, id: \.self) { i in Text(noteNames[i]).tag(i) }
                    }
                    Picker("Scale", selection: scale) {
                        ForEach(ScaleType.allCases) { s in Text(s.title).tag(s) }
                    }
                }

                Section("Play") {
                    Toggle("Velocity by position", isOn: $state.velocityByPosition)
                    Toggle("Haptics", isOn: $state.haptics)
                    Toggle("Metronome", isOn: Binding(get: { state.metronome }, set: { state.setMetronome($0) }))
                }

                Section("Sampling") {
                    ParamSlider(title: "Silence threshold", value: $state.trimThresholdDb,
                                range: -80...(-20)) { v in String(format: "%.0f dB", v) }
                    Toggle("Normalize", isOn: $state.normalizeRecordings)
                    LabeledContent("Input", value: state.audio.inputName)
                }

                Section("Audio") {
                    LabeledContent("Sample rate", value: String(format: "%.0f Hz", state.audio.sampleRate))
                    LabeledContent("Buffer", value: String(format: "%.1f ms", state.audio.bufferMs))
                    if let error = state.audio.lastError {
                        Text(error).foregroundStyle(.red).font(.caption)
                    }
                }

                Section("Project") {
                    TextField("name", text: Binding(get: { state.project.name },
                                                   set: { state.project.name = $0; state.markDirty() }))
                    Button {
                        state.renameProject(state.project.name)
                        confirmSaved("saved")
                    } label: {
                        HStack {
                            Text("Save")
                            Spacer()
                            if let savedNote {
                                Text("✓ " + savedNote).foregroundStyle(state.accent.color)
                            }
                        }
                    }
                    Button("Save as…") {
                        saveAsName = state.project.name + " v2"
                        askSaveAs = true
                    }
                    Button("Projects") {
                        dismiss()
                        state.closeProject()
                    }
                }
            }
            .listStyle(.plain)
            .font(Theme.mono(13))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .alert("Save as", isPresented: $askSaveAs) {
                TextField("name", text: $saveAsName)
                Button("Cancel", role: .cancel) {}
                Button("OK") {
                    state.saveAs(saveAsName)
                    confirmSaved("copy: " + state.project.name)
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
