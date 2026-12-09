import Foundation

/// « mascot » : la mascotte au centre, en gros points (chaque pixel = 3 × 3 points), avec exactement
/// ses pas habituels (même moteur que la barre du haut : tempo, hakken, sommeil, réactions aux fx).
/// Autour, des glitchs informatiques en pointillé : kick = blocs de mémoire corrompus (motifs,
/// dumps hexa) qui éclatent et une ligne du corps qui se décale ; clap = bandes de l'écran arrachées
/// et recopiées de côté ; hats = pixels morts ; basse = coulures sous ses pieds ; drop = clones
/// corrompus et fenêtres « ERR » à barre de chargement qui ne finit jamais.
/// Ce que la mascotte lit du séquenceur à chaque image (en direct : le moteur ; en export : les repères).
struct MascotInput {
    var step = -1
    var playing = false
    var fx = 0
}

final class VisMascotScene: VisScene {
    private struct Block { var x, y: Int; var w, h: Int; var life: Double; var kind: Int; var seed: Double }
    private struct Tear { var y, h, dx: Int; var life: Double }
    private struct Win { var x, y, w, h: Int; var life, p: Double; var code: [Character] }
    private struct Dead { var x, y: Int; var life: Double }
    private struct Clone { var x, y: Double; var s: Int; var lag: Int; var life: Double }
    private struct RowTear { var y, n, dx: Int; var life: Double }

    /// Chiffres 3 × 5 pour les dumps et les codes d'erreur.
    private static let glyphs: [Character: String] = [
        "0": "111101101101111", "1": "010110010010111", "2": "111001111100111", "3": "111001111001111",
        "4": "101101111001001", "5": "111100111001111", "6": "111100111101111", "7": "111001010010010",
        "8": "111101111101111", "9": "111101111001111", "A": "111101111101101", "B": "110101110101110",
        "C": "111100100100111", "D": "110101101101110", "E": "111100111100111", "F": "111100111100100",
        "R": "110101110101101",
    ]
    private static let hex: [Character] = Array("0123456789ABCDEF")

    var tempo: Double = 120
    private let input: () -> MascotInput
    private let engine = DancerEngine()
    private let cols = DancerEngine.cols, rows = DancerEngine.rows
    private var grid: [UInt8]
    private var history: [[UInt8]] = []      // images passées (clones en retard)
    private var lastFrame = -1.0

    private let cell: Double
    private let gw: Int, gh: Int
    private var buf: [Double]
    private var rowCopy: [Double]
    private var rng = VisRNG()

    private var blocks: [Block] = [], tears: [Tear] = [], wins: [Win] = [], dead: [Dead] = [], clones: [Clone] = []
    private var rowTear: RowTear?
    private var energy = 0.0, emax = 0.4, shake = 0.0

    init(w: Int, h: Int, input: @escaping () -> MascotInput) {
        self.input = input
        cell = 6 * Double(w) / 780
        gw = Int((Double(w) / cell).rounded(.up))
        gh = Int((Double(h) / cell).rounded(.up))
        buf = [Double](repeating: 0, count: gw * gh)
        rowCopy = [Double](repeating: 0, count: gw)
        grid = [UInt8](repeating: 0, count: DancerEngine.cols * DancerEngine.rows)
    }

    @inline(__always) private func set(_ x: Int, _ y: Int, _ v: Double) {
        if x < 0 || y < 0 || x >= gw || y >= gh { return }
        let i = y * gw + x
        if v > buf[i] { buf[i] = v }
    }

    private func hash(_ n: Double) -> Double {
        let s = sin(n * 127.1) * 43758.5453
        return s - s.rounded(.down)
    }

    private func glyph(_ ch: Character, _ x: Int, _ y: Int, _ v: Double) {
        guard let d = VisMascotScene.glyphs[ch] else { return }
        for (i, c) in d.enumerated() where c == "1" { set(x + i % 3, y + i / 3, v) }
    }

    /// Dessine une image de la mascotte : chaque pixel = s × s points. checker = pointillé (clones).
    private func blit(_ g: [UInt8], _ ox: Int, _ oy: Int, _ s: Int, _ v: Double, checker: Bool = false,
                      rowShift: ((Int) -> Int)? = nil, rowDrop: ((Int) -> Bool)? = nil) {
        for y in 0..<rows {
            if let rd = rowDrop, rd(y) { continue }
            let dx = rowShift?(y) ?? 0
            for x in 0..<cols where g[y * cols + x] != 0 {
                for a in 0..<s {
                    for b in 0..<s {
                        let X = ox + (x + dx) * s + b, Y = oy + y * s + a
                        if !checker || (X + Y) & 1 == 0 { set(X, Y, v) }
                    }
                }
            }
        }
    }

