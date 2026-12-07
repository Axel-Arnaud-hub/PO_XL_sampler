import SwiftUI

/// Onglet fx, vue « roll » : un rang par fx de la grille du projet × 16 pas de la page,
/// sur toute la longueur de l'automation (plus longue séquence du pattern).
/// Tap = pose / enlève le fx sur le pas ; glisser = peindre (ou effacer) sur le rang.
struct FxRollView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    private struct Paint {
        var row: Int
        var on: Bool
        var done: Set<Int>
    }
    @State private var paint: Paint?

    private let labelW: CGFloat = 76
    private let headerH: CGFloat = 28

    private var accent: Color { state.accent.color }

    var body: some View {
        _ = state.fxVersion
        _ = live.currentStep
        let rows = state.fxRollRows
        let len = state.fxLength
        let pages = max(1, (len + 15) / 16)
        let page = min(state.fxRollPage, pages - 1)
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(page * 16 + 1)–\(min(len, page * 16 + 16)) / \(len)")
                    .font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1)
                Spacer()
                PillButton(title: "◀", accent: accent) { state.fxRollScroll(forward: false) }
                PillButton(title: "▶", accent: accent) { state.fxRollScroll(forward: true) }
            }
            .frame(height: headerH)
            GeometryReader { geo in
                grid(rows, page: page, len: len, size: geo.size)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func grid(_ rows: [Int], page: Int, len: Int, size: CGSize) -> some View {
        let cellW = (size.width - labelW) / 16
        let cellH = size.height / CGFloat(max(8, rows.count))
        let first = page * 16
        let masks: [Int] = (0..<16).map { first + $0 < len ? state.fxMask(step: first + $0) : 0 }
        let fs = Int(sc_get_fx_step(state.core))
        let head = state.isPlaying && live.playingPattern == state.pattern && fs >= first ? fs - first : -1

        return Canvas { ctx, _ in
            for (r, fx) in rows.enumerated() {
                let y = CGFloat(r) * cellH
                let keyRect = CGRect(x: 0, y: y, width: labelW - 2, height: cellH - 1)
                ctx.fill(Path(keyRect), with: .color(Theme.raised))
                ctx.draw(Text(fxNames[fx]).font(Theme.mono(9)).foregroundColor(Theme.text),
                         at: CGPoint(x: 4, y: y + cellH / 2), anchor: .leading)
                for c in 0..<16 {
                    let step = first + c
                    let rect = CGRect(x: labelW + CGFloat(c) * cellW, y: y, width: cellW - 1, height: cellH - 1)
                    ctx.fill(Path(rect), with: .color(step >= len ? Theme.background : Theme.surface))
                    if c % 4 == 0 && step < len {
                        ctx.fill(Path(CGRect(x: rect.minX, y: y, width: 1, height: cellH - 1)),
                                 with: .color(Theme.lineStrong))
                    }
                }
                // fx posés : les pas voisins se rejoignent en une barre
                var c = 0
                while c < 16 {
                    guard (masks[c] >> fx) & 1 == 1 else { c += 1; continue }
                    var e = c
                    while e + 1 < 16 && (masks[e + 1] >> fx) & 1 == 1 { e += 1 }
                    let rect = CGRect(x: labelW + CGFloat(c) * cellW + 1, y: y + 2,
                                      width: CGFloat(e - c + 1) * cellW - 3, height: cellH - 5)
                    ctx.fill(Path(rect), with: .color(accent))
                    c = e + 1
                }
            }
            if head >= 0 && head < 16 {
                let x = labelW + CGFloat(head) * cellW
                ctx.fill(Path(CGRect(x: x, y: 0, width: cellW - 1, height: CGFloat(rows.count) * cellH)),
                         with: .color(Theme.text.opacity(0.12)))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard !rows.isEmpty, g.location.x >= labelW || paint != nil else { return }
                let c = min(15, max(0, Int((g.location.x - labelW) / cellW)))
                let step = first + c
                if paint == nil {
                    guard g.startLocation.x >= labelW else { return }
                    let r = Int(g.startLocation.y / cellH)
                    guard r >= 0 && r < rows.count, step < len else { return }
                    paint = Paint(row: r, on: (masks[c] >> rows[r]) & 1 == 0, done: [])
                }
                guard var p = paint, step < len, !p.done.contains(step) else { return }
                p.done.insert(step)
                paint = p
                state.setFxCell(step: step, fx: rows[p.row], on: p.on)
            }
            .onEnded { _ in paint = nil })
    }
}
