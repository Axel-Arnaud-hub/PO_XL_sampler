import Foundation

/// Un visualiseur : dessine une image dans la toile à partir de l'analyse du son.
protocol VisScene: AnyObject {
    func draw(_ F: VisFrame, _ R: VisRaster, _ tint: VisColor)
}

/// Les visualiseurs disponibles (choix gardé dans les préférences).
enum VisKind: String, CaseIterable, Identifiable {
    case face, hands, mascot, giant, sun, ghost
    var id: String { rawValue }

    func make(w: Int, h: Int, core: OpaquePointer) -> VisScene {
        make(w: w, h: h) {
            MascotInput(step: Int(sc_get_step(core)), playing: sc_is_playing(core) != 0, fx: Int(sc_get_active_fx(core)))
        }
    }

    /// `mascot` : d'où la mascotte lit le pas, la lecture et les fx (utilisé seulement par .mascot).
    func make(w: Int, h: Int, mascot: @escaping () -> MascotInput) -> VisScene {
        switch self {
        case .face: return VisFaceScanScene(w: w, h: h)
        case .hands: return VisHandsScene(w: w, h: h)
        case .mascot: return VisMascotScene(w: w, h: h, input: mascot)
        case .giant: return VisGiantScene(w: w, h: h)
        case .sun: return VisSunScene(w: w, h: h)
        case .ghost: return VisGhostScene(w: w, h: h)
        }
    }
}

/// Repère le drop sans seuil fixe : énergie lissée proche de son maximum récent.
struct DropDetector {
    private var energy = 0.0, emax = 0.4
    mutating func update(_ F: VisFrame) -> Bool {
        energy += (F.level - energy) * (1 - exp(-F.dt / 1.2))
        emax = max(energy, 0.15, emax * exp(-F.dt / 40))
        return energy > emax * 0.82 && energy > 0.08
    }
}

/// « L · Sleeping giant » : un visage géant couché dans l'eau, de nuit, une minuscule silhouette
/// devant. Il respire avec la basse, chaque kick fait trembler l'eau, le clap fait frémir les
/// paupières, et sur le drop un œil s'entrouvre.
final class VisGiantScene: VisScene {
    private let w: Double, h: Double
    private let pts: [FacePoint]
    private var openAmt = 0.0, flick = 0.0
    private var ripples: [(r: Double, a: Double)] = []
    private var drop = DropDetector()

    init(w: Int, h: Int) {
        self.w = Double(w)
        self.h = Double(h)
        pts = ProceduralFace.build(step: 0.012, jaw: 0)
    }

    func draw(_ F: VisFrame, _ R: VisRaster, _ rgb: VisColor) {
        let W = w, H = h, t = F.t, water = H * 0.7, k = R.k
        if F.hitKick { ripples.append((r: 0, a: 1)) }
        if F.hitSnare { flick = 1 }
        flick *= exp(-F.dt * 10)
        let isDrop = drop.update(F)
        openAmt += ((isDrop ? 1 : 0) - openAmt) * 0.02
        R.fade(VisColor(4, 0, 0), 0.35 + 0.3 * (1 - F.kick))
        // visage couché : le masque tourné de 90° (profil vers le ciel)
        let breath = 1 + 0.03 * F.low + 0.01 * sin(t * 0.8)
        let cx = W * 0.52, cy = water - H * 0.06, sc = W * 0.62 * breath
        let rot = (1.35 + 0.02 * sin(t * 0.3), 0.0, -Double.pi / 2 + 0.05 * F.kick * sin(t * 40))
        let L = (0.1, -1.0, 0.35), ll = (0.1 * 0.1 + 1 + 0.35 * 0.35).squareRoot()
        let glow = 0.45 + 0.55 * F.kick + 0.2 * F.sub
        let size = 2.6 * k
        for p in pts {
            let (X, Y, _, _) = ProceduralFace.project(p, rot, cx, cy, sc, 0)
            if Y > water + 4 * k { continue }
            var b = max(0.03, (p.nx * L.0 + p.ny * L.1 + p.nz * L.2) / ll) * glow
            if p.lid > 0.4 {
                let lidOpen = openAmt * (p.x > 0 ? 1 : 0.2) + flick * 0.3
                b = lidOpen > 0.15 ? 2 * lidOpen : b * 0.3
            }
            R.fillRect(X, Y, size, size, VisColor(rgb.r, rgb.g * b, rgb.b * b), min(1, b))
        }
        // l'eau : reflets étirés en traits horizontaux, ondes du kick
        for i in ripples.indices {
            ripples[i].r += F.dt * 600 * k
            ripples[i].a *= exp(-F.dt * 1.6)
        }
        ripples.removeAll { $0.a <= 0.05 }
        R.fillRect(0, water, W, H - water, VisColor(8, 0, 0), 0.85)
        var y = water + 6 * k
        while y < H {
            let d = (y - water) / (H - water)
            var rip = 0.0
            for r in ripples { rip += r.a * max(0, 1 - abs((y - water) * 3 - r.r) / (60 * k)) }
            for j in 0..<4 {
                let jj = Double(j)
                let x = (sin(y / k * 13.1 + jj * 7 + t * (0.6 + jj * 0.2)) * 0.5 + 0.5) * W
                let len = (30 + 120 * (1 - d) * (0.5 + F.low)) * k
                R.fillRect(x - len / 2 + sin(t * 2 + y) * 6 * k * F.mid, y, len, 2 * k, rgb,
                           (0.08 + 0.4 * rip + 0.15 * F.kick) * (1 - d * 0.6))
            }
            y += 7 * k
        }
        // la petite silhouette
        let fx = W * 0.46, fy = water + 8 * k, sway = sin(t * 2) * 1.5 * k
        let pale = VisColor(230, 220, 200), pa = 0.7 + 0.3 * F.hat
        R.fillRect(fx + sway, fy - 26 * k, 6 * k, 6 * k, pale, pa)
        R.fillRect(fx - 2 * k + sway, fy - 19 * k, 10 * k, 14 * k, pale, pa)
        R.fillRect(fx + sway, fy - 5 * k, 3 * k, 6 * k, pale, pa)
        R.fillRect(fx + 4 * k + sway, fy - 5 * k, 3 * k, 6 * k, pale, pa)
        R.fillRect(fx - 4 * k, fy + 3 * k, 16 * k, 2 * k, rgb, 0.25)
        R.grain(0.3)
    }
}

