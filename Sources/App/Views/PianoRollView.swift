import SwiftUI

/// Onglet steps, vue « roll » : 16 lignes (notes ou chops) × 16 pas de la page.
/// Tap = pose / enlève une note. Glisser depuis une note = l'étirer ;
/// glisser depuis une case vide = poser une note et la tirer. Bande « vel » en bas.
struct PianoRollView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    private struct Drag {
        var key: Int
        var col: Int
        var start: Int?     // pas de départ de la note tirée
        var moved = false
    }
    @State private var drag: Drag?

    private let labelW: CGFloat = 34
    private let velH: CGFloat = 34
    private let headerH: CGFloat = 28

    private var pad: Int { state.selectedPad }
    private var drum: Bool { state.selected.kind == .drum }
    private var accent: Color { state.accent.color }

    var body: some View {
        _ = state.stepsVersion
        _ = live.stepsTick
        let rows = state.rollRows(pad)
        return VStack(spacing: 6) {
            header(rows)
                .frame(height: headerH)
            GeometryReader { geo in
                let gridH = geo.size.height - velH - 6
                VStack(spacing: 6) {
                    grid(rows, size: CGSize(width: geo.size.width, height: gridH))
                        .frame(height: gridH)
                    velLane(width: geo.size.width)
                        .frame(height: velH)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: en-tête

    private func header(_ rows: [Int]) -> some View {
        HStack(spacing: 6) {
            if drum {
                Text("chops").font(Theme.mono(11, .medium)).foregroundStyle(Theme.dim)
            } else {
                PillButton(title: "all", on: !state.rollScaleOnly, accent: accent) { state.rollScaleOnly = false }
                PillButton(title: "scale", on: state.rollScaleOnly, accent: accent) { state.rollScaleOnly = true }
            }
            Spacer()
            if let hi = rows.first, let lo = rows.last {
                Text("\(rowLabel(lo))–\(rowLabel(hi))")
                    .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            PillButton(title: "▲", accent: accent) { state.rollScroll(pad, up: true) }
            PillButton(title: "▼", accent: accent) { state.rollScroll(pad, up: false) }
        }
    }

    private func rowLabel(_ key: Int) -> String {
        drum ? "\(key + 1)" : state.noteLabel(key)
    }

    // MARK: grille

    private struct Bar { var row: Int; var c0: Int; var c1: Int; var key: Int; var start: Int }

    private func bars(_ rows: [Int]) -> [Bar] {
        let first = state.page * 16
        var out: [Bar] = []
        for t in max(0, first - 64)..<(first + 16) {
            for n in state.rollNotes(pad, t) {
                guard let row = rows.firstIndex(of: n.key) else { continue }
                let end = t + max(1, n.len) - 1
                guard end >= first else { continue }
                out.append(Bar(row: row, c0: max(0, t - first), c1: min(15, end - first), key: n.key, start: t))
            }
        }
        return out
    }

    private func grid(_ rows: [Int], size: CGSize) -> some View {
        let cellW = (size.width - labelW) / 16
        let cellH = size.height / 16
        let first = state.page * 16
        let len = state.trackLength
        let root = state.project.scaleRoot
        let barsNow = bars(rows)
        let head = state.isPlaying && live.playingPattern == state.pattern ? live.trackStep - first : -1
        let isDrum = drum

        return Canvas { ctx, _ in
            for (r, key) in rows.enumerated() {
                let y = CGFloat(r) * cellH
                let black = !isDrum && [1, 3, 6, 8, 10].contains(((key % 12) + 12) % 12)
                let isRoot = !isDrum && ((key - root) % 12 + 12) % 12 == 0
                // touche
                let keyRect = CGRect(x: 0, y: y, width: labelW - 2, height: cellH - 1)
                ctx.fill(Path(keyRect), with: .color(black ? Theme.background : Theme.raised))
                ctx.draw(Text(rowLabel(key)).font(Theme.mono(9, isRoot ? .bold : .regular))
                            .foregroundColor(isRoot ? accent : (black ? Theme.dim : Theme.text)),
                         at: CGPoint(x: labelW / 2 - 1, y: y + cellH / 2))
                // cases
                for c in 0..<16 {
                    let step = first + c
                    let rect = CGRect(x: labelW + CGFloat(c) * cellW, y: y, width: cellW - 1, height: cellH - 1)
                    let base = step >= len ? Theme.background : (black ? Theme.surface : Theme.raised)
                    ctx.fill(Path(rect), with: .color(base))
                    if c % 4 == 0 && step < len {
                        ctx.fill(Path(CGRect(x: rect.minX, y: y, width: 1, height: cellH - 1)),
                                 with: .color(Theme.lineStrong))
                    }
                }
            }
            // tête de lecture
            if head >= 0 && head < 16 {
                let x = labelW + CGFloat(head) * cellW
                ctx.fill(Path(CGRect(x: x, y: 0, width: cellW - 1, height: size.height)),
                         with: .color(Theme.text.opacity(0.12)))
            }
            // notes
            for b in barsNow {
                let rect = CGRect(x: labelW + CGFloat(b.c0) * cellW + 1, y: CGFloat(b.row) * cellH + 2,
                                  width: CGFloat(b.c1 - b.c0 + 1) * cellW - 3, height: cellH - 5)
                ctx.fill(Path(rect), with: .color(accent))
                // bord droit : poignée pour étirer
                ctx.fill(Path(CGRect(x: rect.maxX - 3, y: rect.minY + 2, width: 2, height: max(1, rect.height - 4))),
                         with: .color(Theme.onAccent.opacity(0.6)))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in dragChanged(g, rows: rows, cellW: cellW, cellH: cellH) }
            .onEnded { _ in dragEnded() })
    }

    private func cell(_ p: CGPoint, rows: [Int], cellW: CGFloat, cellH: CGFloat) -> (key: Int, col: Int)? {
        guard p.x >= labelW, !rows.isEmpty else { return nil }
        let c = min(15, max(0, Int((p.x - labelW) / cellW)))
        let r = min(rows.count - 1, max(0, Int(p.y / cellH)))
        return (rows[r], c)
    }

    private func dragChanged(_ g: DragGesture.Value, rows: [Int], cellW: CGFloat, cellH: CGFloat) {
        let first = state.page * 16
        if drag == nil {
            guard let hit = cell(g.startLocation, rows: rows, cellW: cellW, cellH: cellH) else { return }
            let step = first + hit.col
            guard step < state.trackLength else { return }
            drag = Drag(key: hit.key, col: hit.col,
                        start: state.rollNoteCovering(pad, key: hit.key, step: step)?.start)
        }
        guard var d = drag else { return }
        let dist = hypot(g.translation.width, g.translation.height)
        if !d.moved && dist < 8 { return }
        if !d.moved {
            d.moved = true
            if d.start == nil {
                let step = first + d.col
                if state.rollAddNote(pad: pad, key: d.key, step: step) { d.start = step }
            }
        }
        if let s = d.start {
            let c = min(15, max(0, Int((g.location.x - labelW) / cellW)))
            let end = min(state.trackLength - 1, first + c)
            state.rollSetLength(pad: pad, key: d.key, start: s, len: end - s + 1)
        }
        drag = d
    }

    private func dragEnded() {
        if let d = drag, !d.moved {
            state.rollTap(pad: pad, key: d.key, step: state.page * 16 + d.col)
        }
        drag = nil
    }

    // MARK: vélocité

    private func velLane(width: CGFloat) -> some View {
        let cellW = (width - labelW) / 16
        let first = state.page * 16
        let len = state.trackLength
        let vels: [Float] = (0..<16).map { c in
            first + c < len ? state.stepVelocity(pad: pad, step: first + c) : 0
        }
        return Canvas { ctx, size in
            ctx.draw(Text("vel").font(Theme.mono(9)).foregroundColor(Theme.dim),
                     at: CGPoint(x: labelW / 2 - 1, y: size.height / 2))
            for c in 0..<16 {
                let x = labelW + CGFloat(c) * cellW
                ctx.fill(Path(CGRect(x: x, y: 0, width: cellW - 1, height: size.height)),
                         with: .color(first + c < len ? Theme.surface : Theme.background))
                let v = CGFloat(vels[c])
                if v > 0 {
                    let h = max(1, v * size.height)
                    ctx.fill(Path(CGRect(x: x + 2, y: size.height - h, width: cellW - 5, height: h)),
                             with: .color(accent.opacity(0.8)))
                }
            }
        }
        .termBox()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            guard g.location.x >= labelW else { return }
            let c = min(15, max(0, Int((g.location.x - labelW) / cellW)))
            let step = first + c
            guard step < len else { return }
            let v = Float(1 - g.location.y / velH)
            state.rollSetVelocity(pad: pad, step: step, max(0.001, min(1, v)))
        })
    }
}
