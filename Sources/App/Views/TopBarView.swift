import SwiftUI

struct TopBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button {
                state.togglePlay()
            } label: {
                Image(systemName: state.isPlaying ? "stop.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 44, height: 44)
            }

            Button {
                state.setLiveRecord(!state.liveRecord)
            } label: {
                Image(systemName: "record.circle")
                    .font(.title2)
                    .foregroundStyle(state.liveRecord ? Color.red : Color.secondary)
                    .frame(width: 44, height: 44)
            }

            Button {
                state.setMetronome(!state.metronome)
            } label: {
                Image(systemName: "metronome")
                    .font(.title3)
                    .foregroundStyle(state.metronome ? Color.orange : Color.secondary)
                    .frame(width: 36, height: 44)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text("P\(state.playingPattern + 1)")
                    .font(.system(.headline, design: .monospaced))
                Text(state.currentStep >= 0 ? "pas \(state.currentStep + 1)" : "arrêt")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                showSettings = true
            } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(String(format: "%.1f", state.project.tempo))
                        .font(.system(.headline, design: .monospaced))
                    Text("BPM")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)

            PeakMeter(level: state.peak)
                .frame(width: 8, height: 36)
        }
    }
}

struct PeakMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(Color(white: 0.15))
                Capsule()
                    .fill(level > 0.95 ? Color.red : (level > 0.7 ? Color.yellow : Color.green))
                    .frame(height: geo.size.height * CGFloat(min(1, max(0, level))))
            }
        }
    }
}
