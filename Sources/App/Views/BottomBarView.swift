import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showEditor: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 0) {
            barButton(icon: "mic.fill", title: state.samplingArmed ? "● rec" : "sampler",
                      on: state.samplingArmed, onColor: .red) {
                state.armSampling(!state.samplingArmed)
            }
            barButton(icon: "square.and.arrow.down", title: "importer") { showImporter = true }
            barButton(icon: "waveform", title: "éditer") { showEditor = true }
            barButton(icon: "gearshape", title: "réglages") { showSettings = true }
        }
        .termBox()
    }

    private func barButton(icon: String, title: String, on: Bool = false, onColor: Color = .white,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.mono(11, on ? .heavy : .medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? Theme.onAccent : Theme.text)
                .background(on ? onColor : Theme.background)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
