import SwiftUI

/// Mascotte de la barre du haut : un danseur en pixels 1-bit (écran façon PO), casque
/// sur les oreilles et pantalon large. Un squelette 2D (12 os) est animé par poses clés
/// calées sur le tempo, puis tramé sur une grille de 30 × 36 pixels à 12 images/s.
/// Il change de pas toutes les 2 mesures, place parfois un pas spécial (headbang, robot,
/// saut), passe au hakken au-dessus de 160 BPM, s'endort sous 80 BPM et respire au repos.
/// Il réagit aussi aux fx en cours (voir « réactions aux fx » plus bas).
/// Un tap = pas spécial. Appui long = visualiseur plein écran.
struct DancerView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var live: LiveState

    @State private var engine = DancerEngine()

    static let hakkenTempo: Double = 160
    static let sleepTempo: Double = 80

    var body: some View {
        let accent = state.accent.color
        TimelineView(.animation(minimumInterval: 1.0 / 12)) { ctx in
            Canvas { gc, size in
                let grid = engine.frame(at: ctx.date, step: live.currentStep,
                                        tempo: Double(state.project.tempo), playing: state.isPlaying,
                                        fx: Int(sc_get_active_fx(state.core)))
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
        .onLongPressGesture(minimumDuration: 0.5) { state.showVisualizer = true }
        .accessibilityHidden(true)
    }
}

/// Moteur de danse (même logique que la planche « C · Pixel baggy » du canevas DA).
final class DancerEngine {
    static let cols = 30, rows = 36
    private static let scale = 0.27, thick = 0.6

    enum Name: CaseIterable { case groove, shuffle, rave, headbang, robot, jump, hakken, hakkenSide, idle, sleep }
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
        // assis en tailleur, tête tombée sur l'épaule : il respire lentement
        .sleep: Move(beats: 4, ease: .smooth, keys: [
            [4, 30, 6, -28, -8, 26, 8, -72, 150, 72, -150, 0, 0],
            [6, 34, 7.5, -26, -10, 24, 10, -72, 150, 72, -150, 0, 0],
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
    func frame(at date: Date, step: Int, tempo: Double, playing: Bool, fx: Int = 0) -> [UInt8] {
        let dt = min(0.1, max(0, date.timeIntervalSince(lastDate ?? date)))
        lastDate = date
        let asleep = tempo < DancerView.sleepTempo
        let bpm = asleep ? 30 : (playing ? tempo : 70)
        beat += dt * bpm / 60
        if playing, !asleep, step >= 0, step != lastStep {
            let target = Double(step % 16) / 4
            var diff = target - beat.truncatingRemainder(dividingBy: 4)
            if diff > 2 { diff -= 4 } else if diff < -2 { diff += 4 }
            beat += abs(diff) < 0.5 ? diff * 0.5 : diff
        }
        lastStep = playing ? step : -1
        trackFx(fx)
        let q = Int(date.timeIntervalSinceReferenceDate * 12)
        var pose = choreo(bpm: tempo, playing: playing)
        let reaction = order.last.flatMap { Self.reaction($0) }
        var deco = Deco()
        if let r = reaction { pose = react(r, start: fxStart[order.last!] ?? beat, q: q, deco: &deco) }
        var sk = solve(pose)
        sk.sleep = move == .sleep && reaction == nil
        sk.robot = reaction == .robot
        sk.zPhase = beat
        let raster = rasterize(sk)
        var g = raster.0
        decorate(&g, deco, hx: raster.1, hy: raster.2, q: q)
        if let r = reaction { postReact(&g, r, start: fxStart[order.last!] ?? beat, q: q) }
        layers(&g, fx: fx)
        history.append(g)
        if history.count > 6 { history.removeFirst() }
        return g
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
        if bpm < DancerView.sleepTempo {
            want = .sleep
            force = false
        } else if !playing {
            want = .idle
        } else if bpm >= DancerView.hakkenTempo {
            want = move == .jump && beat < nextAt ? .jump : .hakkenSide
            if force { force = false; want = .jump; nextAt = (beat / 2).rounded(.up) * 2 + 2 }
        } else if force {
            force = false
            want = Self.specials[specialIndex % Self.specials.count]
            specialIndex += 1
            nextAt = (beat / 4).rounded(.up) * 4 + 4
        } else if move == .idle || move == .hakkenSide || move == .sleep || beat >= nextAt {
            if move == .idle || move == .hakkenSide || move == .sleep {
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
        var sleep = false
        var robot = false
        var zPhase = 0.0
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
    private static let headSleep = ["..#####..", ".#.....#.", "#.#####.#", "##..#..##", "#.#####.#", "..#####..", "...###..."]
    private static let zSprite = ["###", ".#.", "###"]
    private static let headRobot = ["..#####..", ".#.....#.", "#.#####.#", "##.#.#.##", "#.#####.#", "..#####..", "...###..."]
    private static let headSide = ["..#####..", ".#.....#.", "#.##.###.", "#.##.#.##", "#.##.####", ".#.#####.", "..#####.."]

    private func rasterize(_ S: Skeleton) -> ([UInt8], Int, Int) {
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
        let sprite = S.sleep ? Self.headSleep : (S.robot ? Self.headRobot : (S.side ? Self.headSide : Self.headSprite))
        for (yy, row) in sprite.enumerated() {
            for (xx, ch) in row.enumerated() {
                let X = hx + xx, Y = hy + yy
                guard X >= 0, X < cols, Y >= 0, Y < rows else { continue }
                g[Y * cols + X] = ch == "#" ? 1 : 0
            }
        }
        // sommeil : des z montent au-dessus de la tête, un nouveau toutes les 2 respirations
        if S.sleep {
            for k in 0..<2 {
                let u = (S.zPhase / 4 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                let zx = hx + 9 + Int((u * 4).rounded()), zy = hy - 1 - Int((u * 10).rounded())
                for (yy, row) in Self.zSprite.enumerated() {
                    for (xx, ch) in row.enumerated() where ch == "#" {
                        let X = zx + xx, Y = zy + yy
                        guard X >= 0, X < cols, Y >= 0, Y < rows else { continue }
                        g[Y * cols + X] = 1
                    }
                }
            }
        }
        return (g, hx, hy)
    }

    // MARK: réactions aux fx
    // Un seul mouvement à la fois : le dernier fx de mouvement enfoncé gagne (relâché, on revient au
    // précédent encore tenu). Unison, reverb, pump et bitcrush sont des calques qui s'ajoutent par-dessus.

    enum Reaction { case loop, glitch, bounce, crouch, reverse, underwater, nervous, rage, dj, tapeStop, robot, slow, dive
        case echo, sway, accel, bug, freeze, riser }   // delay throw, wow, roll accel, glitch, freeze, noise riser

    static func reaction(_ fx: Int) -> Reaction? {
        switch fx {
        case 0...3: return .loop
        case 8, 9, 18: return .glitch
        case 6: return .bounce
        case 7: return .crouch
        case 10: return .reverse
        case 11: return .underwater
        case 12: return .nervous
        case 13: return .rage
        case 16, 17: return .dj
        case 19: return .tapeStop
        case 20: return .robot
        case 22: return .slow
        case 23: return .dive
        case 24: return .echo
        case 25: return .sway
        case 26: return .accel
        case 27: return .bug
        case 28: return .freeze
        case 29: return .riser
        default: return nil   // 4, 5 unison · 14 reverb · 15 bitcrush · 21 pump : calques
        }
    }

    private var order: [Int] = []        // fx de mouvement tenus, du plus ancien au plus récent
    private var prevMask = 0
    private var fxStart: [Int: Double] = [:]
    private var history: [[UInt8]] = []  // dernières images (traînée de la reverb)

    private func trackFx(_ mask: Int) {
        guard mask != prevMask else { return }
        for f in 0..<fxCount {
            let on = (mask >> f) & 1 == 1, was = (prevMask >> f) & 1 == 1
            if on && !was {
                fxStart[f] = beat
                if Self.reaction(f) != nil { order.removeAll { $0 == f }; order.append(f) }
            } else if !on && was {
                order.removeAll { $0 == f }
            }
        }
        prevMask = mask
    }

    private struct Deco {
        var dx = 0, dy = 0
        var mirror = false
        var tear = -1, tearDx = 0
        var bubbles = false, sparks = false, deck = false, antenna = false
        var deckMark = 0
    }

    private static let collapsed: [Double] = [10, 35, 7, -8, 0, 6, 0, -72, 150, 72, -150, 0, 0, 0]

    private static func hash(_ n: Int) -> Double {
        let s = sin(Double(n) * 127.1) * 43758.5453
        return s - floor(s)
    }

    private func react(_ r: Reaction, start: Double, q: Int, deco d: inout Deco) -> [Double] {
        let b = beat
        var p: [Double]
        switch r {
        case .loop:
            let c = floor(b)
            p = Self.pose(.shuffle, c + (b - c).truncatingRemainder(dividingBy: 0.25))
        case .glitch:
            let k = Int(b * 8)
            p = Self.pose(.groove, floor(b * 4) / 4)
            d.dx = Int(((Self.hash(k) - 0.5) * 4).rounded())
            if Self.hash(k + 7) > 0.5 { d.tear = 8 + Int(Self.hash(k + 3) * 18); d.tearDx = 3 }
        case .bounce:
            p = Self.pose(.rave, b)
            p[12] += 14 * abs(sin(.pi * b))
        case .crouch:
            p = Self.pose(.groove, b)
            p[7] -= 38; p[8] += 76; p[9] += 38; p[10] -= 76; p[1] += 6; p[2] += 4
        case .reverse:
            p = Self.pose(.shuffle, -b)
            d.mirror = true
        case .underwater:
            p = Self.pose(.groove, b * 0.5)
            d.bubbles = true
        case .nervous:
            p = Self.pose(.headbang, b * 2)
            p[12] += 2
            p[11] += sin(b * 25).rounded()
        case .rage:
            p = Self.pose(.headbang, b)
            d.sparks = true
            d.dx = q % 2 == 0 ? 1 : -1
        case .dj:
            p = Self.pose(.groove, b)
            p[5] = 72 + 22 * sin(b * .pi * 4); p[6] = -20; p[3] = -150; p[4] = 120
            d.deck = true
            d.deckMark = Int((3 * sin(b * .pi * 4)).rounded())
        case .tapeStop:
            let u = min(1, max(0, (b - start) / 2.5))
            p = Self.lerp(Self.pose(.groove, start + 2.5 * (1 - (1 - u) * (1 - u))), Self.collapsed, u * u)
        case .robot:
            p = Self.pose(.robot, b)
            d.antenna = q % 4 < 2
        case .slow:
            p = Self.pose(.rave, b * 0.5)
        case .dive:
            let u = (b - start).truncatingRemainder(dividingBy: 2) / 2
            p = Self.pose(.rave, b)
            d.dy = Int((u * u * 40).rounded())
        case .echo:
            p = Self.throwPose(b)
        case .sway:
            p = Self.pose(.groove, b + 0.15 * sin(b * 0.9))
        case .accel:
            let c = max(0, b - start), L = 0.5 / pow(2, min(3, floor(c)))
            p = Self.pose(.headbang, start + c.truncatingRemainder(dividingBy: L))
        case .bug:
            p = Self.pose(.groove, b)
        case .freeze:
            p = Self.pose(.groove, start)
        case .riser:
            let u = min(1, max(0, b - start) / 8)
            p = Self.lerp(Self.pose(.groove, b), Self.pose(.rave, b), u)
            p[12] += (u * 5).rounded()
        }
        return p
    }

    private static func throwPose(_ b: Double) -> [Double] {
        var p = pose(.rave, b)
        p[5] = 115; p[6] = -10
        return p
    }

    private func render(_ pose: [Double]) -> [UInt8] { rasterize(solve(pose)).0 }

    /// Réactions des 6 nouveaux fx qui retravaillent l'image (maquette « Fx · nouveaux »).
    private func postReact(_ g: inout [UInt8], _ r: Reaction, start: Double, q: Int) {
        let cols = Self.cols, rows = Self.rows, b = beat
        func set(_ x: Int, _ y: Int) { if x >= 0, x < cols, y >= 0, y < rows { g[y * cols + x] = 1 } }
        func at(_ a: [UInt8], _ x: Int, _ y: Int) -> UInt8 { x >= 0 && x < cols && y >= 0 && y < rows ? a[y * cols + x] : 0 }
        switch r {
        case .echo:   // copies en pointillé lancées à gauche puis à droite (ping-pong, 3/16 de temps)
            for (k, dx) in [-7, 7, -13, 13].enumerated() {
                let e = render(Self.throwPose(b - Double(k + 1) * 0.75))
                for y in 0..<rows {
                    for x in 0..<cols {
                        let ok = k < 2 ? (x + y) % 2 == 0 : (x % 2 == 0 && y % 2 == 0)
                        if ok && at(e, x - dx, y) != 0 { g[y * cols + x] = 1 }
                    }
                }
            }
        case .sway:   // le corps ondule sur une vague lente, avec un léger tremblé
            let src = g
            for y in 0..<rows {
                let dx = Int((1.8 * sin(Double(y) * 0.28 + b * 1.6) + (q % 3 == 0 ? 0.4 : 0)).rounded())
                for x in 0..<cols { g[y * cols + x] = at(src, x - dx, y) }
            }
        case .accel:   // un point par répétition en bas
            let c = max(0, b - start), L = 0.5 / pow(2, min(3, floor(c)))
            let reps = Int(c / L) % 15
            for k in 0...reps { set(k * 2, rows - 1) }
        case .bug:   // glitch digital : sur 3 pas sur 4, une frappe franche + des rangées de bits
            let st = Int(floor(b * 4))
            func rr(_ k: Int) -> Double { Self.hash(st * 13 + k) }
            if rr(0) > 0.75 { break }
            let src = g, old = render(Self.pose(.groove, b - 0.5))
            switch Int(rr(1) * 6) {
            case 0:   // macroblocs
                for by in stride(from: 0, to: rows, by: 4) {
                    for bx in stride(from: 0, to: cols, by: 4) {
                        let h = Self.hash(st * 7 + bx * 3 + by * 11)
                        if h > 0.4 { continue }
                        let sx = h < 0.2 ? (h < 0.1 ? 2 : -2) : 0
                        for y in by..<min(rows, by + 4) { for x in bx..<min(cols, bx + 4) { g[y * cols + x] = at(old, x - sx, y) } }
                    }
                }
            case 1:   // mini-lui en 2 × 2
                for y in 0..<rows { for x in 0..<cols { g[y * cols + x] = src[((y * 2) % rows) * cols + (x * 2) % cols] } }
            case 2:   // miroir
                let right = rr(2) < 0.5
                for y in 0..<rows {
                    for x in 0..<cols {
                        let X = right ? (x < 15 ? cols - 1 - x : x) : (x < 15 ? x : cols - 1 - x)
                        g[y * cols + x] = src[y * cols + X]
                    }
                }
            case 3:   // gros pixels
                for i in g.indices { g[i] = 0 }
                for y in stride(from: 0, to: rows, by: 3) {
                    for x in stride(from: 0, to: cols, by: 3) {
                        var n = 0
                        for a in 0..<3 { for c in 0..<3 { n += Int(at(src, x + c, y + a)) } }
                        if n >= 3 { for a in 0..<2 { for c in 0..<2 { set(x + c, y + a) } } }
                    }
                }
            case 4:   // double décalé, une copie en damier, l'autre en lignes
                let d = 3 + Int(rr(3) * 3)
                for y in 0..<rows {
                    for x in 0..<cols {
                        if (x + y) % 2 == 0 && at(src, x + d, y) != 0 { g[y * cols + x] = 1 }
                        if y % 2 == 0 && at(src, x - d, y) != 0 { g[y * cols + x] = 1 }
                    }
                }
            default:   // négatif
                for y in 0..<rows {
                    for x in 0..<cols { g[y * cols + x] = (x + y) % 2 == 0 && src[y * cols + x] == 0 && abs(x - 15) < 9 && y > 2 ? 1 : 0 }
                }
            }
            for k in 0..<(1 + Int(rr(4) * 2)) {
                let y = min(rows - 1, Int(rr(5 + k) * Double(rows))), x0 = Int(rr(7 + k) * 15)
                for x in x0..<min(cols, x0 + 15) { g[y * cols + x] = Self.hash(x * 5 + y + st) < 0.5 ? 1 : 0 }
            }
        case .freeze:   // le givre grimpe depuis le sol, des éclats scintillent
            let c = max(0, b - start), lvl = rows - min(rows, Int(c * 8))
            let src = g
            for y in lvl..<rows {
                for x in 0..<cols where src[y * cols + x] == 0 && (x + y) % 2 == 0 {
                    if at(src, x, y - 1) != 0 || at(src, x - 1, y) != 0 || at(src, x + 1, y) != 0 || at(src, x, y + 1) != 0 { g[y * cols + x] = 1 }
                }
            }
            for i in 0..<4 {
                let x = Int(Self.hash(q * 7 + i) * Double(cols)), y = Int(Self.hash(q * 11 + i) * Double(rows))
                if y >= lvl - 4 { set(x, y) }
            }
            for x in stride(from: 0, to: cols, by: 2) { set(x, lvl) }
        case .riser:   // du bruit en points monte du sol
            let u = min(1, max(0, b - start) / 8)
            let top = rows - Int((u * 30).rounded()) - 2
            for y in max(0, top)..<rows {
                let d = Double(y - top) / Double(rows - top)
                for x in 0..<cols where Self.hash(x * 31 + (y + q) * 17) < 0.05 + 0.3 * d * u { set(x, y) }
            }
        default: break
        }
    }

    private func decorate(_ g: inout [UInt8], _ d: Deco, hx: Int, hy: Int, q: Int) {
        let cols = Self.cols, rows = Self.rows
        func set(_ x: Int, _ y: Int) { if x >= 0, x < cols, y >= 0, y < rows { g[y * cols + x] = 1 } }
        if d.bubbles {
            for i in 0..<4 {
                let u = (beat / 2 + Double(i) / 4).truncatingRemainder(dividingBy: 1)
                set(6 + i * 6 + Int((sin(u * 9 + Double(i)) * 1.5).rounded()), Int((33 - u * 32).rounded()))
            }
        }
        if d.sparks {
            for i in 0..<5 {
                let a = Self.hash(q * 5 + i) * 6.28, r = 5 + Self.hash(q * 3 + i) * 3
                set(hx + 4 + Int((cos(a) * r).rounded()), hy + 3 + Int((sin(a) * r).rounded()))
            }
        }
        if d.deck {
            for x in 20..<30 { set(x, 26); set(x, 29) }
            for y in 27...28 { set(20, y); set(29, y) }
            set(24 + d.deckMark, 27); set(25 + d.deckMark, 27)
        }
        if d.antenna {
            for y in 1...3 { set(hx + 4, hy - y) }
            set(hx + 3, hy - 4); set(hx + 5, hy - 4); set(hx + 4, hy - 5)
        }
        if d.tear >= 0 || d.dx != 0 || d.dy != 0 || d.mirror {
            let src = g
            for y in 0..<rows {
                let extra = (d.tear >= 0 && y >= d.tear && y < d.tear + 4) ? d.tearDx : 0
                for x in 0..<cols {
                    var sx = x - d.dx - extra
                    if d.mirror { sx = cols - 1 - sx }
                    let sy = y - d.dy
                    g[y * cols + x] = (sx >= 0 && sx < cols && sy >= 0 && sy < rows) ? src[sy * cols + sx] : 0
                }
            }
        }
    }

    private func layers(_ g: inout [UInt8], fx: Int) {
        let cols = Self.cols, rows = Self.rows
        let on = { (f: Int) in (fx >> f) & 1 == 1 }
        let slowTrail = order.last.flatMap { Self.reaction($0) } == .slow
        // reverb (et ralenti) : les images précédentes restent en pointillé
        if on(14) || slowTrail {
            let n = history.count
            for (back, keep) in [(2, 0), (4, 1)] where n >= back {
                let old = history[n - back]
                for y in 0..<rows {
                    for x in 0..<cols where old[y * cols + x] != 0 {
                        let ok = keep == 0 ? (x + y) % 2 == 0 : (x % 2 == 0 && y % 2 == 0)
                        if ok { g[y * cols + x] = 1 }
                    }
                }
            }
        }
        // unison : deux doubles en damier de chaque côté
        if on(4) || on(5) {
            let src = g
            for y in 0..<rows {
                for x in 0..<cols where (x + y) % 2 == 0 {
                    let l = x + 8, r = x - 8
                    if (l < cols && src[y * cols + l] != 0) || (r >= 0 && src[y * cols + r] != 0) { g[y * cols + x] = 1 }
                }
            }
        }
        // pump : le corps s'écrase à chaque temps puis se redresse
        if on(21) {
            let p = beat - floor(beat), sq = 1 - 0.3 * exp(-p * 5)
            let src = g, base = Double(rows - 1)
            for y in 0..<rows {
                let sy = Int((base - (base - Double(y)) / sq).rounded())
                for x in 0..<cols { g[y * cols + x] = sy >= 0 && sy < rows ? src[sy * cols + x] : 0 }
            }
        }
        // bitcrush : blocs de 2 × 2
        if on(15) {
            let src = g
            for y in stride(from: 0, to: rows, by: 2) {
                for x in stride(from: 0, to: cols, by: 2) {
                    var n = 0
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] where x + dx < cols && y + dy < rows {
                        n += Int(src[(y + dy) * cols + x + dx])
                    }
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] where x + dx < cols && y + dy < rows {
                        g[(y + dy) * cols + x + dx] = n >= 2 ? 1 : 0
                    }
                }
            }
        }
    }
}
