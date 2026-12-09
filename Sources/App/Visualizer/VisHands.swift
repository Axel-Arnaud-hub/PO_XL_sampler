import Foundation

/// Sprites de mains (photos d'Axel détourées, 11 gestes) : luminance 1..255, 0 = transparent.
/// Le poignet est au milieu, à `wrist` de la hauteur ; le bras sort par le bas.
struct HandSprites: Decodable {
    let w: Int, h: Int
    let wrist: Double
    let poses: [String: String]

    static func load() -> (w: Int, h: Int, wrist: Double, poses: [String: [UInt8]])? {
        guard let url = Bundle.main.url(forResource: "VisHands", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(HandSprites.self, from: data) else { return nil }
        var out: [String: [UInt8]] = [:]
        for (k, v) in s.poses {
            let b = [UInt8](Data(base64Encoded: v) ?? Data())
            if b.count == s.w * s.h { out[k] = b }
        }
        return out.isEmpty ? nil : (s.w, s.h, s.wrist, out)
    }
}

/// « hands » : des mains en points (tramage 1 bit sur une grille, comme une image Kinect brute)
/// qui montent du bas de l'écran. Kick = la grande main change de geste, clap = les mains des côtés
/// font un signe (cornes, pistolet, index…), hats = les doigts tremblent, basse = les bras montent,
/// drop = mains tendues vers le haut, grandes ouvertes ; un nouveau geste apparaît en fondu de points.
final class VisHandsScene: VisScene {
    fileprivate enum Role { case kick, snare, hat }

    fileprivate final class Hand {
        let x: Double, y: Double, angle: Double, scale: Double, mirror: Bool, depth: Double
        let role: Role, sw: Double, ph: Double
        var pose: String, prev: String
        var mix = 1.0, reach = 0.0, jolt = 0.0, tw = 0.0
        // doigts étirés en formes absurdes : intensité, cible, durée restante, réglages tirés au hasard
        var str = 0.0, strT = 0.0, strHold = 0.0, sf = 0.2, sp = 0.0, wig = 0.0, amp = 1.0
        // décalages imposés par les fx (angle, échelle, position)
        var fxA = 0.0, fxS = 1.0, fxX = 0.0
        init(x: Double, y: Double, angle: Double, scale: Double, mirror: Bool, depth: Double,
             role: Role, pose: String, sw: Double, ph: Double) {
            self.x = x; self.y = y; self.angle = angle; self.scale = scale; self.mirror = mirror
            self.depth = depth; self.role = role; self.pose = pose; self.prev = pose; self.sw = sw; self.ph = ph
        }
        func setPose(_ p: String) {
            if p == pose { return }
            prev = pose
            pose = p
            mix = 0
        }
    }

    private static let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

    private let cell: Double
    private let gw: Int, gh: Int
    private var buf: [Double]
    private let hash: [Double]
    private var hands: [Hand] = []
    private let sprites: (w: Int, h: Int, wrist: Double, poses: [String: [UInt8]])?
    private var knuckle: [String: Double] = [:]   // rang des jointures de chaque geste
    private var energy = 0.0, emax = 0.4, kicks = 0
    private var glitchStep = -1
    private var rng = VisRNG()
    private let fxState = VisFxState()
    private let fxClock = VisFxClock()
    private let post: VisFxPost
    private var V: [Float]

    init(w: Int, h: Int) {
        cell = 5 * Double(w) / 780
        gw = Int((Double(w) / cell).rounded(.up))
        gh = Int((Double(h) / cell).rounded(.up))
        buf = [Double](repeating: 0, count: gw * gh)
        V = [Float](repeating: 0, count: gw * gh)
        post = VisFxPost(gw: gw, gh: gh, kind: .hands)
        var r = VisRNG(0xBADA55)
        hash = (0..<(gw * gh)).map { _ in r.next() }
        sprites = HandSprites.load()
        if let S = sprites {
            let wy = Double(S.h) * S.wrist
            for (k, im) in S.poses {
                var top = S.h
                outer: for y in 0..<S.h {
                    for x in 0..<S.w where im[y * S.w + x] != 0 { top = y; break outer }
                }
                knuckle[k] = wy - (wy - Double(top)) * 0.5
            }
        }
        let gwd = Double(gw), ghd = Double(gh)
        // de l'arrière vers l'avant ; scale = cellules par pixel de sprite
        hands = [
            Hand(x: gwd * 0.12, y: ghd * 0.9, angle: 0.5, scale: 0.62, mirror: true, depth: 0.5, role: .snare, pose: "horns", sw: 0.9, ph: 1),
            Hand(x: gwd * 0.9, y: ghd * 0.88, angle: -0.55, scale: 0.66, mirror: false, depth: 0.55, role: .snare, pose: "gun", sw: 0.8, ph: 2),
            Hand(x: gwd * 0.68, y: ghd * 0.96, angle: -0.3, scale: 0.75, mirror: false, depth: 0.7, role: .hat, pose: "spread", sw: 1.1, ph: 3),
            Hand(x: gwd * 0.3, y: ghd * 0.97, angle: 0.32, scale: 0.8, mirror: true, depth: 0.75, role: .hat, pose: "claw", sw: 1.0, ph: 4),
            Hand(x: gwd * 0.5, y: ghd * 0.86, angle: 0.0, scale: 0.98, mirror: false, depth: 1.0, role: .kick, pose: "open", sw: 0.6, ph: 0),
        ]
    }

