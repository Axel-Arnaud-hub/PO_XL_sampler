import SwiftUI

@main
struct SamplerApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .environmentObject(state.live)
                .preferredColorScheme(.dark)
                .tint(state.accent.color)
        }
    }
}
