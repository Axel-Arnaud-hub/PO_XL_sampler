import SwiftUI

struct TopBarView: View {
    @EnvironmentObject private var state: AppState
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 8) {
            roundButton(icon: state.isPlaying ? "stop.fill" : "play.fill", on: state.isPlaying) {
                state.togglePlay()
            }
            roundButton(icon: "circle.fill", on: state.liveRecord, onColor: .red) {
                state.setLiveRecord(!state.liveRecord)
            }
            roundButton(icon: "metronome", on: state.metronome) {
                state.setMetronome(!state.metronome)
            }
            TransportReadout()
            Spacer()
            Button {
                showSettings = true
            } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(String(format: "%.1f", state.project.tempo)).font(Theme.mono(17, .semibold))
                    Text(state.project.transpose == 0 ? "bpm" : String(format: "bpm · %+.0f st", state.project.transpose))
                        .font(Theme.mono(9)).foregroundStyle(Theme.dim)
                }
                .foregroundStyle(Theme.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            PeakMeter()
                .frame(width: 6, height: 34)
        }
    }

    private func roundButton(icon: String, on: Bool, onColor: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(on ? Color.black : Theme.text)
                .background(on ? (onColor ?? state.accent.color) : Theme.surface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Pattern et pas en cours : seule partie de la barre qui change pendant la lecture.
struct TransportReadout: View {
    @EnvironmentObject private var live: LiveState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("p\(live.playingPattern + 1)").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
            Text(live.currentStep >= 0 ? String(format: "%02d", live.currentStep + 1) : "--")
                .font(Theme.mono(10)).foregroundStyle(Theme.dim)
        }
        .frame(width: 34, alignment: .leading)
    }
}

struct PeakMeter: View {
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var state: AppState

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(Theme.raised)
                Capsule()
                    .fill(live.peak > 0.95 ? Color.red : state.accent.color)
                    .frame(height: geo.size.height * CGFloat(min(1, max(0, live.peak))))
            }
        }
    }
}