    func draw(_ F0: VisFrame, _ R: VisRaster, _ tint: VisColor) {
        R.clear()
        guard let S = sprites else { return }
        fxState.update(mask: F0.fx, dt: F0.dt)
        let F = fxClock.advance(F0, fxState)   // half speed / tape stop ralentissent la scène
        let dt = F.dt, t = F.t
        energy += (F.level - energy) * (1 - exp(-dt / 1.2))
        emax = max(energy, 0.15, emax * exp(-dt / 40))
        let ratio = energy / emax
        let drop = ratio > 0.82 && energy > 0.08, quiet = ratio < 0.35
        if F.hitKick { kicks += 1 }
        for hd in hands {
            switch hd.role {
            case .kick where F.hitKick:
                hd.setPose(drop ? (kicks % 2 == 1 ? "spread" : "open") : (["open", "claw", "spread", "clawpalm", "pinch"].randomElement() ?? "open"))
                hd.jolt = 0.6
            case .snare where F.hitSnare:
                hd.setPose((drop ? ["horns", "horns2", "spread"] : ["horns", "horns2", "gun", "gun2", "point", "pointflat"]).randomElement() ?? "horns")
                hd.jolt = 1
            case .hat where F.hitHat:
                hd.tw = 1
                if rng.next() < 0.25 { hd.setPose((drop ? ["open", "spread"] : ["claw", "clawpalm", "spread", "pinch"]).randomElement() ?? "open") }
            default: break
            }
            if quiet && rng.next() < 0.004 { hd.setPose(["pinch", "clawpalm", "claw"].randomElement() ?? "pinch") }
            // parfois, les doigts s'étirent en formes absurdes (plus souvent dans le drop), puis reviennent
            if hd.strHold <= 0 && hd.strT == 0 && (F.hitSnare || F.hitKick) && rng.next() < (drop ? 0.12 : 0.05) {
                hd.strT = 1
                hd.strHold = 0.5 + rng.next() * 1.2
                hd.sf = 0.12 + rng.next() * 0.35
                hd.sp = rng.next() * 6.28
                hd.wig = (rng.next() - 0.5) * 2
                hd.amp = 1.2 + rng.next() * 1.8
            }
            if hd.strT > 0 {
                hd.strHold -= dt
                if hd.strHold <= 0 { hd.strT = 0 }
            }
            hd.str += (hd.strT * hd.amp - hd.str) * (1 - exp(-dt * (hd.strT > 0 ? 5 : 3)))
            hd.mix = min(1, hd.mix + dt * 9)
            hd.jolt *= exp(-dt * 7)
            hd.tw *= exp(-dt * 10)
            let reachT = (drop ? 0.28 : (quiet ? -0.12 : 0.1)) * hd.depth + 0.1 * F.low + (hd.role == .kick ? 0.05 * F.kick : 0)
            hd.reach += (reachT - hd.reach) * (1 - exp(-dt * 4))
        }

        applyFx(F)

        // rasterisation : chaque main = son sprite tourné et mis à l'échelle ; celles de devant recouvrent
        for i in 0..<buf.count { buf[i] = 0 }
        let SW = S.w, SH = S.h, SHd = Double(S.h)
        for hd in hands {
            guard let cur = S.poses[hd.pose] ?? S.poses.values.first else { continue }
            let old = S.poses[hd.prev] ?? cur
            let a = hd.angle + hd.fxA + sin(t * hd.sw + hd.ph) * 0.05 + hd.jolt * 0.1 * (hd.mirror ? -1 : 1)
            let ca = cos(a), sa = sin(a), sc = hd.scale * hd.fxS
            let lum = 0.55 + 0.6 * hd.depth, flip = hd.mirror ? -1.0 : 1.0
            // le poignet du sprite est l'ancre ; la main monte avec reach
            let ax = hd.x + hd.fxX + sa * hd.reach * SHd * sc, ay = hd.y - ca * hd.reach * SHd * sc
            let wx = Double(SW) / 2, wy = SHd * S.wrist
            let Rr = SHd * sc * (1.6 + hd.str * 0.9)
            let K = knuckle[hd.pose] ?? SHd * 0.35
            let str = hd.str, sf = hd.sf, sp = hd.sp, wig = hd.wig
            let x0 = max(0, Int(ax - Rr)), x1 = min(gw - 1, Int(ax + Rr)), y0 = max(0, Int(ay - Rr)), y1 = gh - 1
            if x0 > x1 || y0 > y1 { continue }
            let jit = hd.tw * 1.5
            let fadeTop = ay + (SHd * 0.9 - wy) * sc, fadeLen = Double(gh) * 0.6
            let mix = hd.mix
            for gy in y0...y1 {
                let dy = Double(gy) - ay
                for gx in x0...x1 {
                    let hi = gy * gw + gx
                    let dx = Double(gx) - ax + (jit > 0.01 ? (hash[hi] - 0.5) * jit : 0)
                    let u = (dx * ca + dy * sa) / sc, v = (-dx * sa + dy * ca) / sc
                    var fx = wx + u * flip, fy = wy + v
                    if str > 0.01 {
                        let d = K - fy
                        if d > 0 {  // au-dessus des jointures : chaque doigt s'allonge à sa façon et ondule
                            let st = 1 + str * (0.55 + 0.45 * sin(fx * sf + sp))
                            fy = K - d / st
                            fx -= str * wig * 9 * sin(d * 0.045 + t * 3 + fx * 0.05) * (d / 60)
                        }
                    }
                    let sx = Int(fx.rounded())
                    var sy = Int(fy.rounded())
                    if sx < 0 || sx >= SW || sy < 0 { continue }
                    if sy >= SH { sy = SH - 1 }                                       // l'avant-bras continue jusqu'au bord
                    let val = hash[hi] < mix ? cur[sy * SW + sx] : old[sy * SW + sx]  // fondu de points entre deux gestes
                    if val == 0 { continue }
                    let fade = Double(sy) >= SHd * 0.9 ? max(0.25, 1 - (Double(gy) - fadeTop) / fadeLen) : 1   // l'avant-bras s'éteint vers le bas
                    buf[hi] = Double(val) / 255 * lum * fade
                }
            }
        }

        // réactions aux fx sur la grille, puis tramage 1 bit : un point carré par cellule allumée
        for i in 0..<V.count { V[i] = Float(buf[i]) }
        post.tempoHint = F0.tempo
        post.run(&V, dt: F0.dt, T: F0.t, beat: fxClock.beat, fx: fxState, tape: fxClock.tape)
        let cr = UInt8(max(0, min(255, tint.r))), cg = UInt8(max(0, min(255, tint.g))), cb = UInt8(max(0, min(255, tint.b)))
        let noise = 0.1 + 0.12 * F.hat
        let ds = max(2, Int((cell * 0.62).rounded()))
        let boost = 0.85 + 0.35 * F.level + 0.25 * F.kick
        let bayer = VisHandsScene.bayer
        let k = post.crush
        let big = max(2, Int((Double(k) * cell).rounded()) - 2)
        var gy = 0
        while gy < gh {
            let py = Int(Double(gy) * cell)
            var gx = 0
            while gx < gw {
                var v: Double
                if k == 1 {
                    v = Double(V[gy * gw + gx])
                } else {
                    var s: Float = 0, m = 0
                    for a in 0..<k where gy + a < gh { for b in 0..<k where gx + b < gw { s += V[(gy + a) * gw + gx + b]; m += 1 } }
                    v = Double(s / Float(max(1, m)))
                }
                v *= boost
                let on: Bool
                if v <= 0 {
                    on = rng.next() < 0.0005
                } else {
                    let th = k == 1 ? bayer[(gy & 3) * 4 + (gx & 3)] : bayer[((gy / k) & 3) * 4 + ((gx / k) & 3)]
                    on = v > th + (rng.next() - 0.5) * noise
                }
                if on { R.square(Int(Double(gx) * cell), py, k == 1 ? ds : big, cr, cg, cb) }
                gx += k
            }
            gy += k
        }
    }

