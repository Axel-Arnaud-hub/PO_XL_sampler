import SwiftUI

/// Mascotte de la barre du haut : un danseur en pixels 1-bit (écran façon PO), casque
/// sur les oreilles et pantalon large. Un squelette 2D (12 os) est animé par poses clés
/// calées sur le tempo, puis tramé sur une grille de 30 × 36 pixels à 12 images/s.
/// Il change de pas toutes les 2 mesures, place parfois un pas spécial (headbang, robot,
/// saut), passe au hakken au-dessus de 160 BPM et respire au repos. Un tap = pas spécial.
struct DancerView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    @State private var engine = DancerEngine()

    static let hakkenTempo: Double = 160

    var body: some View {
        let accent = state.accent.color
        TimelineView(.animation(minimumInterval: 1.0 / 12)) { ctx in
            Canvas { gc, size in
                let grid = engine.frame(at: ctx.date, step: live.currentStep,
                                        tempo: Double(state.project.tempo), playing: state.isPlaying)
                let cols = DancerEngine.cols, rows = DancerEngine.rows
                let px = min(size.width / CGFloat(cols), size.height / CGFloat(rows))
                let ox = (size.width - px * CGFloat(cols)) / 2
                let oy = (size.height - px * CGFloat(rows)) / 2
                var lit = Path(), unlit = Path()
                for y in 0..<rows {
                    for x in 0..<cols {
                        // +0.02 pour ne pas laisser de joints entre les pixels
                        let r = CGRect(x: ox + CGFloat(x) * px, y: oy + CGFloat(y) * px, width: px + 0.02, height: px + 0.02)
                        if grid[y * cols + x] != 0 { lit.addRect(r) } else { unlit.addRect(r) }
                    }
                }
                gc.fill(unlit, with: .color(accent.opacity(0.07)))
                gc.fill(lit, with: .color(accent))
            }
        }
        .frame(width: 38, height: 44)
        .contentShape(Rectangle())
        .onTapGesture { engine.force = true }
        .accessibilityHidden(true)
    }
}

/// Moteur de danse (même logique que la planche « C · Pixel baggy » du canevas DA).
final class DancerEngine {
    static let cols = 30, rows = 36
    private static let scale = 0.27, thick = 0.6

