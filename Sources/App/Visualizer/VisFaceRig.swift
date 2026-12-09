import Foundation

/// Rig d'expressions du visage « face » : humeur tenue une mesure (cri, grand sourire, triste,
/// rictus…), et par-dessus : clap = tic d'un côté (joue + œil, rictus, clin d'œil, sursaut),
/// hats = sourcils, basse = mâchoire, kick = regard qui saute, drop = yeux grands ouverts.
final class FaceRig {
    struct Mood {
        var eyeOpen = [0.0, 0.0], brow = [0.0, 0.0], browIn = [0.0, 0.0], cheek = [0.0, 0.0]
        var corner = [0.0, 0.0], lipUp = [0.0, 0.0], puff = [0.0, 0.0]
        var jaw = 0.0, pucker = 0.0, wide = 0.0
    }

    static let moods: [String: Mood] = {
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

    static let sided = ["brow", "browIn", "cheek", "corner", "open", "lipUp", "puff"]

    // sorties du rig
    var rig: [String: [Double]] = [:]
    var jaw = 0.0, pucker = 0.0, wide = 0.0, gx = 0.0, gy = 0.0
    private(set) var isDrop = false

    // état interne
    var tw: [String: [Double]] = [:]   // impulsions (tics), aussi forcées par les fx
    var fxGlitchStep = -1              // dernier pas de glitch traité (tic)
    private var energy = 0.0, emax = 0.4
    private var gaze = [0.0, 0.0], blink = 0.0, jawPop = 0.0
    private var kicks = 0, mood = "sleep", hatSide = 0

    init() {
        for n in FaceRig.sided { rig[n] = [0, 0]; tw[n] = [0, 0] }
    }

    func update(_ F: VisFrame) {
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
        for n in FaceRig.sided {
            let decay = exp(-dt * (n == "open" ? 4 : 8))
            tw[n]![0] *= decay
            tw[n]![1] *= decay
        }
        blink *= exp(-dt * 14)
        jawPop *= exp(-dt * 9)
        let M = FaceRig.moods[mood] ?? Mood()
        let kk = 1 - exp(-dt * 22), kj = 1 - exp(-dt * 35)
        let bassJaw = (F.low * 1.1 + F.sub * 0.3) * (M.pucker > 0 ? 0.3 : 1)
        jaw += (min(1.6, M.jaw + bassJaw + jawPop) - jaw) * kj
        pucker += (M.pucker - pucker) * kk
        wide += (M.wide - wide) * kk
        for n in FaceRig.sided {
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
}

/// Petit générateur pseudo-aléatoire rapide (construction des nuages de points, tramage).
struct VisRNG {
    private var s: UInt64
    init(_ seed: UInt64 = UInt64.random(in: 1...UInt64.max)) { s = seed | 1 }
    /// 0 ..< 1
    mutating func next() -> Double {
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        return Double(s >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}
