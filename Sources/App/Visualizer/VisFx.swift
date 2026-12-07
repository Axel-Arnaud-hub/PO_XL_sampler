import Foundation

/// Réactions des visus « face » et « hands » aux fx punch-in (maquette « Visu fx » validée par Axel).
/// Mêmes familles que la mascotte. Un post-traitement commun agit sur la grille de valeurs du capteur
/// (boucles, figé, miroir, flou, arêtes, fantômes, blocs, reflet chromé…), et chaque scène force en plus
/// ses expressions (visage) ou ses gestes (mains).
enum VisFxGroup { case loop, unison, octUp, octDown, stutter, reverse, lp, hp, disto, reverb, crush, scratch, tape, ring, pump, half, dive }

/// Poids lissés de chaque fx (0 relâché .. 1 tenu) et durée depuis l'appui.
final class VisFxState {
    static let group: [VisFxGroup] = [.loop, .loop, .loop, .loop, .unison, .unison, .octUp, .octDown,
                                      .stutter, .stutter, .reverse, .lp, .hp, .disto, .reverb, .crush,
                                      .scratch, .scratch, .stutter, .tape, .ring, .pump, .half, .dive]
    private(set) var on = [Bool](repeating: false, count: 24)
    private(set) var w = [Double](repeating: 0, count: 24)
    private(set) var held = [Double](repeating: 0, count: 24)

    func update(mask: Int, dt: Double) {
        for i in 0..<24 {
            let now = (mask >> i) & 1 == 1
            if now && !on[i] { held[i] = 0 }
            on[i] = now
            let tg = now ? 1.0 : 0.0
            w[i] += (tg - w[i]) * (1 - exp(-dt * (now ? 14 : 6)))
            if now { held[i] += dt }
        }
    }

    /// Poids de la famille (le plus fort de ses fx).
    func g(_ k: VisFxGroup) -> Double {
        var m = 0.0
        for i in 0..<24 where VisFxState.group[i] == k && w[i] > m { m = w[i] }
        return m < 0.004 ? 0 : m
    }

    /// Fx tenu de la famille (-1 si aucun).
    func idx(_ k: VisFxGroup) -> Int {
        var b = -1, bw = -1.0
        for i in 0..<24 where VisFxState.group[i] == k && on[i] && w[i] >= bw { b = i; bw = w[i] }
        return b
    }

    func heldG(_ k: VisFxGroup) -> Double {
        var m = 0.0
        for i in 0..<24 where VisFxState.group[i] == k && on[i] { m = max(m, held[i]) }
        return m
    }
}

/// Horloge et temps musical des réactions : half speed ralentit la scène de moitié, tape stop la freine
/// jusqu'à l'arrêt ; la position dans le temps (beat) suit le séquenceur quand il joue.
final class VisFxClock {
    private var st = 0.0
    private var lastStep = -1, steps = 0, stepT = 0.0
    private(set) var beat = 0.0
    private(set) var tape = 0.0
    private(set) var speed = 1.0

    func advance(_ F: VisFrame, _ fx: VisFxState) -> VisFrame {
        let tempo = max(20, F.tempo)
        if F.step >= 0 {
            if F.step != lastStep { lastStep = F.step; steps += 1; stepT = F.t }
            beat = (Double(steps) + min(1, (F.t - stepT) / (15 / tempo))) / 4
        } else {
            lastStep = -1
            beat = F.t * tempo / 60
        }
        tape = fx.g(.tape) * min(1, fx.heldG(.tape) / 1.4)
        speed = max(0, (1 - 0.5 * fx.g(.half)) * (1 - tape))
        st += F.dt * speed
        var G = F
        G.t = st
        G.dt = max(1e-4, F.dt * speed)
        let live = speed > 0.3
        G.hitKick = live && F.hitKick
        G.hitSnare = live && F.hitSnare
        G.hitHat = live && F.hitHat
        return G
    }
}

/// Post-traitement sur la grille de valeurs (gw × gh, 0..1.4).
final class VisFxPost {
    enum Kind { case face, hands }
    private static let loopBeats = [1.0, 2.0 / 3, 0.5, 0.25]

