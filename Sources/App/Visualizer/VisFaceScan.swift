import Foundation

/// « face » : tête scannée (Lee Perry-Smith, CC BY 3.0) vue comme par un capteur de profondeur :
/// des dizaines de milliers de particules tirées sur la carte de profondeur, déposées sur une grille
/// fixe de points ronds. La tête reste immobile : seules les expressions bougent (FaceRig).
final class VisFaceScanScene: VisScene {
    private struct P {
        var x, y, z, nx, ny, nz: Float
        var b0: Float                 // texture × occlusion² × atténuation des bords
        var loose, seed, spark: Float
        var ca, sa: Float             // direction de dérive (depuis le centre du visage)
        var jw, ulip, brow, browIn, cheek, corner, lipUp, nose, lips, puff, fold, low: Float
        var side: Int32
    }
    private struct Ball { var x, y, z, nx, ny, u, ly, seed, spark: Float; var side: Int32 }
    private struct MouthP { var x, y, dy, z, nx, spark: Float; var tooth: Bool }

    private let w: Int, h: Int
    private var pts: [P] = []
    private var balls: [Ball] = []
    private var mouthPts: [MouthP] = []
    private var eyes: [[Double]] = [[-3, 2.1, 1.7, 0.3], [3, 2.1, 1.7, 0.3]]
    private var mw = 2.55
    private let face = FaceRig()
    private let fxState = VisFxState()
    private let fxClock = VisFxClock()
    private let post: VisFxPost
    private var V: [Float]
    private var flash = 0.0, scat = 0.0

    // grille du capteur
    private let cell: Double
    private let gw: Int, gh: Int
    private var sum: [Float]
    private var cnt: [UInt16]

    init(w: Int, h: Int) {
        self.w = w
        self.h = h
        cell = 7 * Double(w) / 780
        gw = Int((Double(w) / cell).rounded(.up))
        gh = Int((Double(h) / cell).rounded(.up))
        sum = [Float](repeating: 0, count: gw * gh)
        cnt = [UInt16](repeating: 0, count: gw * gh)
        V = [Float](repeating: 0, count: gw * gh)
        post = VisFxPost(gw: gw, gh: gh, kind: .face)
        build(perPx: 2)
    }

    private static func GA(_ a: Double, _ b: Double) -> Double { exp(-(a * a + b * b)) }
    private static func clamp01(_ v: Double) -> Double { v < 0 ? 0 : (v > 1 ? 1 : v) }