    func draw(_ F: VisFrame, _ R: VisRaster, _ tint: VisColor) {
        let dt = F.dt, t = F.t
        energy += (F.level - energy) * (1 - exp(-dt / 1.2))
        emax = max(energy, 0.15, emax * exp(-dt / 40))
        let ratio = energy / emax
        let drop = ratio > 0.82 && energy > 0.08

        // la mascotte avance à 12 images/s, comme dans la barre du haut
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000 + t)   // horloge de l'image (export : temps du morceau)
        if t - lastFrame >= 1.0 / 12 || lastFrame < 0 {
            lastFrame = t
            let inp = input()
            grid = engine.frame(at: now, step: inp.step, tempo: tempo, playing: inp.playing, fx: inp.fx)
            history.append(grid)
            if history.count > 8 { history.removeFirst() }
        }
        let S = 3, mw = cols * S, mh = rows * S
        let ox = (gw - mw) / 2, oy = (gh - mh) / 2 - 4
        let gwd = Double(gw), ghd = Double(gh)

        // événements
        if F.hitKick {
            shake = 1
            for _ in 0..<(drop ? 12 : 6) {
                let a = rng.next() * 6.283, r = 40 + rng.next() * 60
                blocks.append(Block(x: Int(gwd / 2 + cos(a) * r * 0.8), y: Int(ghd / 2 + sin(a) * r),
                                    w: 6 + Int(rng.next() * 26), h: 3 + Int(rng.next() * 14), life: 1,
                                    kind: Int(rng.next() * 3), seed: rng.next() * 99))
            }
            rowTear = RowTear(y: Int(rng.next() * Double(rows)), n: 2 + Int(rng.next() * 5),
                              dx: (rng.next() < 0.5 ? -1 : 1) * (1 + Int(rng.next() * 3)), life: 1)
            if drop && rng.next() < 0.6 {
                clones.append(Clone(x: (rng.next() < 0.5 ? -1 : 1) * (20 + rng.next() * 26), y: (rng.next() - 0.5) * 120,
                                    s: rng.next() < 0.5 ? 1 : 2, lag: 1 + Int(rng.next() * 5), life: 1))
            }
        }
        if F.hitSnare {
            for _ in 0..<(1 + Int(rng.next() * (drop ? 3 : 2))) {
                let y = rng.next() < 0.7 ? oy + Int(rng.next() * Double(mh)) : Int(rng.next() * ghd)
                tears.append(Tear(y: y, h: 3 + Int(rng.next() * 18), dx: Int((rng.next() - 0.5) * gwd * 0.8), life: 1))
            }
            if drop && rng.next() < 0.5 {
                let code: [Character] = ["E", "R", "R", VisMascotScene.hex[Int(rng.next() * 10)], VisMascotScene.hex[Int(rng.next() * 10)]]
                wins.append(Win(x: 6 + Int(rng.next() * max(1, gwd - 50)), y: 10 + Int(rng.next() * max(1, ghd - 40)),
                                w: 34 + Int(rng.next() * 14), h: 16 + Int(rng.next() * 8), life: 1, p: 0, code: code))
            }
        }
        if F.hitHat {
            for _ in 0..<(drop ? 40 : 18) {
                dead.append(Dead(x: Int(rng.next() * gwd), y: Int(rng.next() * ghd), life: 0.5 + rng.next() * 0.5))
            }
        }

        for i in 0..<buf.count { buf[i] = 0 }
        // fond : neige statique clairsemée
        for _ in 0..<Int(60 + 120 * F.high) { set(Int(rng.next() * gwd), Int(rng.next() * ghd), 0.18 + rng.next() * 0.2) }

        // coulures de la basse : colonnes qui tombent sous les pieds (tri de pixels)
        let drip = F.low * (drop ? 1 : 0.6)
        if drip > 0.05 {
            let beatSeed = (t * tempo / 60 * 2).rounded(.down)
            for x in 0..<cols {
                var yb = -1
                for y in stride(from: rows - 1, through: 0, by: -1) where grid[y * cols + x] != 0 { yb = y; break }
                if yb < 0 { continue }
                let len = Int(drip * (8 + 30 * hash(Double(x) * 7.1 + beatSeed)))
                if len < 1 { continue }
                for a in 0..<S {
                    for k in 0..<len where (k + a) & 1 == 0 {
                        set(ox + x * S + a, oy + (yb + 1) * S + k, 0.55 * (1 - Double(k) / Double(len)))
                    }
                }
            }
        }

        // clones corrompus (pointillé), un peu en retard sur la danse
        for i in clones.indices {
            clones[i].life -= dt * 0.5
            let c = clones[i]
            let g = history[max(0, history.count - 1 - c.lag)]
            let cw = cols * c.s, ch = rows * c.s
            let cx = Int(gwd / 2 + c.x) - cw / 2, cy = Int(ghd / 2 + c.y) - ch / 2
            let flick = (t * 8).rounded(.down)
            blit(g, cx, cy, c.s, 0.55 * min(1, c.life * 3), checker: true,
                 rowDrop: { y in self.hash(Double(y) * 3.3 + flick) < 0.15 })
        }
        clones.removeAll { $0.life <= 0 }