    /// Gestes, positions et angles forcés par les fx.
    private func applyFx(_ F: VisFrame) {
        let fx = fxState, beat = fxClock.beat
        for hd in hands { hd.fxA = 0; hd.fxS = 1; hd.fxX = 0 }
        func force(_ hd: Hand, _ pose: String, _ w: Double) { if w > 0.5 && hd.pose != pose { hd.setPose(pose) } }
        var w = fx.g(.octUp)
        if w > 0 { for hd in hands { hd.reach += (0.32 * hd.depth - hd.reach) * w * 0.2; hd.fxS = 1 - 0.18 * w; force(hd, "spread", w) } }
        w = fx.g(.octDown)
        if w > 0 { for hd in hands { hd.reach += (-0.2 - hd.reach) * w * 0.2; hd.fxS = 1 + 0.18 * w; force(hd, hd.role == .kick ? "clawpalm" : "pinch", w) } }
        w = fx.g(.disto)
        if w > 0 {
            for hd in hands {
                force(hd, "claw", w)
                hd.fxA += (rng.next() - 0.5) * 0.16 * w
                hd.tw = max(hd.tw, w)
                hd.fxS *= 1 + 0.08 * w
            }
        }
        w = fx.g(.hp)
        if w > 0 {
            for hd in hands {
                hd.tw = max(hd.tw, w)
                if rng.next() < 0.08 * w { hd.setPose(["point", "pointflat", "gun", "gun2"].randomElement() ?? "point") }
            }
        }
        w = fx.g(.lp)
        if w > 0 {
            for hd in hands {
                hd.fxA += 0.16 * w * sin(F.t * 1.1 + hd.ph)
                hd.fxX += 2 * w * sin(F.t * 0.8 + hd.ph * 2)
                force(hd, hd.role == .kick ? "open" : "spread", w)
            }
        }
        w = fx.g(.tape)
        if w > 0 { for hd in hands { hd.reach += (-0.6 - hd.reach) * fxClock.tape * w * 0.05 } }
        w = fx.g(.dive)
        if w > 0 {
            let p = min(1, fx.heldG(.dive) / 1.5)
            for hd in hands {
                hd.strT = 1
                hd.strHold = 0.2
                hd.amp = 1 + 2.6 * p
                hd.wig = 0.6
                hd.reach += (-0.1 * p - hd.reach) * w * 0.05
            }
        }
        w = fx.g(.pump)
        if w > 0 { let d = exp(-(beat - beat.rounded(.down)) * 5); for hd in hands { hd.fxS *= 1 + 0.16 * w * d * hd.depth } }
        w = fx.g(.unison)
        if w > 0 { for hd in hands { hd.fxA += 0.04 * w * sin(F.t * 9 + hd.ph) } }
        // 6 nouveaux fx
        let spb = 60 / max(20, post.tempoHint), tr = F.t
        w = fx.g(.throwFx)
        if w > 0 {   // la main du kick lance, les autres suivent l'écho
            let k = Int((beat / 0.75).rounded(.down))
            for hd in hands {
                if hd.role == .kick { force(hd, "open", w); hd.reach += (0.35 - hd.reach) * w * 0.1 }
                hd.fxA += (k % 2 == 1 ? 0.1 : -0.1) * w * hd.depth
            }
        }
        w = fx.g(.wow)
        if w > 0 { for hd in hands { hd.fxA += 0.14 * w * sin(2 * Double.pi * 0.55 * tr + hd.ph); hd.fxX += 1.5 * w * sin(2 * Double.pi * 0.55 * tr + hd.ph * 1.7) } }
        w = fx.g(.accel)
        if w > 0 {
            let p = min(1, fx.heldG(.accel) / (4 * spb))
            for hd in hands { hd.tw = max(hd.tw, 0.3 + 0.7 * p); force(hd, "claw", w); hd.fxS *= 1 + 0.06 * p * w }
        }
        if fx.idx(.glitch) >= 0 {   // sur chaque frappe du glitch, une main change de geste d'un coup
            let st = Int((beat * 4).rounded(.down))
            if st != glitchStep {
                glitchStep = st
                if visGlitchOn(st) && !hands.isEmpty {
                    let hd = hands[min(hands.count - 1, Int(visHash(st, 3, 9) * Double(hands.count)))]
                    hd.setPose(["point", "gun", "horns", "spread", "pinch"].randomElement() ?? "point")
                    hd.mix = 1
                    hd.jolt = 1
                }
            }
        }
        w = fx.g(.riser)
        if w > 0 {
            let p = min(1, fx.heldG(.riser) / (8 * spb))
            for hd in hands { hd.reach += ((0.1 + 0.4 * p) * hd.depth - hd.reach) * w * 0.15; if p > 0.6 { force(hd, "spread", w) } }
        }
    }
}