    enum Name: CaseIterable { case groove, shuffle, rave, headbang, robot, jump, hakken, hakkenSide, idle }
    enum Ease { case smooth, snap, step }
    struct Move { let beats: Double; let ease: Ease; let keys: [[Double]] }
    // ordre des valeurs d'une pose : t h n aL eL aR eR lL kL lR kR x j [s]
    // (s = 1 : vue de profil ; absent = 0, de face)
    // (angles en degrés depuis la verticale basse, positif = vers la droite ; n = hochement, j = saut)
    private static let moves: [Name: Move] = [
        .groove: Move(beats: 2, ease: .smooth, keys: [
            [-4, -10, 1, -35, -60, 30, 70, -20, 26, 16, -20, -4, 0],
            [2, 4, 0, -15, -30, 15, 40, -6, 4, 6, -4, 0, 3],
            [4, 10, 1, -30, -70, 35, 60, -16, 20, 20, -26, 4, 0],
            [-2, -4, 0, -15, -40, 15, 30, -6, 4, 6, -4, 0, 3],
        ]),
        .shuffle: Move(beats: 2, ease: .smooth, keys: [
            [6, 8, 0, -45, -90, 40, 80, -4, 0, 55, -70, -3, 0],
            [0, 0, 0, -30, -60, 30, 60, -12, 12, 12, -12, 0, 2],
            [-6, -8, 0, -40, -80, 45, 90, -55, 70, 4, 0, 3, 0],
            [0, 0, 0, -30, -60, 30, 60, -12, 12, 12, -12, 0, 2],
        ]),
        .rave: Move(beats: 2, ease: .smooth, keys: [
            [0, -12, 0, -160, -10, 160, 10, -16, 20, 16, -20, 0, 0],
            [0, 6, 0, -125, -40, 125, 40, -6, 4, 6, -4, 0, 4],
            [5, -12, 0, -170, 0, 110, 60, -16, 20, 16, -20, 3, 0],
            [-5, 6, 0, -110, -60, 170, 0, -6, 4, 6, -4, -3, 4],
        ]),
        .headbang: Move(beats: 1, ease: .snap, keys: [
            [0, 0, 7, -25, -100, 25, 100, -20, 26, 20, -26, 0, 0],
            [0, 0, -2, -20, -60, 20, 60, -8, 6, 8, -6, 0, 1],
        ]),
        .robot: Move(beats: 2, ease: .step, keys: [
            [0, 0, 0, -90, 90, 10, 0, -8, 0, 8, 0, 0, 0],
            [0, 20, 0, -90, 180, 90, -90, -8, 0, 8, 0, 0, 0],
            [0, -20, 0, -10, 0, 90, -180, -8, 0, 8, 0, 0, 0],
            [0, 0, 0, -90, -90, 90, 90, -8, 0, 8, 0, 0, 0],
        ]),
        .jump: Move(beats: 2, ease: .smooth, keys: [
            [0, 0, 3, -25, -20, 25, 20, -34, 60, 34, -60, 0, 0],
            [0, -10, 0, -165, 0, 165, 0, -10, 0, 10, 0, 0, 26],
            [0, 8, 0, -120, -20, 120, 20, -50, 90, 50, -90, 0, 22],
            [0, 0, 3, -40, -30, 40, 30, -30, 50, 30, -50, 0, 0],
        ]),
        .hakken: Move(beats: 1, ease: .smooth, keys: [
            [-5, -6, 0, -55, -105, 30, 95, -4, 0, 62, -40, -2, 2],
            [0, 4, 0, -30, -80, 30, 80, -8, 10, 8, -10, 0, 7],
            [5, 6, 0, -30, -95, 55, 105, -62, 40, 4, 0, 2, 2],
            [0, -4, 0, -30, -80, 30, 80, -8, 10, 8, -10, 0, 7],
        ]),
        .hakkenSide: Move(beats: 1, ease: .smooth, keys: [
            [8, 4, 0, 30, 125, -40, 95, -10, 14, 58, -8, 0, 3, 1],
            [5, -4, 0, 0, 110, 0, 110, -2, 16, 6, 16, 0, 8, 1],
            [8, 4, 0, -40, 95, 30, 125, 58, -8, -10, 14, 0, 3, 1],
            [5, -4, 0, 0, 110, 0, 110, 6, 16, -2, 16, 0, 8, 1],
        ]),
        .idle: Move(beats: 4, ease: .smooth, keys: [
            [0, -3, 0, -12, -10, 12, 10, -6, 0, 6, 0, 0, 0],
            [0, 2, 0.6, -14, -10, 14, 10, -6, 0, 6, 0, 0, 0],
        ]),
    ]
    private static let normal: [Name] = [.groove, .shuffle, .rave, .groove]
    private static let specials: [Name] = [.headbang, .robot, .jump]

    var force = false
    private var move: Name = .idle
    private var from: [Double]?
    private var fromAt = 0.0
    private var nextAt = 0.0
    private var specialIndex = 0
    private var beat = 0.0
    private var lastDate: Date?
    private var lastStep = -1

    // MARK: horloge

    /// Avance l'horloge interne (continue, pour que les pas restent fluides) et la recale
    /// en douceur sur le pas du séquenceur.
    func frame(at date: Date, step: Int, tempo: Double, playing: Bool) -> [UInt8] {
        let dt = min(0.1, max(0, date.timeIntervalSince(lastDate ?? date)))
        lastDate = date
        let bpm = playing ? tempo : 70
        beat += dt * bpm / 60
        if playing, step >= 0, step != lastStep {
            let target = Double(step % 16) / 4
            var diff = target - beat.truncatingRemainder(dividingBy: 4)
            if diff > 2 { diff -= 4 } else if diff < -2 { diff += 4 }
            beat += abs(diff) < 0.5 ? diff * 0.5 : diff
        }
        lastStep = playing ? step : -1
        let pose = choreo(bpm: tempo, playing: playing)
        return rasterize(solve(pose))
    }

    // MARK: chorégraphie

    private static func ease(_ e: Ease, _ u: Double) -> Double {
        switch e {
        case .step: return 0
        case .snap: return u < 0.35 ? 1 - pow(1 - u / 0.35, 3) : 1
        case .smooth: return 0.5 - 0.5 * cos(.pi * u)
        }
    }

