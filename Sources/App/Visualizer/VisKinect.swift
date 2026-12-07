import Foundation

/// « K2 · Kinect face » : un vrai visage en nuage de points (façon capture Kinect), animé par
/// un rig d'expressions. Humeur tenue une mesure (cri, grand sourire, triste, rictus…),
/// et par-dessus : clap = tic d'un côté (joue + œil, rictus, clin d'œil, sursaut), hats =
/// sourcils, basse = mâchoire, kick = regard qui saute, drop = yeux grands ouverts qui brillent.
final class VisKinectScene: VisScene {
    private struct P {
        var x, y, z, nx, ny, nz, ao, edge, seed, jw, ulip: Double
        var brow, browIn, cheek, corner, lipUp, nose, lips, puff, fold, low: Double
        var side: Int
        var row: Int
    }
    private struct Ball { var x, y, z, nx, ny, nz, u, ly, seed: Double; var side: Int }
    private struct MouthP { var x, y, dy, z, nx, ny, nz: Double; var tooth: Bool }

    private struct Mood {
        var eyeOpen = [0.0, 0.0], brow = [0.0, 0.0], browIn = [0.0, 0.0], cheek = [0.0, 0.0]
        var corner = [0.0, 0.0], lipUp = [0.0, 0.0], puff = [0.0, 0.0]
        var jaw = 0.0, pucker = 0.0, wide = 0.0
    }

    private static let moods: [String: Mood] = {
        var m: [String: Mood] = [:]
        m["sleep"] = Mood()
        m["calm"] = Mood(eyeOpen: [0.35, 0.35], brow: [0.2, 0.2])
        m["surprise"] = Mood(eyeOpen: [1.2, 1.2], brow: [1.3, 1.3], browIn: [0.4, 0.4], jaw: 0.6)
        m["sad"] = Mood(eyeOpen: [0.45, 0.45], brow: [-0.2, -0.2], browIn: [1.3, 1.3], corner: [-1.1, -1.1])
        m["scream"] = Mood(eyeOpen: [1.2, 1.2], brow: [1.2, 1.2], browIn: [0.6, 0.6], lipUp: [0.6, 0.6], jaw: 1.25, wide: 0.6)
        m["grin"] = Mood(eyeOpen: [0.25, 0.25], cheek: [0.8, 0.8], corner: [1.3, 1.3], jaw: 0.25, wide: 1)
        m["rock"] = Mood(eyeOpen: [1.0, 0.25], brow: [1.5, -0.3], browIn: [0, -1.0], cheek: [0, 0.5], corner: [0, 1.0])
        m["snarl"] = Mood(eyeOpen: [0.3, 0.3], browIn: [-1.3, -1.3], cheek: [0.6, 0.6], corner: [-0.4, -0.4], lipUp: [1.3, 1.3], jaw: 0.25)
        m["puff"] = Mood(eyeOpen: [1.1, 1.1], brow: [0.8, 0.8], puff: [1.3, 1.3], pucker: 0.4)
        m["kiss"] = Mood(eyeOpen: [0.2, 0.2], brow: [0.6, 0.6], cheek: [0.2, 0.2], pucker: 1.3)
        m["wince"] = Mood(browIn: [-1.0, -1.0], cheek: [1.1, 1.1], corner: [-0.5, -0.5], jaw: 0.2, wide: 0.7)
        return m
    }()

    private let w: Int, h: Int, k: Double
    private var pts: [P] = []
    private var balls: [Ball] = []
    private var mouthPts: [MouthP] = []
    private var mouthY = 0.0, mw = 1.0
    private var eyes: [[Double]] = [[-3, 2.6, 1.3, 0.33], [3, 2.6, 1.3, 0.33]]
    private let acc: UnsafeMutablePointer<Float>
    private let accCount: Int

