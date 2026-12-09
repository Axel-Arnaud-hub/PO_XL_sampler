import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var askSaveAs = false
    @State private var savedNote: String?
    @State private var saveAsName = ""
    @State private var askStems = false
    @State private var stemsChain = false
    @State private var stemsName = ""
    @State private var askMix = false
    @State private var mixChain = false
    @State private var stemFiles: StemFiles?
    @State private var askVideo = false
    @State private var videoChain = false

    struct StemFiles: Identifiable {
        let urls: [URL]
        var id: String { urls.map(\.path).joined() }
    }

    private var tempo: Binding<Float> {
        Binding(get: { state.project.tempo }, set: { state.setTempo($0) })
    }

    private var swing: Binding<Float> {
        Binding(get: { state.project.swing }, set: { state.setSwing($0) })
    }

    private var clipSoft: Binding<Float> {
        Binding(get: { state.project.clipSoft }, set: {
            state.project.clipSoft = $0
            state.applyGlobals()
        })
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
            for p in 0..<Layout.pads where state.project.pads[p].fxOn(.res) { state.applyParams(p) }  // résonateur sur la gamme
            state.markDirty()
        })
    }

    private var scale: Binding<ScaleType> {
        Binding(get: { state.project.scaleType }, set: {
            state.project.scaleType = $0
            for p in 0..<Layout.pads where state.project.pads[p].fxOn(.res) { state.applyParams(p) }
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


                Section("Clipper") {
                    ParamSlider(title: "Knee", value: clipSoft, range: 0...1) { v in
                        v < 0.05 ? "hard" : String(format: "%.0f %%", v * 100)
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

                Section("Export") {
                    Button("Mix · pattern \(state.pattern + 1)") { startMix(chain: false) }
                        .disabled(state.exporting)
                    if !state.project.chain.isEmpty && state.project.chainOn {
                        Button("Mix · chain") { startMix(chain: true) }
                            .disabled(state.exporting)
                    }
                    Button("Stems · pattern \(state.pattern + 1)") { startStems(chain: false) }
                        .disabled(state.exporting)
                    if !state.project.chain.isEmpty && state.project.chainOn {
                        Button("Stems · chain") { startStems(chain: true) }
                            .disabled(state.exporting)
                    }
                    Button("Video · pattern \(state.pattern + 1)") { startVideo(chain: false) }
                        .disabled(state.exporting)
                    if !state.project.chain.isEmpty && state.project.chainOn {
                        Button("Video · chain") { startVideo(chain: true) }
                            .disabled(state.exporting)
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
                        .disabled(state.exporting)
                }
            }
            .alert("Stems", isPresented: $askStems) {
                TextField("name", text: $stemsName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Export") {
                    state.exportStems(chain: stemsChain, name: stemsName) { urls in
                        if !urls.isEmpty { stemFiles = StemFiles(urls: urls) }
                    }
                }
            }
            .alert("Mix", isPresented: $askMix) {
                TextField("name", text: $stemsName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("WAV") { exportMix(m4a: false) }
                Button("M4A") { exportMix(m4a: true) }
            }
            .alert("Video", isPresented: $askVideo) {
                TextField("name", text: $stemsName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ForEach(VisKind.allCases) { kind in
                    Button(kind.rawValue) {
                        state.exportVideo(chain: videoChain, kind: kind, name: stemsName) { url in
                            if let url { stemFiles = StemFiles(urls: [url]) }
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(item: $stemFiles) { files in
                ExportPicker(urls: files.urls).ignoresSafeArea()
            }
            .interactiveDismissDisabled(state.exporting)
            .overlay {
                if state.exporting { RenderOverlay() }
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

    private func startMix(chain: Bool) {
        mixChain = chain
        stemsName = state.project.name
        askMix = true
    }

    private func startVideo(chain: Bool) {
        videoChain = chain
        stemsName = state.project.name
        askVideo = true
    }

    private func exportMix(m4a: Bool) {
        state.exportMix(chain: mixChain, name: stemsName, m4a: m4a) { urls in
            if !urls.isEmpty { stemFiles = StemFiles(urls: urls) }
        }
    }

    private func startStems(chain: Bool) {
        stemsChain = chain
        stemsName = state.project.name
        askStems = true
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

/// Fenêtre de rendu : bloque l'interface, montre la progression, seul bouton possible : annuler.
struct RenderOverlay: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("> render · " + state.renderTitle).font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    if let p = state.renderProgress {
                        Text("\(Int(p * 100)) %").font(Theme.mono(13)).foregroundStyle(state.accent.color)
                    }
                }
                RenderBar(progress: state.renderProgress, accent: state.accent.color)
                    .frame(height: 10)
                HStack {
                    Spacer()
                    PillButton(title: "cancel", accent: state.accent.color) { state.cancelRender() }
                }
            }
            .padding(16)
            .frame(maxWidth: 320)
            .background(Theme.background)
            .termBox(state.accent.color)
        }
    }
}

/// Barre de progression façon terminal ; sans valeur, un bloc qui va et vient.
private struct RenderBar: View {
    let progress: Double?
    let accent: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: progress != nil)) { tl in
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.surface)
                    if let p = progress {
                        Rectangle().fill(accent).frame(width: max(0, min(1, p)) * w)
                    } else {
                        let ph = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        let x = (ph < 0.5 ? ph * 2 : 2 - ph * 2) * w * 0.75
                        Rectangle().fill(accent).frame(width: w * 0.25).offset(x: x)
                    }
                }
            }
            .termBox(Theme.lineStrong)
        }
    }
}