        // blocs de mémoire corrompus : damier, bruit, ou dump hexa qui défile
        for i in blocks.indices {
            blocks[i].life -= dt * 1.6
            let b = blocks[i], v = 0.75 * b.life
            if b.kind == 2 {
                let tick = (t * 10).rounded(.down)
                var y = 0
                while y + 5 <= b.h + 4 {
                    var x = 0
                    while x + 3 <= b.w {
                        let hx = Int(hash(b.seed + Double(x * 3 + y * 11) + tick) * 16)
                        glyph(VisMascotScene.hex[max(0, min(15, hx))], b.x + x, b.y + y, v)
                        x += 4
                    }
                    y += 7
                }
                continue
            }
            for y in 0..<b.h {
                for x in 0..<b.w {
                    let on = b.kind == 1 ? hash(b.seed + Double(x) * 1.3 + Double(y) * 7.7) > 0.45
                        : ((x + y) & 1 == 0 || y == 0 || y == b.h - 1)
                    if on { set(b.x + x, b.y + y, v) }
                }
            }
        }
        blocks.removeAll { $0.life <= 0 }

        // fenêtres d'erreur : cadre pointillé, barre de titre, code, barre de chargement bloquée
        for i in wins.indices {
            wins[i].life -= dt * 0.7
            wins[i].p = min(0.93, wins[i].p + dt * 0.9)
            let w = wins[i], v = 0.7 * min(1, w.life * 2)
            for x in 0..<w.w {
                if x & 1 == 0 { set(w.x + x, w.y, v); set(w.x + x, w.y + w.h, v) }
                set(w.x + x, w.y + 2, v * 0.6)
            }
            var y = 0
            while y <= w.h { set(w.x, w.y + y, v); set(w.x + w.w, w.y + y, v); y += 2 }
            for (k, ch) in w.code.enumerated() { glyph(ch, w.x + 3 + k * 4, w.y + 5, v) }
            for x in 0..<Int(Double(w.w - 6) * w.p) { set(w.x + 3 + x, w.y + w.h - 4, v); set(w.x + 3 + x, w.y + w.h - 3, v) }
        }
        wins.removeAll { $0.life <= 0 }

        // pixels morts des hats
        for i in dead.indices {
            dead[i].life -= dt * 3
            set(dead[i].x, dead[i].y, 0.9 * dead[i].life)
        }
        dead.removeAll { $0.life <= 0 }

        // la mascotte, pleine, avec une ligne déchirée au kick et un petit sursaut
        shake *= exp(-dt * 12)
        if var rt = rowTear {
            rt.life -= dt * 5
            rowTear = rt.life > 0 ? rt : nil
        }
        let jx = Int(((rng.next() - 0.5) * 4 * shake).rounded())
        let rt = rowTear
        blit(grid, ox + jx, oy, S, 1, rowShift: { y in
            if let r = rt, y >= r.y && y < r.y + r.n { return r.dx }
            return 0
        })

        // bandes arrachées (clap) : une tranche de l'écran recopiée de côté, en pointillé
        for i in tears.indices {
            tears[i].life -= dt * 4
            let tr = tears[i]
            let y1 = min(gh, tr.y + tr.h)
            if tr.y >= y1 || tr.y < 0 { continue }
            for y in tr.y..<y1 {
                for x in 0..<gw { rowCopy[x] = buf[y * gw + x] }
                for x in 0..<gw {
                    let sx = x - tr.dx
                    if sx < 0 || sx >= gw { continue }
                    let v = rowCopy[sx] * 0.8
                    if v > 0 && (x + y) & 1 == 0 {
                        let i2 = y * gw + x
                        if v > buf[i2] { buf[i2] = v }
                    }
                }
                if y == tr.y || y == tr.y + tr.h - 1 {
                    var x = 0
                    while x < gw { set(x, y, 0.35 * tr.life); x += 3 }
                }
            }
        }
        tears.removeAll { $0.life <= 0 }

        // rendu : points carrés, 5 niveaux de l'accent
        R.clear()
        let ds = max(2, Int((cell * 0.62).rounded()))
        var lv: [(UInt8, UInt8, UInt8)] = []
        for k in 1...5 {
            let f = Double(k) / 5
            lv.append((UInt8(max(0, min(255, tint.r * f))), UInt8(max(0, min(255, tint.g * f))), UInt8(max(0, min(255, tint.b * f)))))
        }
        for gy in 0..<gh {
            let py = Int(Double(gy) * cell)
            for gx in 0..<gw {
                let v = buf[gy * gw + gx]
                if v <= 0.02 { continue }
                let q = max(0, min(4, Int((v * 5).rounded()) - 1))
                let c = lv[q]
                R.square(Int(Double(gx) * cell), py, ds, c.0, c.1, c.2)
            }
        }
    }
}