    let gw: Int, gh: Int, kind: Kind
    private let n: Int
    private var hist: [(t: Double, v: [Float])] = []
    private var lastPush = -1.0
    private var cap: [[Float]] = []
    private var capKey = -1, capT = 0.0
    private var tmp: [Float], trail: [Float], scratch: [Float]
    private var trailOn = false, trTick = -1
    private var jit: [Int]
    private var jitTick = -1
    private var bubbles: [(x: Double, y: Double, r: Double, v: Double)] = []
    private var rng = VisRNG()
    private(set) var crush = 1

    init(gw: Int, gh: Int, kind: Kind) {
        self.gw = gw
        self.gh = gh
        self.kind = kind
        n = gw * gh
        tmp = [Float](repeating: 0, count: n)
        trail = tmp
        scratch = tmp
        jit = [Int](repeating: 0, count: gh)
    }

    @inline(__always) private func sample(_ s: UnsafeBufferPointer<Float>, _ x: Double, _ y: Double) -> Float {
        let xi = Int(x.rounded()), yi = Int(y.rounded())
        if xi < 0 || yi < 0 || xi >= gw || yi >= gh { return 0 }
        return s[yi * gw + xi]
    }

    private static func stutterBeats(_ i: Int) -> Double { i == 8 ? 0.25 : (i == 9 ? 1.0 / 3 : 1) }

