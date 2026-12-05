import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showEditor: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack {
            barButton(icon: "mic.circle.fill", title: state.samplingArmed ? "REC armé" : "Sampler",
                      tint: state.samplingArmed ? .red : .secondary) {
                state.armSampling(!state.samplingArmed)
                if state.mode != .play { state.mode = .play }
            }
            barButton(icon: "square.and.arrow.down", title: "Importer", tint: .secondary) {
                showImporter = true
            }
            barButton(icon: "slider.horizontal.3", title: "Éditer", tint: .secondary) {
                showEditor = true
            }
            barButton(icon: "gearshape", title: "Réglages", tint: .secondary) {
                showSettings = true
            }
        }
    }

    private func barButton(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}