/// « M · Sun face » : un soleil au visage endormi. Le sub gonfle le halo, chaque kick fait pulser
/// la lumière, le clap crispe le visage, les hats font jaillir la couronne, le drop ouvre les yeux.
final class VisSunScene: VisScene {
    private let w: Double, h: Double
    private var pts: [FacePoint]
    private var built = 0.0, lastBuild = -1.0
    private var flares: [(a: Double, r: Double, v: Double, l: Double)] = []
    private var eyes = 0.0, wince = 0.0
    private var drop = DropDetector()

    init(w: Int, h: Int) {
        self.w = Double(w)
        self.h = Double(h)
        pts = ProceduralFace.build(step: 0.016, jaw: 0)
    }

    func draw(_ F: VisFrame, _ R: VisRaster, _ rgb: VisColor) {
        let W = w, H = h, k = R.k, cx = W / 2, cy = H * 0.48
        let Rad = W * (0.36 + 0.03 * F.sub + 0.025 * F.kick)
        // la bouche suit la basse (reconstruction limitée à ~7 fois par seconde)
        if abs(F.low * 0.5 - built) > 0.08 && F.t - lastBuild > 0.15 {
            built = F.low * 0.5
            lastBuild = F.t
            pts = ProceduralFace.build(step: 0.016, jaw: built)
        }
        if F.hitHat { for _ in 0..<3 { flares.append((a: Double.random(in: 0..<6.28), r: Rad, v: Double.random(in: 300..<800) * k, l: 1)) } }
        if F.hitSnare { wince = 1 }
        wince *= exp(-F.dt * 8)
        let isDrop = drop.update(F)
        eyes += ((isDrop ? 1 : 0) - eyes) * 0.03
        R.fade(VisColor(0, 0, 0), 0.5)
        // halo
        R.radial(cx, cy, Rad * 0.9, Rad * (1.6 + 0.8 * F.sub),
                 [VisStop(0, rgb, 0.35 + 0.4 * F.kick), VisStop(1, VisColor(0, 0, 0), 0)])
        // sphère (lumière décentrée vers le haut)
        let jx = Double.random(in: -4...4) * k * wince
        R.radial(cx + jx, cy, Rad * 0.05, Rad,
                 [VisStop(0, VisColor(255, 225 + 30 * F.kick, 90), 1), VisStop(0.55, rgb, 1),
                  VisStop(1, VisColor(rgb.r * 0.8, rgb.g * 0.35, rgb.b * 0.2), 1)],
                 focus: (cx + jx, cy - Rad * 0.35), clip: Rad)
        // visage en relief : ombres et lumières des traits seulement
        let L = (0.0, -0.8, 0.6)
        let s3 = 3 * k
        for p in pts {
            let base = max(0, 1 - (p.x / 0.8) * (p.x / 0.8) - (p.y / 1.12) * (p.y / 1.12)).squareRoot() * 0.85
            let relief = p.z - base
            if abs(relief) < 0.012 && p.lid < 0.4 { continue }
            let X = cx + p.x * Rad * 0.55, Y = cy + Rad * 0.12 + p.y * Rad * 0.55
            let shade = p.nx * L.0 + p.ny * L.1 + p.nz * L.2
            if p.lid > 0.4 {
                if eyes > 0.2 { R.fillRect(X, Y, s3, s3, VisColor(255, 255, 220), eyes) }
                else { R.fillRect(X, Y, s3, 2 * k, VisColor(150, 40, 0), 0.35 + 0.3 * wince) }
                continue
            }
            if shade > 0.75 { R.fillRect(X, Y, s3, s3, VisColor(255, 240, 140), 0.08 + 0.1 * F.kick) }
            else { R.fillRect(X, Y, s3, s3, VisColor(170, 40, 0), 0.07 + 0.1 * wince) }
        }
        // couronne
        for i in flares.indices {
            flares[i].r += flares[i].v * F.dt
            flares[i].l *= exp(-F.dt * 3)
            let f = flares[i]
            R.line(cx + cos(f.a) * (f.r - 40 * k), cy + sin(f.a) * (f.r - 40 * k), cx + cos(f.a) * f.r, cy + sin(f.a) * f.r,
                   2 * k, rgb, f.l * 0.8)
        }
        flares.removeAll { $0.l <= 0.05 }
        R.grain(0.22 + 0.3 * wince)
    }
}