    /// Applique les réactions à `V` (modifié sur place). `T` = temps réel, `beat` = position musicale.
    func run(_ V: inout [Float], dt: Double, T: Double, beat: Double, fx: VisFxState, tape: Double) {
        let gw = self.gw, gh = self.gh, n = self.n
        let ph = beat - beat.rounded(.down)
        // 1. boucles : loop (rejoue un bout d'image), repeat (dernier temps rejoué, présent dessous),
        //    stutter (image figée redessinée de haut en bas à chaque répétition)
        let li = fx.idx(.loop), si = fx.idx(.stutter)
        let key = li >= 0 ? li : (si >= 0 ? 100 + si : -1)
        if key < 0 || si == 18 {
            if T - lastPush >= 1.0 / 30 || T < lastPush {
                lastPush = T
                hist.append((t: T, v: V))
                while let f = hist.first, f.t < T - 1.6 { hist.removeFirst() }
            }
        }
        var loopLen = 1.0
        if key < 0 {
            cap = []
            capKey = -1
        } else {
            let beats = li >= 0 ? VisFxPost.loopBeats[li] : VisFxPost.stutterBeats(si)
            let L = beats * 60 / max(20, tempoHint)
            loopLen = L
            if capKey != key {
                capKey = key
                capT = T
                cap = hist.filter { $0.t >= T - L }.map { $0.v }
                if cap.isEmpty { cap = [V] }
            }
            let k = ((T - capT).truncatingRemainder(dividingBy: L)) / L
            let fi = min(cap.count - 1, max(0, Int(k * Double(cap.count))))
            if li >= 0 {
                V = cap[fi]
            } else if si == 18 {
                let rp = cap[fi]
                for i in 0..<n {
                    let live: Float = ((i + i / gw) & 1) == 1 ? 0 : V[i] * 0.3
                    V[i] = max(rp[i], live)
                }
            } else {
                let src = cap[cap.count - 1]
                let line = Int(min(1, k * 2.2) * Double(gh))
                for y in 0..<gh {
                    let d: Float = y <= line ? 1 : 0.45
                    for x in 0..<gw {
                        let i = y * gw + x
                        V[i] = src[i] * d + (y == line && (x & 1) == 1 ? 0.35 : 0)
                    }
                }
            }
        }
        // scratch : on gratte dans le temps (l'image recule et avance dans le passé récent), flou de vitesse horizontal
        let ws0 = fx.g(.scratch)
        if ws0 > 0 && key < 0 && hist.count > 2 {
            let f = fx.idx(.scratch) == 17 ? 4.0 : 2.0, a = beat * f * .pi
            let back = 0.35 * (0.5 - 0.5 * cos(a)) * ws0, vel = sin(a) * ws0
            var fr = hist[hist.count - 1].v
            for j in stride(from: hist.count - 1, through: 0, by: -1) where hist[j].t <= T - back { fr = hist[j].v; break }
            let sm = Int((abs(vel) * 6).rounded()), dir = vel > 0 ? 1.0 : -1.0
            fr.withUnsafeBufferPointer { S in
                for y in 0..<gh {
                    for x in 0..<gw {
                        var acc: Float = 0, ws: Float = 0
                        for q in 0...sm {
                            let wq = Float(1 - Double(q) / Double(sm + 1))
                            acc += sample(S, Double(x) - dir * Double(q), Double(y)) * wq
                            ws += wq
                        }
                        V[y * gw + x] = acc / ws
                    }
                }
            }
        }
        // 2. déformations (échantillonnage inverse)
        let wp = fx.g(.pump), wr = fx.g(.reverse), wl = fx.g(.lp), wd = fx.g(.disto)
        let wv = fx.g(.dive), wu = fx.g(.octUp), wo = fx.g(.octDown)
        let cx = Double(gw) / 2, cy = kind == .face ? Double(gh) * 0.47 : Double(gh) * 0.75
        let pz = 1 + 0.12 * wp * exp(-ph * 5)
        let dive = wv * min(1.6, fx.heldG(.dive) * 0.7)
        let sz = 1 + 0.16 * wo - 0.18 * wu, oy = (0.07 * wo - 0.09 * wu) * Double(gh)
        if wd > 0 && Int(T * 20) != jitTick {
            jitTick = Int(T * 20)
            for y in 0..<gh { jit[y] = rng.next() < 0.18 ? Int((rng.next() - 0.5) * 8) : 0 }
        }
        if wp + wr + wl + wd + tape + dive + wu + wo > 0.004 {
            let melt0 = kind == .face ? Double(gh) * 0.44 : 0
            let ghd = Double(gh), T2 = T
            scratch = V
            scratch.withUnsafeBufferPointer { S in
                for y in 0..<gh {
                    for x in 0..<gw {
                        var X = Double(x), Y = Double(y)
                        if wd > 0 { X -= Double(jit[y]) * wd }
                        if wl > 0 { X += 2.6 * wl * sin(Double(y) * 0.11 + T2 * 2.1); Y += 1.6 * wl * sin(Double(x) * 0.09 + T2 * 1.7) }
                        X = cx + (X - cx) / pz
                        Y = cy + (Y - cy) / pz
                        if wu + wo > 0 { X = cx + (X - cx) / sz; Y = cy + (Y - oy - cy) / sz }
                        if dive > 0 && Y > melt0 { Y = melt0 + (Y - melt0) / (1 + dive * (Y - melt0) / ghd * 2.2) }
                        if tape > 0 { let r = max(0, Y) / ghd; Y -= tape * 0.35 * ghd * r * r }
                        if wr > 0.5 { X = Double(gw - 1) - X; if kind == .hands { Y = ghd - 1 - Y } }
                        V[y * gw + x] = sample(S, X, Y)
                    }
                }
            }
        }
        // 3. calques et valeurs
        if wr > 0.5 && kind == .face { for i in 0..<n where V[i] > 0.03 { V[i] = max(0.05, 1.25 - V[i]) } }   // visage en creux
        if wl > 0 {   // lp : flou, sous l'eau, bulles
            let wlf = Float(wl)
            for _ in 0..<2 {
                tmp = V
                for y in 1..<(gh - 1) {
                    for x in 1..<(gw - 1) {
                        let i = y * gw + x
                        let b = (tmp[i] * 2 + tmp[i - 1] + tmp[i + 1] + tmp[i - gw] + tmp[i + gw]) / 6
                        V[i] += (b - V[i]) * wlf
                    }
                }
            }
            if rng.next() < 0.25 * wl {
                bubbles.append((x: cx + (rng.next() - 0.5) * Double(gw) * 0.3, y: kind == .face ? Double(gh) * 0.62 : Double(gh) * 0.35,
                             r: 1 + rng.next() * 2, v: 4 + rng.next() * 6))
            }
        }
        if !bubbles.isEmpty {
            let bv = Float(0.6 * max(wl, 0.3))
            for j in bubbles.indices {
                bubbles[j].y -= bubbles[j].v * dt
                bubbles[j].x += sin(T * 3 + bubbles[j].r * 9) * 0.15
                let b = bubbles[j]
                var a = 0.0
                while a < 6.28 {
                    let X = Int((b.x + cos(a) * b.r).rounded()), Y = Int((b.y + sin(a) * b.r).rounded())
                    if X >= 0 && Y >= 0 && X < gw && Y < gh { V[Y * gw + X] = max(V[Y * gw + X], bv) }
                    a += 0.5
                }
            }
            bubbles.removeAll { $0.y < -4 || (wl < 0.02 && rng.next() < 0.02) }
        }
        let wh = fx.g(.hp)
        if wh > 0 {   // hp : il ne reste que les arêtes
            tmp = V
            let whf = Float(wh)
            for y in 1..<(gh - 1) {
                for x in 1..<(gw - 1) {
                    let i = y * gw + x
                    let e = min(1.3, abs(4 * tmp[i] - tmp[i - 1] - tmp[i + 1] - tmp[i - gw] - tmp[i + gw]) * 1.6)
                    V[i] += (e - V[i]) * whf
                }
            }
        }
        if wd > 0 {   // disto : 2 niveaux saturés
            let wdf = Float(wd)
            for i in 0..<n { let q: Float = V[i] > 0.12 ? (V[i] > 0.5 ? 1.35 : 0.8) : 0; V[i] += (q - V[i]) * wdf }
        }
        let wg = fx.g(.ring)
        if wg > 0 {   // ring mod : reflet chromé en diagonale sur chaque temps, paillettes fines
            let pos = (ph * 1.6 - 0.3) * Double(gw + gh), tick = Int(T * 24)
            for y in 0..<gh {
                for x in 0..<gw {
                    let i = y * gw + x
                    if V[i] <= 0.04 { continue }
                    let d = (Double(x + y) - pos) / 7
                    let sp = (x * 7 + y * 13 + tick) % 11 == 0 ? 0.25 : 0
                    V[i] = min(1.4, V[i] * Float(1 + wg * (0.7 * exp(-d * d) + sp)))
                }
            }
        }
        let wn = fx.g(.unison)
        if wn > 0 {   // unison : deux doubles en damier (low : plus loin, plus bas)
            let low = fx.idx(.unison) == 5
            let d = Double(Int(((low ? 9 : 5) * wn).rounded())), dy = low ? Double(Int((4 * wn).rounded())) : 0
            tmp = V
            let k = Float(0.5 * wn)
            tmp.withUnsafeBufferPointer { S in
                for y in 0..<gh {
                    for x in 0..<gw where (x + y) % 2 == 0 {
                        let i = y * gw + x
                        let v = k * max(sample(S, Double(x) - d, Double(y) - dy), sample(S, Double(x) + d, Double(y) - dy))
                        if v > V[i] { V[i] = v }
                    }
                }
            }
        }
        let wv2 = max(fx.g(.reverb), fx.g(.half) * 0.7)
        if wv2 > 0 || trailOn {   // reverb : des fantômes qui restent et montent doucement
            trailOn = wv2 > 0.01
            let dec = Float(exp(-dt / (0.25 + 0.9 * wv2))), wvf = Float(wv2)
            if Int(T * 12) != trTick {
                trTick = Int(T * 12)
                for y in 0..<(gh - 1) { for x in 0..<gw { trail[y * gw + x] = trail[(y + 1) * gw + x] } }
            }
            for i in 0..<n {
                trail[i] = max(V[i] * wvf, trail[i] * dec)
                let g = trail[i] * 0.55
                if g > V[i] && (i + i / gw) % 2 == 0 { V[i] = g }
            }
        }
        // pump : la lumière s'écrase sur le temps puis remonte ; tape stop : tout s'éteint
        let bright = Float((1 - 0.55 * wp * exp(-ph * 4)) * (1 - 0.75 * tape))
        if bright < 0.999 { for i in 0..<n { V[i] *= bright } }
        // loop : crochets en pointillé dans les coins, avec la progression de la boucle
        if li >= 0 {
            let k = ((T - capT).truncatingRemainder(dividingBy: loopLen)) / loopLen
            let m = 4, L = 12
            func put(_ x: Int, _ y: Int) { if x >= 0 && y >= 0 && x < gw && y < gh { V[y * gw + x] = 0.8 } }
            var a = 0
            while a < L {
                put(m + a, m); put(m, m + a); put(gw - 1 - m - a, m); put(gw - 1 - m, m + a)
                put(m + a, gh - 1 - m); put(m, gh - 1 - m - a); put(gw - 1 - m - a, gh - 1 - m); put(gw - 1 - m, gh - 1 - m - a)
                a += 2
            }
            var x = m
            while Double(x) < Double(m) + Double(gw - 2 * m) * k { put(x, gh - 1 - m - 3); x += 2 }
        }
        crush = 1 + Int((2 * fx.g(.crush)).rounded())
    }

