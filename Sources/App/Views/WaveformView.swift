import SwiftUI

/// Forme d'onde avec les points de début et de fin, déplaçables au doigt.
struct WaveformView: View {
    let peaks: [Float]
    @Binding var start: Float
    @Binding var end: Float
    var slices: [Float] = []
    var accent: Color = .white
    /// Boucle : début et fin déplaçables (crochets en couleur d'accent). nil = pas de boucle.
    var loopStart: Binding<Float>? = nil
    var loopEnd: Binding<Float>? = nil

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
                    .fill(Theme.background.opacity(0.6))
                    .frame(width: max(0, lo * w))
                Rectangle()
                    .fill(Theme.background.opacity(0.6))
                    .frame(width: max(0, (1 - hi) * w))
                    .offset(x: hi * w)
                if let ls = loopStart?.wrappedValue, let le = loopEnd?.wrappedValue {
                    Rectangle()
                        .fill(accent.opacity(0.15))
                        .frame(width: max(0, CGFloat(le - ls) * w))
                        .offset(x: CGFloat(ls) * w)
                    Rectangle().fill(accent).frame(width: 2).offset(x: CGFloat(ls) * w - 1)
                    Rectangle().fill(accent).frame(width: 2).offset(x: CGFloat(le) * w - 1)
                    Text("[").font(Theme.mono(11, .bold)).foregroundStyle(accent)
                        .offset(x: CGFloat(ls) * w + 3, y: -40)
                    Text("]").font(Theme.mono(11, .bold)).foregroundStyle(accent)
                        .offset(x: CGFloat(le) * w - 10, y: -40)
                }
                Rectangle()
                    .fill(Theme.text)
                    .frame(width: 2)
                    .offset(x: CGFloat(start) * w - 1)
                Rectangle()
                    .fill(Theme.text)
                    .frame(width: 2)
                    .offset(x: CGFloat(end) * w - 1)
            }
            .background(Theme.surface)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let x = Float(min(1, max(0, value.location.x / max(1, w))))
                        // avec une boucle : on attrape le repère le plus proche parmi les quatre
                        if let ls = loopStart, let le = loopEnd {
                            let d = [abs(x - start), abs(x - end), abs(x - ls.wrappedValue), abs(x - le.wrappedValue)]
                            let k = d.firstIndex(of: d.min() ?? 0) ?? 0
                            if k == 2 {
                                ls.wrappedValue = max(0, min(x, le.wrappedValue - 0.002))
                                return
                            } else if k == 3 {
                                le.wrappedValue = min(1, max(x, ls.wrappedValue + 0.002))
                                return
                            }
                        }
                        if abs(x - start) <= abs(x - end) {
                            start = max(0, min(x, end - 0.001))
                        } else {
                            end = min(1, max(x, start + 0.001))
                        }
                    }
            )
        }
        .clipShape(Rectangle())
    }
}
