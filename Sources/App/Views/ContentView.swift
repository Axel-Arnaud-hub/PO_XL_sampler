import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEditor = false
    @State private var showSettings = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 12) {
            TopBarView(showSettings: $showSettings)
            ModeTabs()
            ContextBarView()
                .frame(height: state.mode == .patterns ? 32 : 92, alignment: .top)
            if state.mode == .patterns { ChainSlotsView() }
            Spacer(minLength: 0)
            if state.mode == .steps && state.rollView {
                PianoRollView()
            } else if state.mode == .fx && state.fxRollView {
                FxRollView()
            } else {
                PadGridContainer()
            }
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
        .sheet(item: $state.editingBus) { ref in
            BusEditorView(slot: ref.slot)
                .environmentObject(state)
                .presentationBackground(Theme.background)
        }
        .sheet(item: $state.editingStep) { ref in
            StepEditorView(ref: ref)
                .environmentObject(state)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(state)
                .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showImporter) {
            BrowserView(browser: state.browser)
                .environmentObject(state)
        }
        .overlay(alignment: .top) {
            if let message = state.message {
                Text("> " + message)
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.background)
                    .termBox(state.accent.color)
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
        HStack(spacing: 0) {
            ForEach(Array(PadMode.allCases.enumerated()), id: \.element) { i, mode in
                let on = state.mode == mode
                if i > 0 { Rectangle().fill(Theme.line).frame(width: 1, height: 44) }
                Button {
                    state.setMode(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(Theme.mono(12, on ? .heavy : .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Theme.onAccent : Theme.dim)
                        .background(on ? state.accent.color : Theme.background)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .termBox()
    }
}
