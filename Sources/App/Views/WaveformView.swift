import SwiftUI

/// Forme d'onde avec les points de début et de fin, déplaçables au doigt.
/// Pinch : zoom / dézoom autour des doigts. Zoomé, la bande du dessous montre la vue
/// dans le sample entier : glisser dessus pour se déplacer.
struct WaveformView: View {
    let peaks: [Float]
    @Binding var start: Float
    @Binding var end: Float
    var slices: [Float] = []
    var accent: Color = .white
    /// Boucle : début et fin déplaçables (crochets en couleur d'accent). nil = pas de boucle.
    var loopStart: Binding<Float>? = nil
    var loopEnd: Binding<Float>? = nil
    /// Crêtes détaillées d'une zone (de, à), pour le zoom. nil = crêtes de l'aperçu.
    var detail: ((Float, Float) -> [Float])? = nil

    @State private var viewLo: Float = 0
    @State private var viewSpan: Float = 1
    @State private var pinchBase: (lo: Float, span: Float)?
    @State private var dragOrigin: (s: Float, e: Float, ls: Float?, le: Float?)?
    @State private var detailPeaks: [Float] = []
    @State private var detailKey = ""

    private static let minSpan: Float = 0.002
    private var zoomed: Bool { viewSpan < 0.999 }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                wave(w: w)
            }
            .clipShape(Rectangle())
            if zoomed {
                GeometryReader { geo in minimap(w: geo.size.width) }
                    .frame(height: 12)
            }
        }
        .onAppear { refreshDetail() }
    }

    private func toX(_ p: Float, _ w: CGFloat) -> CGFloat { CGFloat((p - viewLo) / viewSpan) * w }
    private func fromX(_ x: CGFloat, _ w: CGFloat) -> Float {
        min(1, max(0, viewLo + Float(x / max(1, w)) * viewSpan))
    }

    private func wave(w: CGFloat) -> some View {
        let lo = toX(min(start, end), w), hi = toX(max(start, end), w)
        return ZStack(alignment: .leading) {
            Canvas { context, size in
                let useDetail = zoomed && !detailPeaks.isEmpty
                let data = useDetail ? detailPeaks : peaks
                guard !data.isEmpty else { return }
                var path = Path()
                let n = data.count
                for i in 0..<n {
                    // position dans le sample de la case i
                    let pos = useDetail ? viewLo + Float(i) / Float(n) * viewSpan : Float(i) / Float(n)
                    let x = toX(pos, size.width)
                    if x < -1 || x > size.width + 1 { continue }
                    let a = CGFloat(min(1, data[i])) * size.height / 2
                    path.move(to: CGPoint(x: x, y: size.height / 2 - a))
                    path.addLine(to: CGPoint(x: x, y: size.height / 2 + a))
                }
                context.stroke(path, with: .color(accent.opacity(0.85)), lineWidth: 1)
                var marks = Path()
                for s in slices {
                    let x = toX(s, size.width)
                    marks.move(to: CGPoint(x: x, y: 0))
                    marks.addLine(to: CGPoint(x: x, y: size.height))
                }
                context.stroke(marks, with: .color(.white.opacity(0.35)), lineWidth: 1)
            }
            Rectangle()
                .fill(Theme.background.opacity(0.6))
                .frame(width: min(w, max(0, lo)))
            Rectangle()
                .fill(Theme.background.opacity(0.6))
                .frame(width: min(w, max(0, w - hi)))
                .offset(x: max(0, hi))
            if let ls = loopStart?.wrappedValue, let le = loopEnd?.wrappedValue {
                let a = toX(ls, w), b = toX(le, w)
                Rectangle()
                    .fill(accent.opacity(0.15))
                    .frame(width: max(0, min(w, b) - max(0, a)))
                    .offset(x: max(0, a))
                Rectangle().fill(accent).frame(width: 2).offset(x: a - 1)
                Rectangle().fill(accent).frame(width: 2).offset(x: b - 1)
                Text("[").font(Theme.mono(11, .bold)).foregroundStyle(accent)
                    .offset(x: a + 3, y: -40)
                Text("]").font(Theme.mono(11, .bold)).foregroundStyle(accent)
                    .offset(x: b - 10, y: -40)
            }
            Rectangle().fill(Theme.text).frame(width: 2).offset(x: toX(start, w) - 1)
            Rectangle().fill(Theme.text).frame(width: 2).offset(x: toX(end, w) - 1)
        }
        .background(Theme.surface)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard pinchBase == nil else { return }
                    if dragOrigin == nil {
                        dragOrigin = (start, end, loopStart?.wrappedValue, loopEnd?.wrappedValue)
                    }
                    moveMarker(to: fromX(value.location.x, w))
                }
                .onEnded { _ in dragOrigin = nil }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if pinchBase == nil {
                        pinchBase = (viewLo, viewSpan)
                        // le premier doigt a pu bouger un repère : on le remet
                        if let o = dragOrigin {
                            start = o.s
                            end = o.e
                            if let ls = o.ls { loopStart?.wrappedValue = ls }
                            if let le = o.le { loopEnd?.wrappedValue = le }
                        }
                    }
                    guard let base = pinchBase else { return }
                    let anchor = Float(value.startAnchor.x)
                    let p0 = base.lo + anchor * base.span
                    let span = min(1, max(Self.minSpan, base.span / Float(max(0.05, value.magnification))))
                    viewSpan = span
                    viewLo = min(1 - span, max(0, p0 - anchor * span))
                    refreshDetail()
                }
                .onEnded { _ in
                    pinchBase = nil
                    dragOrigin = nil
                    if viewSpan > 0.97 { viewLo = 0; viewSpan = 1 }
                    refreshDetail()
                }
        )
    }

    private func moveMarker(to x: Float) {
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
            start = max(0, min(x, end - 0.0002))
        } else {
            end = min(1, max(x, start + 0.0002))
        }
    }

    /// Bande d'aperçu sous la forme d'onde zoomée : la zone visible, déplaçable au doigt.
    private func minimap(w: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Theme.surface)
            Rectangle().fill(Theme.text).frame(width: 1).offset(x: CGFloat(start) * w)
            Rectangle().fill(Theme.text).frame(width: 1).offset(x: CGFloat(end) * w)
            Rectangle()
                .stroke(accent, lineWidth: 1)
                .background(accent.opacity(0.25))
                .frame(width: max(4, CGFloat(viewSpan) * w))
                .offset(x: CGFloat(viewLo) * w)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let c = Float(value.location.x / max(1, w))
                    viewLo = min(1 - viewSpan, max(0, c - viewSpan / 2))
                    refreshDetail()
                }
        )
    }

    private func refreshDetail() {
        guard zoomed, let detail else {
            detailPeaks = []
            return
        }
        let key = String(format: "%.5f-%.5f", viewLo, viewSpan)
        guard key != detailKey else { return }
        detailKey = key
        detailPeaks = detail(viewLo, viewLo + viewSpan)
    }
}