    // état
    private var rot = [0.0, 0.0, 0.0], vrot = [0.0, 0.0, 0.0]
    private var burst = 0.0, flash = 0.0, sliceT = 0.0
    private var slices: [(r0: Int, n: Int, dx: Double)] = []
    private var energy = 0.0, emax = 0.4, isDrop = false
    private var jaw = 0.0, pucker = 0.0, wide = 0.0, gx = 0.0, gy = 0.0
    private var rig: [String: [Double]] = [:]
    private var tw: [String: [Double]] = [:]
    private let sided = ["brow", "browIn", "cheek", "corner", "open", "lipUp", "puff"]
    private var gaze = [0.0, 0.0], blink = 0.0, jawPop = 0.0
    private var kicks = 0, mood = "sleep", hatSide = 0

    init(w: Int, h: Int) {
        self.w = w
        self.h = h
        k = Double(w) / 780
        accCount = w * h * 3
        acc = UnsafeMutablePointer<Float>.allocate(capacity: accCount)
        acc.initialize(repeating: 0, count: accCount)
        for n in sided { rig[n] = [0, 0]; tw[n] = [0, 0] }
        build()
    }

    deinit { acc.deallocate() }

    private static func GA(_ a: Double, _ b: Double) -> Double { exp(-(a * a + b * b)) }
    private static func clamp01(_ v: Double) -> Double { v < 0 ? 0 : (v > 1 ? 1 : v) }

