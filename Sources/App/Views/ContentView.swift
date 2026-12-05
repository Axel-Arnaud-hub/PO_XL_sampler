import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEditor = false
    @State private var showSettings = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 10) {
            TopBarView(showSettings: $showSettings)
            Picker("Mode", selection: $state.mode) {
                ForEach(PadMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("Banque", selection: $state.bank) {
                ForEach(0..<Layout.banks, id: \.self) { b in
                    Text("Banque \(["A", "B", "C", "D"][b])").tag(b)
                }
            }
            .pickerStyle(.segmented)

            ModeToolbarView()
                .frame(minHeight: 44)

            Spacer(minLength: 0)
            PadGridView()
            Spacer(minLength: 0)

            BottomBarView(showEditor: $showEditor, showImporter: $showImporter, showSettings: $showSettings)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .sheet(isPresented: $showEditor) {
            PadEditorView(pad: state.selectedPad)
                .environmentObject(state)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(state)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): state.importFiles(urls)
            case .failure(let error): state.message = error.localizedDescription
            }
        }
        .overlay(alignment: .top) {
            if let message = state.message {
                Text(message)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 4)
                    .onTapGesture { state.message = nil }
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if state.message == message { state.message = nil }
                    }
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { state.save() }
        }
        .onChange(of: state.mode) {
            state.releaseAllFx()
        }
    }
}
