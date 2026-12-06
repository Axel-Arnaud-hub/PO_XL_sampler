import SwiftUI

struct BottomBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showEditor: Bool
    @Binding var showImporter: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 0) {
            samplerButton
            barButton(icon: "square.and.arrow.down", title: "importer") { showImporter = true }
            barButton(icon: "waveform", title: "éditer") { showEditor = true }
            barButton(icon: "gearshape", title: "réglages") { showSettings = true }
        }
        .termBox()
    }

    /// Tap : sampler au micro. Appui long : resample (vibration, le bouton affiche « resample »).
    private var samplerButton: some View {
        let resampling = state.resampleStage != nil
        let on = state.samplingArmed || resampling
        return Text(resampling ? "resample" : (state.samplingArmed ? "● rec" : "sampler"))
            .font(Theme.mono(11, on ? .heavy : .medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(on ? Theme.onAccent : Theme.text)
            .background(resampling ? state.accent.color : (on ? Color.red : Theme.background))
            .contentShape(Rectangle())
            .onTapGesture {
                if resampling { state.cancelResample() } else { state.armSampling(!state.samplingArmed) }
            }
            .onLongPressGesture(minimumDuration: 0.5) {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                if resampling { state.cancelResample() } else { state.beginResample() }
            }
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