    private func build(perPx: Int) {
        guard let D = RealFaceData.load() else { return }
        let W = D.W, H = D.H
        let d = RealFaceData.bytes(D.d), nxb = RealFaceData.bytes(D.nx), nyb = RealFaceData.bytes(D.ny)
        let aob = RealFaceData.bytes(D.ao), wd = RealFaceData.bytes(D.w), alb = RealFaceData.bytes(D.al)
        let n = W * H
        guard d.count == n, nxb.count == n, nyb.count == n, aob.count == n, wd.count == n, alb.count == n, D.eyes.count == 2 else { return }
        mw = D.mw
        eyes = D.eyes
        let zr = D.zmax - D.zmin
        let GA = VisFaceScanScene.GA, clamp01 = VisFaceScanScene.clamp01
        var rng = VisRNG(0x5EED_FACE)
        func depthAt(_ x: Double, _ y: Double) -> Double? {
            let c = Int(((x - D.x0) * D.s).rounded()), r = Int(((D.y1 - y) * D.s).rounded())
            if c < 0 || r < 0 || c >= W || r >= H { return nil }
            let i = r * W + c
            if d[i] == 0 || wd[i] < 200 { return nil }
            return D.zmin + Double(Int(d[i]) - 1) / 254 * zr
        }
        func lashY(_ e: [Double], _ x: Double) -> Double { let u = (x - e[0]) / e[2]; return e[1] - e[3] * 0.35 - 0.25 * u * u }
        func mline(_ x: Double) -> Double { let u = x / D.mw; return D.mouth + 0.35 * u * u }

        pts.reserveCapacity(90_000)
        for r in 0..<H {
            for c in 0..<W {
                let i = r * W + c
                if d[i] == 0 { continue }
                let dens = Double(wd[i]) / 255
                let count = dens > 0.98 ? perPx : (rng.next() < dens * Double(perPx) * 0.8 ? 1 : 0)
                if count == 0 { continue }
                let z = D.zmin + Double(Int(d[i]) - 1) / 254 * zr
                let n0 = (Double(nxb[i]) - 128) / 127, n1 = (Double(nyb[i]) - 128) / 127
                let n2 = max(0, 1 - n0 * n0 - n1 * n1).squareRoot()
                let ao = Double(aob[i]) / 200, al = 0.3 + 0.7 * Double(alb[i]) / 200
                for _ in 0..<count {
                    let x = D.x0 + (Double(c) + rng.next() - 0.5) / D.s
                    let y = D.y1 - (Double(r) + rng.next() - 0.5) / D.s
                    let ml = mline(x), ax = abs(x), out = max(0, ax - D.mw * 0.9)
                    let split = out > 0 ? D.mouth + 0.3 + 0.35 * out : ml
                    let jw = y < split ? min(1, (split - y) / (0.3 + 2.4 * out)) * max(0, 1 - max(0, ax - 5.2) / 2.6) : 0
                    let ulip = y >= ml ? GA(x / (D.mw * 1.1), (y - ml - 0.3) / 0.6) : 0
                    let side = x < 0 ? 0 : 1
                    let e = D.eyes[side], sg = side == 1 ? 1.0 : -1.0, eu = (x - e[0]) / e[2], ly = lashY(e, x)
                    let inEye = abs(eu) < 1.15
                    // particules du bord : s'échappent un peu vers l'extérieur et flottent
                    let loose = 1 - dens, ang = atan2(y - 0.5, x), drift = loose * loose * (0.4 + rng.next() * 1.6)
                    let px = x + cos(ang) * drift
                    let py = y + sin(ang) * drift - (y < -8 ? loose * rng.next() * 1.5 : 0)
                    let pz = z + (rng.next() - 0.5) * 0.15 * (1 + 4 * loose)
                    let ca = cos(atan2(py - 0.5, px)), sa = sin(atan2(py - 0.5, px))
                    pts.append(P(x: Float(px), y: Float(py), z: Float(pz), nx: Float(n0), ny: Float(n1), nz: Float(n2),
                                 b0: Float(al * ao * ao * (1 - 0.25 * loose)),
                                 loose: Float(loose), seed: Float(rng.next()), spark: Float(0.55 + rng.next() * 0.9),
                                 ca: Float(ca), sa: Float(sa), jw: Float(jw), ulip: Float(ulip),
                                 brow: Float(GA((x - e[0] - sg * 0.2) / 1.9, (y - (e[1] + 1.45)) / 1.0)),
                                 browIn: Float(GA((x - e[0] + sg * 0.9) / 1.0, (y - (e[1] + 1.2)) / 0.8)),
                                 cheek: Float(GA((x - e[0] - sg * 0.4) / 1.7, (y - (e[1] - 2.0)) / 1.1)),
                                 corner: Float(GA((x - sg * D.mw) / 1.0, (y - D.mouth) / 0.9)),
                                 lipUp: Float(GA((x - sg * 0.9) / 1.1, (y - (D.mouth + 0.6)) / 0.5)),
                                 nose: Float(GA((x - sg * 0.9) / 0.6, (y - (D.mouth + 2.6)) / 0.7)),
                                 lips: Float(GA(x / (D.mw * 1.25), (y - D.mouth) / 0.8)),
                                 puff: Float(GA((x - sg * 3.0) / 1.5, (y - (D.mouth + 0.4)) / 1.4)),
                                 fold: Float(inEye && y >= ly - 0.02 ? (1 - min(1, eu * eu)) * clamp01(1 - (y - ly) / 1.5) : 0),
                                 low: Float(inEye && y < ly ? (1 - min(1, eu * eu)) * clamp01(1 + (y - ly) / 0.9) : 0),
                                 side: Int32(side)))
                }
            }
        }
        // globes oculaires derrière les paupières : visibles seulement dans l'ouverture
        let st = 0.35 / D.s
        for sd in 0..<2 {
            let e = D.eyes[sd]
            var x = e[0] - e[2]
            while x <= e[0] + e[2] {
                var y = e[1] - 0.6
                while y <= e[1] + 1.2 {
                    let ly = lashY(e, x), u = (x - e[0]) / e[2]
                    if y >= ly - 0.05, let z0 = depthAt(x, ly) {
                        balls.append(Ball(x: Float(x + (rng.next() - 0.5) * 0.05), y: Float(y + (rng.next() - 0.5) * 0.05),
                                          z: Float(z0 - 0.12 - 0.25 * u * u), nx: Float(u * 0.5), ny: Float((y - ly - 0.4) / 0.9 * 0.4),
                                          u: Float(u), ly: Float(ly), seed: Float(rng.next()), spark: Float(0.6 + rng.next() * 0.8), side: Int32(sd)))
                    }
                    y += st
                }
                x += st
            }
        }
        // intérieur de la bouche (dents du haut, fond sombre)
        var x = -D.mw * 0.92
        while x <= D.mw * 0.92 {
            let ml = mline(x)
            if let z0 = depthAt(x, ml) {
                var y = -2.0
                while y <= 0 {
                    let f = (x / 0.36).truncatingRemainder(dividingBy: 1)
                    let frac = f < 0 ? f + 1 : f
                    mouthPts.append(MouthP(x: Float(x), y: Float(ml + y), dy: Float(-y), z: Float(z0 - 0.7 - 0.2 * (x / D.mw) * (x / D.mw)),
                                           nx: Float(x / D.mw * 0.4), spark: Float(0.6 + rng.next() * 0.8), tooth: abs(frac - 0.5) < 0.42))
                    y += 0.35 / D.s
                }
            }
            x += 0.4 / D.s
        }
    }

