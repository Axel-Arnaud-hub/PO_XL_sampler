import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showEditor: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 6) {
            barButton(icon: "mic.fill", title: state.samplingArmed ? "rec armé" : "sampler",
                      on: state.samplingArmed, onColor: .red) {
                state.armSampling(!state.samplingArmed)
            }
            barButton(icon: "square.and.arrow.down", title: "importer") { showImporter = true }
            barButton(icon: "waveform", title: "éditer") { showEditor = true }
            barButton(icon: "gearshape", title: "réglages") { showSettings = true }
        }
    }

    private func barButton(icon: String, title: String, on: Bool = false, onColor: Color = .white,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium))
                Text(title).font(Theme.mono(10))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(on ? Color.black : Theme.dim)
            .background(on ? onColor : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
