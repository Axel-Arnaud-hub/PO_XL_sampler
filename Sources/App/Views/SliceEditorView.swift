import SwiftUI

/// Retouche d'une slice (comme sur le PO) : loupe sur la slice, début et fin
/// déplaçables au doigt, réglage fin à la milliseconde.
struct SliceEditorView: View {
    @EnvironmentObject private var state: AppState
    let pad: Int
    let accent: Color

    @State private var k = 0
    @State private var winLo: Float = 0
    @State private var winHi: Float = 1
    @State private var peaks: [Float] = []
    @State private var dragging: Int? = nil  // 0 = début, 1 = fin

    private var count: Int { state.project.pads[pad].slices.count }
    private var bounds: (Float, Float) { state.sliceBounds(pad, k) }

    /// Une milliseconde en fraction du sample.
    private var oneMs: Float {
        let f = state.sampleFrames(pad)
        return f > 0 ? Float(state.audio.sampleRate * 0.001) / Float(f) : 0.0001
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("chop").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                PillButton(title: "‹", accent: accent) { select(k - 1) }
                Text(String(format: "%02d", k + 1))
                    .font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 28)
                PillButton(title: "›", accent: accent) { select(k + 1) }
                Spacer()
                PillButton(title: "écouter", icon: "play.fill", on: true, accent: accent) {
                    state.previewSlice(pad, k)
                }
            }
            zoom.frame(height: 90)
            HStack(spacing: 6) {
                nudge("début", isEnd: false)
                Spacer()
                Text(String(format: "%.0f ms", Double(bounds.1 - bounds.0) / Double(max(oneMs, 1e-9))))
                    .font(Theme.mono(11)).foregroundStyle(Theme.dim)
                Spacer()
                nudge("fin", isEnd: true)
            }
        }
        .onAppear {
            k = state.lastSlice(pad)
            refresh()
        }
        .onChange(of: count) { _, n in
            k = min(k, max(0, n - 1))
            refresh()
        }
    }

    private func select(_ i: Int) {
        guard count > 0 else { return }
        k = (i + count) % count
        refresh()
        state.previewSlice(pad, k)
    }

    /// Recentre la loupe sur la slice (avec un peu d'air de chaque côté).
    private func refresh() {
        guard count > 0 else { peaks = []; return }
        let (s0, s1) = bounds
        let margin = max((s1 - s0) * 0.3, oneMs * 15)
        winLo = max(0, s0 - margin)
        winHi = min(1, s1 + margin)
        peaks = state.zoomPeaks(pad, from: winLo, to: winHi)
    }

    private func nudge(_ title: String, isEnd: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            PillButton(title: "◂", accent: accent) { move(isEnd: isEnd, by: -oneMs) }
            PillButton(title: "▸", accent: accent) { move(isEnd: isEnd, by: oneMs) }
        }
    }

    private func move(isEnd: Bool, by delta: Float) {
        let (s0, s1) = bounds
        if isEnd { state.setSliceEnd(pad, k, s1 + delta) } else { state.setSliceStart(pad, k, s0 + delta) }
    }

    private var zoom: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let span = max(1e-6, winHi - winLo)
            let b = bounds
            let s0 = b.0, s1 = b.1
            let x0 = CGFloat((s0 - winLo) / span) * w
            let x1 = CGFloat((s1 - winLo) / span) * w
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    guard !peaks.isEmpty else { return }
                    var path = Path()
                    let n = peaks.count
                    for i in 0..<n {
                        let x = CGFloat(i) / CGFloat(n) * size.width
                        let a = CGFloat(min(1, peaks[i])) * size.height / 2
                        path.move(to: CGPoint(x: x, y: size.height / 2 - a))
                        path.addLine(to: CGPoint(x: x, y: size.height / 2 + a))
                    }
                    context.stroke(path, with: .color(Theme.dim), lineWidth: 1)
                }
                Rectangle()
                    .fill(accent.opacity(0.18))
                    .frame(width: max(0, x1 - x0))
                    .offset(x: x0)
                Rectangle().fill(Theme.text).frame(width: 2).offset(x: x0 - 1)
                Rectangle().fill(accent).frame(width: 2).offset(x: x1 - 1)
            }
            .background(Theme.surface)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let x = Float(min(1, max(0, v.location.x / max(1, w))))
                        let pos = winLo + x * span
                        if dragging == nil { dragging = abs(pos - s0) <= abs(pos - s1) ? 0 : 1 }
                        if dragging == 0 { state.setSliceStart(pad, k, pos) } else { state.setSliceEnd(pad, k, pos) }
                    }
                    .onEnded { _ in
                        dragging = nil
                        refresh()
                        state.previewSlice(pad, k)
                    }
            )
        }
        .clipShape(Rectangle())
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
    }
}