    /// Tempo du projet (longueur des boucles en temps réel).
    var tempoHint = 128.0
}

// MARK: - visage

extension FaceRig {
    /// Expressions forcées par les fx, mélangées à l'expression en cours selon le poids du fx.
    func applyFx(_ fx: VisFxState, beat: Double, tape: Double) {
        func mix(_ name: String, _ v: Double, _ w: Double) {
            guard w > 0, var a = rig[name] else { return }
            a[0] += (v - a[0]) * w
            a[1] += (v - a[1]) * w
            rig[name] = a
        }
        var w = 0.0
        w = fx.g(.octUp)
        if w > 0 { mix("brow", 1.7, w); mix("open", 1.3, w); pucker += (0.7 - pucker) * w; jaw += (0.35 - jaw) * w }
        w = fx.g(.octDown)
        if w > 0 { mix("brow", -0.7, w); mix("browIn", -0.9, w); mix("open", 0.3, w); jaw += (1.0 - jaw) * w; wide += (0.5 - wide) * w }
        w = fx.g(.lp)
        if w > 0 { mix("open", 0, w); mix("brow", 0.35, w); jaw += (0.2 - jaw) * w; mix("cheek", 0.2, w) }
        w = fx.g(.hp)
        if w > 0 {
            if Double.random(in: 0..<1) < 0.35 {
                let s = Bool.random() ? 0 : 1
                switch Int.random(in: 0..<3) {
                case 0: tw["cheek"]![s] = 1.5
                case 1: tw["corner"]![s] = 1.4
                default: tw["browIn"]![s] = -1.4
                }
            }
            mix("open", 1.2, w * 0.5)
        }
        w = fx.g(.disto)
        if w > 0 { mix("lipUp", 1.7, w); mix("browIn", -1.5, w); jaw += (0.8 - jaw) * w; mix("cheek", 1.0, w); mix("open", 0.55, w); wide += (0.6 - wide) * w }
        w = fx.g(.scratch)
        if w > 0 { mix("open", 0.9, w * 0.5) }
        w = fx.g(.tape)
        if w > 0 { mix("open", 1 - tape, w); jaw += (0.7 * tape - jaw) * w; mix("brow", -0.6 * tape, w); mix("corner", -0.8 * tape, w) }
        w = fx.g(.dive)
        if w > 0 {
            let p = min(1, fx.heldG(.dive) / 1.5)
            jaw += (1.6 * p - jaw) * w
            mix("browIn", 1.2, w); mix("open", 1.25, w); mix("corner", -1.0, w)
        }
        w = fx.g(.pump)
        if w > 0 { let d = exp(-(beat - beat.rounded(.down)) * 5); jaw += (0.9 * d - jaw) * w; mix("open", 1 - 0.8 * d, w) }
        w = fx.g(.unison)
        if w > 0 { mix("brow", 0.6, w * 0.6); mix("cheek", 0.5, w * 0.6); wide += (0.6 - wide) * w * 0.6 }
        w = fx.g(.reverb)
        if w > 0 { mix("open", 0.4, w * 0.7); mix("brow", 0.5, w * 0.7); jaw += (0.25 - jaw) * w * 0.5 }
        w = fx.g(.crush)
        if w > 0 { jaw += ((jaw * 2).rounded() / 2 - jaw) * w }
    }
}
