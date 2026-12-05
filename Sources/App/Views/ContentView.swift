import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEditor = false
    @State private var showSettings = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 14) {
            TopBarView(showSettings: $showSettings)
            ModeTabs()
            ContextBarView()
                .frame(height: 92, alignment: .top)
            Spacer(minLength: 0)
            PadGridContainer()
            Spacer(minLength: 0)
            BottomBarView(showEditor: $showEditor, showImporter: $showImporter, showSettings: $showSettings)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .background(Theme.background.ignoresSafeArea())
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
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.raised, in: Capsule())
                    .overlay(Capsule().stroke(Theme.line))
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
    }
}

/// Les six modes, en onglets à icônes.
struct ModeTabs: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: 6) {
            ForEach(PadMode.allCases) { mode in
                let on = state.mode == mode
                Button {
                    state.setMode(mode)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: mode.icon).font(.system(size: 15, weight: .medium))
                        Text(mode.rawValue).font(Theme.mono(10, .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(on ? Color.black : Theme.dim)
                    .background(on ? state.accent.color : Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