/// « N · Ghost & void » : un visage pâle sous un disque noir (éclipse), dans la brume et le grain.
/// Chaque kick le fait bouger avec un flou de mouvement comme une photo de nuit, le clap le
/// dédouble, la basse fait respirer l'éclipse, les aigus font scintiller des poussières.
final class VisGhostScene: VisScene {
    private let w: Double, h: Double
    private let pts: [FacePoint]
    private var smear = 0.0, dir = 1.0, ghost = 0.0

    init(w: Int, h: Int) {
        self.w = Double(w)
        self.h = Double(h)
        pts = ProceduralFace.build(step: 0.014, jaw: 0)
    }

    func draw(_ F: VisFrame, _ R: VisRaster, _ rgb: VisColor) {
        let W = w, H = h, t = F.t, k = R.k
        if F.hitKick { smear = 1; dir = -dir }
        if F.hitSnare { ghost = 1 }
        smear *= exp(-F.dt * 5)
        ghost *= exp(-F.dt * 6)
        R.fade(VisColor(6, 3, 10), 0.25 + 0.4 * (1 - smear))
        // brume colorée
        R.radial(W / 2, H * 0.5, 10 * k, H * 0.7, [VisStop(0, rgb, 0.10 + 0.12 * F.mid), VisStop(1, VisColor(0, 0, 0), 0)],
                 focus: (W / 2, H * 0.45))
        // éclipse
        let er = W * (0.3 + 0.05 * F.sub), ex = W / 2, ey = H * 0.3
        R.radial(ex, ey, er * 0.7, er * (1.25 + 0.3 * F.low),
                 [VisStop(0, VisColor(0, 0, 0), 1), VisStop(0.75, VisColor(0, 0, 0), 0.85), VisStop(1, VisColor(0, 0, 0), 0)],
                 clip: er * 1.3 + 0.3 * F.low * er)
        // visage + flou de mouvement : plusieurs passes décalées dans la direction du coup
        let cx = W / 2, cy = H * 0.55, sc = W * 0.2 * (1 + 0.04 * F.kick)
        let rot = (sin(t * 0.25) * 0.3, 0.1, sin(t * 0.2) * 0.06)
        let passes = 1 + Int((smear * 10).rounded())
        let L = (-0.3, -0.5, 0.8)
        let s2 = 2 * k
        for s in 0..<passes {
            let off = dir * Double(s) * 14 * k * smear
            let a = s == 0 ? 1 : 0.35 / Double(passes) * Double(passes - s)
            for p in pts {
                let (X, Y, _, _) = ProceduralFace.project(p, rot, cx + off, cy, sc, 0)
                var b = max(0.1, p.nx * L.0 + p.ny * L.1 + p.nz * L.2) * a
                if p.lid > 0.4 { b *= 0.3 }
                R.fillRect(X, Y, s2, s2, VisColor(225 + 30 * b, 220 + 30 * b, 255), min(1, b))
            }
        }
        if ghost > 0.05 {
            let grot = (rot.0 + 0.5, rot.1, rot.2)
            for p in pts {
                if Bool.random() { continue }
                let (X, Y, _, _) = ProceduralFace.project(p, grot, cx + 60 * k * ghost, cy - 20 * k, sc * 1.15, 0)
                R.fillRect(X, Y, s2, s2, rgb, 0.8 * ghost * 0.6)
            }
        }
        // halo autour du visage
        R.radial(cx, cy, sc * 0.6, sc * 2.4, [VisStop(0, VisColor(220, 230, 255), 0.08 + 0.15 * F.kick), VisStop(1, VisColor(0, 0, 0), 0)])
        // poussières (aigus)
        for _ in 0..<Int(40 * F.high) { R.fillRect(Double.random(in: 0..<W), Double.random(in: 0..<H), s2, s2, rgb, 0.6) }
        R.grain(0.35)
    }
}
