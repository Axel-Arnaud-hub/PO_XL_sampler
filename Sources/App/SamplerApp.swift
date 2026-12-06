import SwiftUI

@main
struct SamplerApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(state.live)
                .preferredColorScheme(state.appearance.scheme)
                .tint(state.accent.color)
        }
    }
}

/// Écran d'accueil au lancement, puis l'appli.
struct RootView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        if state.showHome {
            HomeView()
        } else {
            ContentView()
        }
    }
}