    private func build() {
        guard let D = RealFaceData.load() else { return }
        let W = D.W, H = D.H
        let d = RealFaceData.bytes(D.d), nxb = RealFaceData.bytes(D.nx), nyb = RealFaceData.bytes(D.ny), aob = RealFaceData.bytes(D.ao)
        guard d.count == W * H, nxb.count == W * H, nyb.count == W * H, aob.count == W * H, D.eyes.count == 2 else { return }
        mouthY = D.mouth
        mw = D.mw
        eyes = D.eyes
        let zr = D.zmax - D.zmin
        func depthAt(_ x: Double, _ y: Double) -> Double? {
            let c = Int(((x - D.x0) * D.s).rounded()), r = Int(((D.y1 - y) * D.s).rounded())
            if c < 0 || r < 0 || c >= W || r >= H || d[r * W + c] == 0 { return nil }
            return D.zmin + Double(Int(d[r * W + c]) - 1) / 254 * zr
        }
        func lashY(_ e: [Double], _ x: Double) -> Double { let u = (x - e[0]) / e[2]; return e[1] - e[3] * 0.35 - 0.25 * u * u }
        func mline(_ x: Double) -> Double { let u = x / D.mw; return D.mouth + 0.35 * u * u }
        let GA = VisKinectScene.GA, clamp01 = VisKinectScene.clamp01
        pts.reserveCapacity(40000)
        for r in 0..<H {
            for c in 0..<W {
                let i = r * W + c
                if d[i] == 0 { continue }
                let x = D.x0 + Double(c) / D.s, y = D.y1 - Double(r) / D.s
                let z = D.zmin + Double(Int(d[i]) - 1) / 254 * zr
                let n0 = (Double(nxb[i]) - 128) / 127, n1 = (Double(nyb[i]) - 128) / 127
                let n2 = max(0, 1 - n0 * n0 - n1 * n1).squareRoot()
                let ml = mline(x)
                let ax = abs(x), out = max(0, ax - D.mw * 0.9)
                let split = out > 0 ? D.mouth + 0.3 + 0.35 * out : ml
                let jw = y < split ? min(1, (split - y) / (0.3 + 2.4 * out)) * max(0, 1 - max(0, ax - 5.2) / 2.6) : 0
                let ulip = y >= ml ? GA(x / (D.mw * 1.1), (y - ml - 0.3) / 0.6) : 0
                var edge = 1.0
                for (dc, dr) in [(3, 0), (-3, 0), (0, 3), (0, -3)] {
                    let cc = c + dc, rr = r + dr
                    if cc < 0 || rr < 0 || cc >= W || rr >= H || d[rr * W + cc] == 0 { edge = 0.45 }
                }
                let side = x < 0 ? 0 : 1
                let e = D.eyes[side], sg = side == 1 ? 1.0 : -1.0, eu = (x - e[0]) / e[2], ly = lashY(e, x)
                let inEye = abs(eu) < 1.15
                let p = P(x: x, y: y, z: z, nx: n0, ny: n1, nz: n2, ao: Double(aob[i]) / 200, edge: edge,
                          seed: Double.random(in: 0..<1), jw: jw, ulip: ulip,
                          brow: GA((x - e[0] - sg * 0.2) / 1.9, (y - (e[1] + 1.45)) / 1.0),
                          browIn: GA((x - e[0] + sg * 0.9) / 1.0, (y - (e[1] + 1.2)) / 0.8),
                          cheek: GA((x - e[0] - sg * 0.4) / 1.7, (y - (e[1] - 2.0)) / 1.1),
                          corner: GA((x - sg * D.mw) / 1.0, (y - D.mouth) / 0.9),
                          lipUp: GA((x - sg * 0.9) / 1.1, (y - (D.mouth + 0.6)) / 0.5),
                          nose: GA((x - sg * 0.9) / 0.6, (y - (D.mouth + 2.6)) / 0.7),
                          lips: GA(x / (D.mw * 1.25), (y - D.mouth) / 0.8),
                          puff: GA((x - sg * 3.0) / 1.5, (y - (D.mouth + 0.4)) / 1.4),
                          fold: inEye && y >= ly - 0.02 ? (1 - min(1, eu * eu)) * clamp01(1 - (y - ly) / 1.5) : 0,
                          low: inEye && y < ly ? (1 - min(1, eu * eu)) * clamp01(1 + (y - ly) / 0.9) : 0,
                          side: side, row: r)
                pts.append(p)
            }
        }
        // globes oculaires derrière les paupières : visibles seulement dans l'ouverture
        for sd in 0..<2 {
            let e = D.eyes[sd]
            var x = e[0] - e[2]
            while x <= e[0] + e[2] {
                var y = e[1] - 0.6
                while y <= e[1] + 1.2 {
                    let ly = lashY(e, x), u = (x - e[0]) / e[2]
                    if y >= ly - 0.05, let z0 = depthAt(x, ly) {
                        balls.append(Ball(x: x, y: y, z: z0 - 0.12 - 0.25 * u * u, nx: u * 0.5, ny: (y - ly - 0.4) / 0.9 * 0.4, nz: 1,
                                          u: u, ly: ly, seed: Double.random(in: 0..<1), side: sd))
                    }
                    y += 1 / D.s * 0.8
                }
                x += 0.6 / D.s * 1.2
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
                    mouthPts.append(MouthP(x: x, y: ml + y, dy: -y, z: z0 - 0.7 - 0.2 * (x / D.mw) * (x / D.mw),
                                           nx: x / D.mw * 0.4, ny: 0.2, nz: 1, tooth: abs(frac - 0.5) < 0.42))
                    y += 0.5 / D.s
                }
            }
            x += 0.6 / D.s
        }
    }

    private func updateRig(_ F: VisFrame) {
        let dt = F.dt
        energy += (F.level - energy) * (1 - exp(-dt / 1.2))
        emax = max(energy, 0.15, emax * exp(-dt / 40))
        let ratio = energy / emax
        isDrop = ratio > 0.82 && energy > 0.08
        let drop = isDrop
        // humeur : change toutes les 4 kicks (une mesure), selon l'intensité du morceau
        if F.hitKick {
            kicks += 1
            if kicks % 4 == 1 {
                let pool = drop ? ["scream", "grin", "rock", "snarl", "puff", "kiss", "surprise", "wince"]
                    : (ratio > 0.55 ? ["surprise", "sad", "calm", "rock", "kiss"] : ["sleep", "calm", "sad"])
                var m = mood
                for _ in 0..<6 where m == mood { m = pool.randomElement() ?? "calm" }
                mood = m
            }
        }
        if ratio < 0.35 { mood = "sleep" }
        // impulsions : le clap déclenche un tic au hasard d'un côté
        if F.hitSnare {
            let s = Bool.random() ? 0 : 1, o = 1 - s
            switch Int.random(in: 0..<4) {
            case 0: tw["cheek"]![s] = 1.4; tw["corner"]![s] = 1.2; tw["browIn"]![s] = -1.2; tw["open"]![o] = 0.8   // tic joue + œil
            case 1: tw["lipUp"]![s] = 1.6; tw["cheek"]![s] = 0.7; tw["browIn"]![s] = -1                          // rictus
            case 2: tw["open"]![s] = -2; tw["cheek"]![s] = 1.2; tw["corner"]![s] = 1.4; tw["brow"]![o] = 1.2      // clin d'œil
            default: tw["brow"]![0] = 1.5; tw["brow"]![1] = 1.5; tw["open"]![0] = 1; tw["open"]![1] = 1; jawPop = 0.8 // sursaut
            }
            vrot[2] += (s == 1 ? 1 : -1) * 0.18
        }
        if F.hitHat {
            hatSide = 1 - hatSide
            tw["brow"]![hatSide] = max(tw["brow"]![hatSide], 0.9 + Double.random(in: 0..<0.5))
        }
        if F.hitKick {
            jawPop = max(jawPop, drop ? 0.6 : 0.25)
            gaze = [Double.random(in: -0.45...0.45), Double.random(in: -0.17...0.17)]
            if Double.random(in: 0..<1) < 0.12 { blink = 1 }
        }
        if Double.random(in: 0..<1) < F.high * 0.05 {
            let s = Bool.random() ? 0 : 1
            tw["cheek"]![s] = max(tw["cheek"]![s], 0.6 + Double.random(in: 0..<0.5))   // micro-tics
        }
        for n in sided {
            let decay = exp(-dt * (n == "open" ? 4 : 8))
            tw[n]![0] *= decay
            tw[n]![1] *= decay
        }
        blink *= exp(-dt * 14)
        jawPop *= exp(-dt * 9)
        let M = VisKinectScene.moods[mood] ?? Mood()
        let kk = 1 - exp(-dt * 22), kj = 1 - exp(-dt * 35)
        let bassJaw = (F.low * 1.1 + F.sub * 0.3) * (M.pucker > 0 ? 0.3 : 1)
        jaw += (min(1.6, M.jaw + bassJaw + jawPop) - jaw) * kj
        pucker += (M.pucker - pucker) * kk
        wide += (M.wide - wide) * kk
        for n in sided {
            let base: [Double]
            switch n {
            case "brow": base = M.brow
            case "browIn": base = M.browIn
            case "cheek": base = M.cheek
            case "corner": base = M.corner
            case "open": base = M.eyeOpen
            case "lipUp": base = M.lipUp
            default: base = M.puff
            }
            for s in 0..<2 {
                var v = base[s] + tw[n]![s]
                if n == "brow" { v += 0.5 * F.mid }
                if n == "open" { v = max(0, min(1.3, v - 0.8 * tw["cheek"]![s] - blink)) }
                rig[n]![s] += (v - rig[n]![s]) * kk
            }
        }
        gx += (gaze[0] - gx) * (1 - exp(-dt * 30))
        gy += (gaze[1] - gy) * (1 - exp(-dt * 30))
    }

    func draw(_ F: VisFrame, _ R: VisRaster, _ tint: VisColor) {
        updateRig(F)
        let t = F.t, W = w, H = h
        // glitch discret : petit sursaut de tête, rares tranches décalées
        if F.hitKick {
            burst = 1
            vrot[0] += Double.random(in: -0.15...0.15)
            vrot[1] += Double.random(in: -0.05...0.05)
            flash = 1
        }
        if F.hitSnare && Double.random(in: 0..<1) < 0.4 {
            slices = (0..<Int.random(in: 1...2)).map { _ in (r0: Int.random(in: 0..<230), n: Int.random(in: 2...6), dx: Double.random(in: -20...20) * k) }
            sliceT = 1
        }
        burst *= exp(-F.dt * 9)
        sliceT *= exp(-F.dt * 10)
        flash *= exp(-F.dt * 9)
        let tg = [sin(t * 0.3) * 0.35, sin(t * 0.23) * 0.1, sin(t * 0.17) * 0.05]
        for i in 0..<3 {
            vrot[i] += (tg[i] - rot[i]) * 0.04
            vrot[i] *= 0.82
            rot[i] += vrot[i]
        }
        // persistance courte du capteur
        for i in 0..<accCount { acc[i] *= 0.25 }

        let cyw = cos(rot[0]), syw = sin(rot[0]), cp = cos(rot[1]), sp = sin(rot[1]), cr = cos(rot[2]), sr = sin(rot[2])
        let cx = Double(W) / 2, cy = Double(H) * 0.46, sc = Double(W) * 0.058 * (1 + 0.04 * F.kick), push = 0.08 * F.kick
        let la = t * 0.2
        var L = (sin(la) * 0.6, 0.5, 0.65)
        let ll = (L.0 * L.0 + L.1 * L.1 + L.2 * L.2).squareRoot()
        L = (L.0 / ll, L.1 / ll, L.2 / ll)
        var rows = [Double](repeating: 0, count: 241)
        for s in slices { for r in s.r0..<min(240, s.r0 + s.n) { rows[r] = s.dx * sliceT } }
        let split = Int(((1 + 4 * sliceT + 2 * burst) * k).rounded())
        let gain = 1.8 + 0.9 * F.level + 0.6 * flash
        let dropP = F.high * 0.015
        let jawD = jaw * 1.5
        let openV = rig["open"]!, brow = rig["brow"]!, browIn = rig["browIn"]!, cheek = rig["cheek"]!
        let corner = rig["corner"]!, lipUp = rig["lipUp"]!, puff = rig["puff"]!
        let lidD = [1.1 * openV[0], 1.1 * openV[1]]
        let buf = self.acc

        @inline(__always) func splat(_ x0: Double, _ y0: Double, _ z0: Double, _ nx: Double, _ ny: Double, _ nz: Double, _ b0: Double, _ row: Int) {
            var x = x0, y = y0, z = z0
            var tt = x * cr - y * sr; y = x * sr + y * cr; x = tt
            tt = x * cyw + z * syw; z = -x * syw + z * cyw; x = tt
            tt = y * cp - z * sp; z = y * sp + z * cp; y = tt
            let kk = 30 / (30 - z - push * 30)
            let X = cx + x * sc * kk + rows[row], Y = cy - y * sc * kk
            let nX = nx * cyw + nz * syw, nZ = -nx * syw + nz * cyw
            let l = max(0, nX * L.0 + ny * L.1 + nZ * L.2)
            let rim = max(0, 1 - nZ)
            let b = b0 * ((0.1 + 0.9 * pow(l, 1.4)) + 0.35 * rim * rim * rim) * gain
            if !(b >= 0.01) || !(X >= 0 && X < Double(W) && Y >= 0 && Y < Double(H)) { return }
            let xi = Int(X), yi = Int(Y)
            if xi < split || yi < 0 || xi >= W - split - 1 || yi >= H - 1 { return }
            let fx = X - Double(xi), fy = Y - Double(yi)
            let w00 = Float((1 - fx) * (1 - fy) * b), w10 = Float(fx * (1 - fy) * b)
            let w01 = Float((1 - fx) * fy * b), w11 = Float(fx * fy * b)
            for ch in 0..<3 {
                let o = (yi * W + xi + (ch - 1) * split) * 3 + ch
                buf[o] += w00; buf[o + 3] += w10; buf[o + W * 3] += w01; buf[o + W * 3 + 3] += w11
            }
        }

        // peau
        for p in pts {
            if p.seed < dropP { continue }
            let s = p.side, sg = s == 1 ? 1.0 : -1.0, bi = browIn[s]
            let ex = burst * 0.12 * (0.4 + sin(Double(p.row) * 0.9 + p.x * 3) * 0.6)
            var dx: Double = bi < 0 ? sg * 0.45 * bi * p.browIn : 0
            dx += sg * (0.55 * corner[s] + 0.6 * wide) * p.corner
            dx -= p.x * 0.6 * pucker * p.lips
            dx += sg * 0.7 * puff[s] * p.puff
            var dy: Double = brow[s] * p.brow + bi * 0.6 * p.browIn
            dy += cheek[s] * 0.9 * p.cheek + cheek[s] * 0.4 * p.low
            dy += corner[s] * 0.8 * p.corner + lidD[s] * p.fold - jawD * p.jw + jaw * 0.15 * p.ulip
            dy += lipUp[s] * 0.6 * p.lipUp + lipUp[s] * 0.35 * p.nose + cheek[s] * 0.2 * p.nose
            var dz: Double = cheek[s] * 0.5 * p.cheek - jaw * 0.5 * p.jw
            dz += puff[s] * 1.8 * p.puff + pucker * 1.7 * p.lips + lipUp[s] * 0.15 * p.lipUp
            let b = p.ao * p.edge * (1 - 0.35 * min(1, openV[s]) * p.fold)
            splat(p.x + dx + p.nx * ex, p.y + dy + p.ny * ex, p.z + dz + p.nz * ex - 4, p.nx, p.ny, p.nz, b, p.row)
        }
        // yeux
        let glow = isDrop
        for q in balls {
            let s = q.side
            let o = lidD[s] * (1 - min(1, q.u * q.u)), top = q.ly + o, bot = q.ly + 0.4 * cheek[s] * (1 - q.u * q.u)
            if q.y > top || q.y < bot || o < 0.03 { continue }
            let e = eyes[s]
            let ix = q.x - (e[0] + gx * e[2] * 0.5), iy = q.y - (q.ly + 0.42 + gy * 0.2), ir = (ix * ix + iy * iy).squareRoot()
            var b = 0.75                                                         // blanc de l'œil
            if ir < 0.42 { b = 0.25 + 0.15 * sin(atan2(iy, ix) * 14 + q.seed) }   // iris
            if ir < 0.17 { b = glow ? 3.5 : 0.02 }                              // pupille, allumée au drop
            if ir < 0.42 && glow { b += 1.2 * (1 - ir / 0.42) }
            let edgeShade = min(1, (top - q.y) / 0.12, (q.y - bot) / 0.12)
            splat(q.x, q.y + cheek[s] * 0.1, q.z - 4, q.nx, q.ny, q.nz, b * (0.4 + 0.6 * edgeShade), 0)
        }
        // bouche
        if jawD > 0.05 {
            for m in mouthPts {
                let u = m.x / mw, gap = jawD * (1 - 0.6 * u * u) * (1 - 0.5 * pucker)
                if m.dy > gap { continue }
                let mx = m.x * (1 - 0.45 * pucker + 0.2 * wide)
                let b = m.dy < 0.32 && m.tooth ? 0.7 : 0.06 + 0.1 * (m.dy / max(0.1, gap))
                splat(mx, m.y + jaw * 0.075, m.z - jaw * 0.3 - 4, m.nx, m.ny, m.nz, b, 0)
            }
        }
        // tampon -> image, teinte de l'accent (vers le blanc dans les hautes lumières)
        let r0 = Float(tint.r / 255), g0 = Float(tint.g / 255), b0 = Float(tint.b / 255)
        let px = R.px
        let n = W * H
        for i in 0..<n {
            let a = i * 3, o = i * 4
            let rr = buf[a], gg = buf[a + 1], bb = buf[a + 2]
            px[o] = UInt8(min(255, (rr * r0 + rr * rr * 0.25) * 255))
            px[o + 1] = UInt8(min(255, (gg * g0 + gg * gg * 0.25) * 255))
            px[o + 2] = UInt8(min(255, (bb * b0 + bb * bb * 0.25) * 255))
        }
        R.scanlines(every: 4, darken: 0.18)
        R.grain(0.1 + 0.06 * F.hat)
    }
}
