import SwiftUI

/// Forme d'onde avec les points de début et de fin, déplaçables au doigt.
struct WaveformView: View {
    let peaks: [Float]
    @Binding var start: Float
    @Binding var end: Float
    var slices: [Float] = []
    var accent: Color = .white

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let lo = CGFloat(min(start, end))
            let hi = CGFloat(max(start, end))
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
                    context.stroke(path, with: .color(accent.opacity(0.85)), lineWidth: 1)
                    var marks = Path()
                    for s in slices {
                        let x = CGFloat(s) * size.width
                        marks.move(to: CGPoint(x: x, y: 0))
                        marks.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    context.stroke(marks, with: .color(.white.opacity(0.35)), lineWidth: 1)
                }
                Rectangle()
                    .fill(Color.black.opacity(0.6))
                    .frame(width: max(0, lo * w))
                Rectangle()
                    .fill(Color.black.opacity(0.6))
                    .frame(width: max(0, (1 - hi) * w))
                    .offset(x: hi * w)
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2)
                    .offset(x: CGFloat(start) * w - 1)
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2)
                    .offset(x: CGFloat(end) * w - 1)
            }
            .background(Color(white: 0.08))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = Float(min(1, max(0, value.location.x / max(1, w))))
                        if abs(x - start) <= abs(x - end) {
                            start = max(0, min(x, end - 0.001))
                        } else {
                            end = min(1, max(x, start + 0.001))
                        }
                    }
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