    func draw(_ F0: VisFrame, _ R: VisRaster, _ tint: VisColor) {
        fxState.update(mask: F0.fx, dt: F0.dt)
        let F = fxClock.advance(F0, fxState)   // half speed / tape stop ralentissent la scène
        face.update(F)
        face.applyFx(fxState, beat: fxClock.beat, tape: fxClock.tape, time: F0.t, tempo: post.tempoHint)
        if F.hitKick { flash = 1; scat = 1 }
        flash *= exp(-F.dt * 9)
        scat *= exp(-F.dt * 5)
        let t = F.t
        let W = Double(w), H = Double(h)
        let cx = Float(W / 2), cy = Float(H * 0.47), sc = Float(W * 0.05 * (1 + 0.008 * sin(t * 0.9)))   // respiration à peine visible
        let pitch: Float = 0.06, cp = cos(pitch), sp = sin(pitch)
        let ll = (0.3 * 0.3 + 0.4 * 0.4 + 0.87 * 0.87).squareRoot()
        let L0 = Float(-0.3 / ll), L1 = Float(0.4 / ll), L2 = Float(0.87 / ll)
        let gain = Float(1.35 + 0.6 * F.level + 0.35 * flash), twk = Float(F.hat * 0.5)
        let rg = face.rig
        let eyeOpen = rg["open"]!, brow = rg["brow"]!, browIn = rg["browIn"]!, cheek = rg["cheek"]!
        let corner = rg["corner"]!, lipUp = rg["lipUp"]!, puff = rg["puff"]!
        let jaw = Float(face.jaw), jawD = Float(face.jaw * 1.5), pucker = Float(face.pucker), wide = Float(face.wide)
        let lidD = [Float(1.1 * eyeOpen[0]), Float(1.1 * eyeOpen[1])]
        let openF = [Float(eyeOpen[0]), Float(eyeOpen[1])], browF = [Float(brow[0]), Float(brow[1])], biF = [Float(browIn[0]), Float(browIn[1])]
        let chF = [Float(cheek[0]), Float(cheek[1])], coF = [Float(corner[0]), Float(corner[1])]
        let luF = [Float(lipUp[0]), Float(lipUp[1])], puF = [Float(puff[0]), Float(puff[1])]
        let invCell = Float(1 / cell)
        let gw = self.gw, gh = self.gh
        let ft = Float(t), scatF = Float(scat)

        for i in 0..<sum.count { sum[i] = 0; cnt[i] = 0 }
        sum.withUnsafeMutableBufferPointer { S in
            cnt.withUnsafeMutableBufferPointer { N in
                @inline(__always) func put(_ x: Float, _ y: Float, _ z: Float, _ nx: Float, _ ny: Float, _ nz: Float,
                                           _ b0: Float, _ spark: Float, _ seed: Float) {
                    let yy = y * cp - z * sp, zz = y * sp + z * cp, kk = 30 / (30 - zz)
                    let X = cx + x * sc * kk, Y = cy - yy * sc * kk
                    let l = max(0, nx * L0 + ny * L1 + nz * L2)
                    var b = b0 * (0.1 + 0.9 * powf(l, 2.2))
                    b *= gain * spark * (1 + twk * (seed - 0.5) * 2)
                    if !(b > 0.004) { return }
                    let gxf = X * invCell, gyf = Y * invCell
                    if !(gxf >= 0 && gyf >= 0) { return }
                    let gx = Int(gxf), gy = Int(gyf)
                    if gx >= gw || gy >= gh { return }
                    let i = gy * gw + gx
                    S[i] += b
                    if N[i] < 65000 { N[i] += 1 }
                }
                // peau
                pts.withUnsafeBufferPointer { PB in
                    for p in PB {
                        let s = Int(p.side), sg: Float = s == 1 ? 1 : -1, bi = biF[s]
                        var dx: Float = bi < 0 ? sg * 0.45 * bi * p.browIn : 0
                        dx += sg * (0.55 * coF[s] + 0.6 * wide) * p.corner
                        dx -= p.x * 0.6 * pucker * p.lips
                        dx += sg * 0.7 * puF[s] * p.puff
                        var dy: Float = browF[s] * p.brow + bi * 0.6 * p.browIn
                        dy += chF[s] * 0.9 * p.cheek + chF[s] * 0.4 * p.low + coF[s] * 0.8 * p.corner
                        dy += lidD[s] * p.fold - jawD * p.jw + jaw * 0.15 * p.ulip
                        dy += luF[s] * 0.6 * p.lipUp + luF[s] * 0.35 * p.nose + chF[s] * 0.2 * p.nose
                        var dz: Float = chF[s] * 0.5 * p.cheek - jaw * 0.5 * p.jw + puF[s] * 1.8 * p.puff
                        dz += pucker * 1.7 * p.lips + luF[s] * 0.15 * p.lipUp
                        // poussière du bord : flotte lentement, s'écarte un peu sur le kick
                        var fl: Float = 0
                        if p.loose > 0.001 { fl = p.loose * (0.25 * sin(ft * 0.7 + p.seed * 40) + scatF * 0.8 * p.seed) }
                        let b = p.b0 * (1 - 0.35 * min(1, openF[s]) * p.fold)
                        put(p.x + dx + p.ca * fl, p.y + dy + p.sa * fl, p.z + dz, p.nx, p.ny, p.nz, b, p.spark, p.seed)
                    }
                }
                // yeux
                let glow = face.isDrop
                let gxr = Float(face.gx), gyr = Float(face.gy)
                for q in balls {
                    let s = Int(q.side)
                    let o = lidD[s] * (1 - min(1, q.u * q.u)), top = q.ly + o, bot = q.ly + 0.4 * chF[s] * (1 - q.u * q.u)
                    if q.y > top || q.y < bot || o < 0.03 { continue }
                    let e = eyes[s]
                    let ix = q.x - (Float(e[0]) + gxr * Float(e[2]) * 0.5), iy = q.y - (q.ly + 0.42 + gyr * 0.2)
                    let ir = (ix * ix + iy * iy).squareRoot()
                    var b: Float = 0.42                                                   // blanc de l'œil
                    if ir < 0.42 { b = 0.22 + 0.15 * sin(atan2(iy, ix) * 14 + q.seed) }  // iris
                    if ir < 0.17 { b = glow ? 3.5 : 0.02 }                              // pupille, allumée au drop
                    if ir < 0.42 && glow { b += 1.2 * (1 - ir / 0.42) }
                    let edge = min(1, (top - q.y) / 0.12, (q.y - bot) / 0.12)
                    put(q.x, q.y + chF[s] * 0.1, q.z, q.nx, q.ny, 1, b * (0.4 + 0.6 * edge), q.spark, q.seed)
                }
                // bouche
                if jawD > 0.05 {
                    let mwF = Float(mw)
                    for m in mouthPts {
                        let u = m.x / mwF, gap = jawD * (1 - 0.6 * u * u) * (1 - 0.5 * pucker)
                        if m.dy > gap { continue }
                        let b: Float = m.dy < 0.32 && m.tooth ? 0.3 : 0.04 + 0.08 * (m.dy / max(0.1, gap))
                        put(m.x * (1 - 0.45 * pucker + 0.2 * wide), m.y + jaw * 0.075, m.z - jaw * 0.3, m.nx, 0.2, 1, b, m.spark, 0.5)
                    }
                }
            }
        }
        // niveaux quantifiés comme un capteur, puis réactions aux fx sur la grille
        for i in 0..<V.count {
            let n = cnt[i]
            V[i] = n == 0 ? 0 : (min(1.4, sum[i] / Float(n) * 1.25) * 6).rounded() / 6
        }
        post.tempoHint = F0.tempo
        post.run(&V, dt: F0.dt, T: F0.t, beat: fxClock.beat, fx: fxState, tape: fxClock.tape)
        // grille de points ronds ; hautes lumières vers le blanc ; bitcrush = gros blocs carrés
        R.clear()
        let k = post.crush
        let r = cell * 0.36
        var gy = 0
        while gy < gh {
            var gx = 0
            while gx < gw {
                var v: Double
                if k == 1 {
                    v = Double(V[gy * gw + gx])
                } else {
                    var s: Float = 0, m = 0
                    for a in 0..<k where gy + a < gh { for b in 0..<k where gx + b < gw { s += V[(gy + a) * gw + gx + b]; m += 1 } }
                    v = (Double(s / Float(max(1, m))) * 3).rounded() / 3
                }
                if v > 0.02 {
                    let hi = max(0, v - 0.75)
                    let col = VisColor(min(255, tint.r * v + 255 * hi), min(255, tint.g * v + 255 * hi), min(255, tint.b * v + 255 * hi))
                    if k == 1 {
                        R.disc(Double(gx) * cell + cell / 2, Double(gy) * cell + cell / 2, r, col)
                    } else {
                        R.fillRect(Double(gx) * cell + 1, Double(gy) * cell + 1, Double(k) * cell - 3, Double(k) * cell - 3, col, 1)
                    }
                }
                gx += k
            }
            gy += k
        }
        R.grain(0.12)
    }
}