    private static func lerp(_ a: [Double], _ b: [Double], _ u: Double) -> [Double] {
        zip(a, b).map { $0 + ($1 - $0) * u }
    }

    private static func pose(_ name: Name, _ beat: Double) -> [Double] {
        let m = moves[name]!, n = m.keys.count
        let b = beat.truncatingRemainder(dividingBy: m.beats)
        let p = (b < 0 ? b + m.beats : b) / m.beats * Double(n)
        let i = min(n - 1, Int(p))
        return lerp(full(m.keys[i]), full(m.keys[(i + 1) % n]), ease(m.ease, p - Double(i)))
    }

    private static func full(_ k: [Double]) -> [Double] {
        k.count < 14 ? k + [Double](repeating: 0, count: 14 - k.count) : k
    }

    private func choreo(bpm: Double, playing: Bool) -> [Double] {
        var want = move
        if !playing {
            want = .idle
        } else if bpm >= DancerView.hakkenTempo {
            want = move == .jump && beat < nextAt ? .jump : .hakkenSide
            if force { force = false; want = .jump; nextAt = (beat / 2).rounded(.up) * 2 + 2 }
        } else if force {
            force = false
            want = Self.specials[specialIndex % Self.specials.count]
            specialIndex += 1
            nextAt = (beat / 4).rounded(.up) * 4 + 4
        } else if move == .idle || move == .hakkenSide || beat >= nextAt {
            if move == .idle || move == .hakkenSide {
                want = .groove
            } else if Double.random(in: 0..<1) < 0.2 {
                want = Self.specials.randomElement()!
            } else {
                want = Self.normal.randomElement()!
            }
            nextAt = (beat / 8).rounded(.down) * 8 + 8
        }
        if want != move {
            from = Self.pose(move, beat)
            fromAt = beat
            move = want
        }
        var p = Self.pose(move, beat)
        if let f = from {
            let u = (beat - fromAt) / 0.35
            if u >= 1 || u < 0 { from = nil } else { p = Self.lerp(f, p, Self.ease(.smooth, u)) }
        }
        return p
    }

    // MARK: squelette

    private struct Skeleton {
        var head = CGPoint.zero, chest = CGPoint.zero, neck = CGPoint.zero, hip = CGPoint.zero
        var shL = CGPoint.zero, shR = CGPoint.zero, elL = CGPoint.zero, elR = CGPoint.zero
        var haL = CGPoint.zero, haR = CGPoint.zero
        var hipL = CGPoint.zero, hipR = CGPoint.zero, kneeL = CGPoint.zero, kneeR = CGPoint.zero
        var footL = CGPoint.zero, footR = CGPoint.zero
        var tilt = 0.0
        var side = false
    }

    private func solve(_ P: [Double]) -> Skeleton {
        let (t, h, n, aL, eL, aR, eR, lL, kL, lR, kR, x, j) =
            (P[0], P[1], P[2], P[3], P[4], P[5], P[6], P[7], P[8], P[9], P[10], P[11], P[12])
        let r = Double.pi / 180
        func dn(_ o: CGPoint, _ a: Double, _ L: Double) -> CGPoint {
            CGPoint(x: o.x + L * sin(a * r), y: o.y + L * cos(a * r))
        }
        func up(_ o: CGPoint, _ a: Double, _ L: Double) -> CGPoint {
            CGPoint(x: o.x + L * sin(a * r), y: o.y - L * cos(a * r))
        }
        // os : tronc 32, cou 5, tête 11, bras 19 + 17, jambes 22 + 22
        // de profil (s = 1) : hanches et épaules se resserrent sur l'axe du corps
        let sw = 1 - P[13]
        let hipL0 = CGPoint(x: -5 * sw, y: 0), hipR0 = CGPoint(x: 5 * sw, y: 0)
        let sh = 10 * sw + 1.5 * (1 - sw)
        let kneeL = dn(hipL0, lL, 22), footL = dn(kneeL, lL + kL, 22)
        let kneeR = dn(hipR0, lR, 22), footR = dn(kneeR, lR + kR, 22)
        let oy = -max(footL.y, footR.y) - j, ox = x
        func T(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + ox, y: p.y + oy) }
        var s = Skeleton()
        s.hip = T(.zero)
        s.chest = up(s.hip, t, 32)
        s.neck = up(s.chest, t + h * 0.3, 5 - n * 0.4)
        s.head = up(s.neck, t + h, 12 - n * 0.6)
        let perp = t * r
        s.shL = CGPoint(x: s.chest.x - sh * cos(perp), y: s.chest.y - sh * sin(perp) + 3)
        s.shR = CGPoint(x: s.chest.x + sh * cos(perp), y: s.chest.y + sh * sin(perp) + 3)
        s.elL = dn(s.shL, aL, 19); s.haL = dn(s.elL, aL + eL, 17)
        s.elR = dn(s.shR, aR, 19); s.haR = dn(s.elR, aR + eR, 17)
        s.hipL = T(hipL0); s.hipR = T(hipR0)
        s.kneeL = T(kneeL); s.kneeR = T(kneeR)
        s.footL = T(footL); s.footR = T(footR)
        s.tilt = t + h
        s.side = P[13] > 0.5
        return s
    }

    // MARK: trame 1-bit

    private static let headSprite = ["..#####..", ".#.....#.", "#.#####.#", "###.#.###", "#.#####.#", "..#####..", "...###..."]
    private static let headSide = ["..#####..", ".#.....#.", "#.##.###.", "#.##.#.##", "#.##.####", ".#.#####.", "..#####.."]

    private func rasterize(_ S: Skeleton) -> [UInt8] {
        let cols = Self.cols, rows = Self.rows, sc = Self.scale
        var g = [UInt8](repeating: 0, count: cols * rows)
        let cx = Double(cols) / 2, base = Double(rows) - 1.5
        func P(_ p: CGPoint, dx: Double = 0) -> (Double, Double) { (cx + p.x * sc + dx, base + p.y * sc) }
        func dot(_ x: Double, _ y: Double, _ rad: Double) {
            let y0 = max(0, Int((y - rad).rounded(.down))), y1 = min(rows - 1, Int((y + rad).rounded(.up)))
            let x0 = max(0, Int((x - rad).rounded(.down))), x1 = min(cols - 1, Int((x + rad).rounded(.up)))
            guard y0 <= y1, x0 <= x1 else { return }
            for yy in y0...y1 {
                for xx in x0...x1 {
                    let dx = Double(xx) + 0.5 - x, dy = Double(yy) + 0.5 - y
                    if dx * dx + dy * dy <= rad * rad { g[yy * cols + xx] = 1 }
                }
            }
        }
        func capsule(_ a: (Double, Double), _ b: (Double, Double), _ r1: Double, _ r2: Double) {
            let n = Int((hypot(b.0 - a.0, b.1 - a.1) * 2).rounded(.up)) + 1
            for i in 0...n {
                let u = Double(i) / Double(n)
                dot(a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u, r1 + (r2 - r1) * u)
            }
        }
        // pantalon large : jambes épaisses qui s'évasent jusqu'à la cheville
        let off = S.side ? 0.0 : 1.1
        for (hip, knee, foot, d) in [(S.hipL, S.kneeL, S.footL, -off), (S.hipR, S.kneeR, S.footR, off)] {
            capsule(P(hip, dx: d), P(knee, dx: d), 1.3, 1.6)
            capsule(P(knee, dx: d), P(foot, dx: d), 1.6, 2.3)
        }
        capsule(P(S.hipL), P(S.hipR), 1.5, 1.5)
        // tronc, épaules, bras
        let th = Self.thick
        for (a, b) in [(S.hip, S.chest), (S.chest, S.neck), (S.shL, S.shR),
                       (S.shL, S.elL), (S.elL, S.haL), (S.shR, S.elR), (S.elR, S.haR)] {
            capsule(P(a), P(b), th, th)
        }
        // tête : sprite fixe (casque + yeux), décalée selon l'inclinaison
        let hp = P(S.head)
        let hx = Int((hp.0 - 4.5 + S.tilt * 0.04).rounded()), hy = Int((hp.1 - 3.5).rounded())
        for (yy, row) in (S.side ? Self.headSide : Self.headSprite).enumerated() {
            for (xx, ch) in row.enumerated() {
                let X = hx + xx, Y = hy + yy
                guard X >= 0, X < cols, Y >= 0, Y < rows else { continue }
                g[Y * cols + X] = ch == "#" ? 1 : 0
            }
        }
        return g
    }
}
