import CoreGraphics
import Foundation

/// Couleur 0..255 par canal.
struct VisColor {
    var r: Double
    var g: Double
    var b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    func scaled(_ k: Double) -> VisColor { VisColor(r * k, g * k, b * k) }
}

/// Arrêt de dégradé : position 0..1, couleur, opacité.
struct VisStop {
    var pos: Double
    var color: VisColor
    var alpha: Double
    init(_ pos: Double, _ color: VisColor, _ alpha: Double) { self.pos = pos; self.color = color; self.alpha = alpha }
}

/// Petite toile logicielle RVB (8 bits, mémoire R G B X) : rectangles avec opacité, dégradés
/// radiaux, traits, grain. Même vocabulaire que le canvas 2D des prototypes, en plus rapide
/// pour des dizaines de milliers de points par image.
final class VisRaster {
    let w: Int
    let h: Int
    /// Échelle par rapport aux prototypes (dessinés sur 780 px de large).
    let k: Double
    let px: UnsafeMutablePointer<UInt8>
    private let ctx: CGContext
    private let noise: [UInt8]

    init(w: Int, h: Int) {
        self.w = max(16, w)
        self.h = max(16, h)
        k = Double(self.w) / 780
        let count = self.w * self.h * 4
        px = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        px.initialize(repeating: 0, count: count)
        ctx = CGContext(data: px, width: self.w, height: self.h, bitsPerComponent: 8, bytesPerRow: self.w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        var g = SystemRandomNumberGenerator()
        noise = (0..<65536).map { _ in UInt8.random(in: 0...255, using: &g) }
    }

    deinit { px.deallocate() }

    func image() -> CGImage? { ctx.makeImage() }

    /// Rectangle plein avec opacité (mode « source-over »).
    func fillRect(_ x: Double, _ y: Double, _ rw: Double, _ rh: Double, _ c: VisColor, _ a: Double) {
        guard a > 0.002, x.isFinite, y.isFinite, rw.isFinite, rh.isFinite else { return }
        let W = Double(w), H = Double(h)
        let x0 = Int(max(0, min(W, x.rounded(.down)))), x1 = Int(max(0, min(W, (x + rw).rounded(.up))))
        let y0 = Int(max(0, min(H, y.rounded(.down)))), y1 = Int(max(0, min(H, (y + rh).rounded(.up))))
        if x0 >= x1 || y0 >= y1 { return }
        let aa = min(1, a)
        let keep = Int((1 - aa) * 256)
        let ar = Int(max(0, min(255, c.r)) * aa), ag = Int(max(0, min(255, c.g)) * aa), ab = Int(max(0, min(255, c.b)) * aa)
        for yy in y0..<y1 {
            var o = (yy * w + x0) * 4
            for _ in x0..<x1 {
                px[o] = UInt8(min(255, (Int(px[o]) * keep) >> 8 + ar))
                px[o + 1] = UInt8(min(255, (Int(px[o + 1]) * keep) >> 8 + ag))
                px[o + 2] = UInt8(min(255, (Int(px[o + 2]) * keep) >> 8 + ab))
                o += 4
            }
        }
    }

    /// Image entièrement noire.
    func clear() {
        memset(px, 0, w * h * 4)
    }

    /// Carré plein opaque aux coordonnées entières (points tramés).
    func square(_ x: Int, _ y: Int, _ size: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(w, x + size), y1 = min(h, y + size)
        if x0 >= x1 || y0 >= y1 { return }
        for yy in y0..<y1 {
            var o = (yy * w + x0) * 4
            for _ in x0..<x1 {
                px[o] = r
                px[o + 1] = g
                px[o + 2] = b
                o += 4
            }
        }
    }

    /// Disque lissé (bord anticrénelé), ajouté à l'image.
    func disc(_ cx: Double, _ cy: Double, _ r: Double, _ c: VisColor) {
        guard r > 0, cx.isFinite, cy.isFinite else { return }
        let x0 = max(0, Int((cx - r - 1).rounded(.down))), x1 = min(w - 1, Int((cx + r + 1).rounded(.up)))
        let y0 = max(0, Int((cy - r - 1).rounded(.down))), y1 = min(h - 1, Int((cy + r + 1).rounded(.up)))
        if x0 > x1 || y0 > y1 { return }
        for yy in y0...y1 {
            let dy = Double(yy) + 0.5 - cy
            for xx in x0...x1 {
                let dx = Double(xx) + 0.5 - cx
                let cov = r + 0.5 - (dx * dx + dy * dy).squareRoot()
                if cov <= 0 { continue }
                let a = min(1, cov)
                let o = (yy * w + xx) * 4
                px[o] = UInt8(min(255, Double(px[o]) + c.r * a))
                px[o + 1] = UInt8(min(255, Double(px[o + 1]) + c.g * a))
                px[o + 2] = UInt8(min(255, Double(px[o + 2]) + c.b * a))
            }
        }
    }

    /// Voile sur toute l'image (traînées : on n'efface pas tout à chaque image).
    func fade(_ c: VisColor, _ a: Double) { fillRect(0, 0, Double(w), Double(h), c, a) }

    /// Dégradé radial centré en (cx, cy) entre r0 et r1 ; la distance est mesurée depuis le foyer
    /// (fx, fy) s'il est donné. Avec clip, le disque de rayon clip est rempli (couleur du dernier
    /// arrêt au-delà de r1) ; sans clip, seul le disque r1 est peint.
    func radial(_ cx: Double, _ cy: Double, _ r0: Double, _ r1: Double, _ stops: [VisStop],
                focus: (Double, Double)? = nil, clip: Double? = nil) {
        guard r1 > r0, cx.isFinite, cy.isFinite, !stops.isEmpty else { return }
        // table de 256 couleurs prémultipliées
        var lr = [Int](repeating: 0, count: 256), lg = lr, lb = lr, la = lr
        for i in 0..<256 {
            let t = Double(i) / 255
            var s0 = stops[0], s1 = stops[stops.count - 1]
            for j in 0..<(stops.count - 1) where t >= stops[j].pos && t <= stops[j + 1].pos { s0 = stops[j]; s1 = stops[j + 1]; break }
            let u = s1.pos > s0.pos ? max(0, min(1, (t - s0.pos) / (s1.pos - s0.pos))) : 0
            let a = s0.alpha + (s1.alpha - s0.alpha) * u
            la[i] = Int((1 - max(0, min(1, a))) * 256)
            lr[i] = Int(max(0, min(255, s0.color.r + (s1.color.r - s0.color.r) * u)) * a)
            lg[i] = Int(max(0, min(255, s0.color.g + (s1.color.g - s0.color.g) * u)) * a)
            lb[i] = Int(max(0, min(255, s0.color.b + (s1.color.b - s0.color.b) * u)) * a)
        }
        let R = clip ?? r1
        let fx = focus?.0 ?? cx, fy = focus?.1 ?? cy
        guard R.isFinite, R > 0 else { return }
        let W = Double(w), H = Double(h)
        let x0 = Int(max(0, min(W, cx - R))), x1 = Int(max(0, min(W, cx + R + 1)))
        let y0 = Int(max(0, min(H, cy - R))), y1 = Int(max(0, min(H, cy + R + 1)))
        if x0 >= x1 || y0 >= y1 { return }
        let R2 = R * R, inv = 255 / (r1 - r0)
        for yy in y0..<y1 {
            let dy = Double(yy) - cy, fdy = Double(yy) - fy
            var o = (yy * w + x0) * 4
            for xx in x0..<x1 {
                let dx = Double(xx) - cx
                if dx * dx + dy * dy <= R2 {
                    let fdx = Double(xx) - fx
                    let d = (fdx * fdx + fdy * fdy).squareRoot()
                    let i = max(0, min(255, Int((d - r0) * inv)))
                    let keep = la[i]
                    if keep < 256 {
                        px[o] = UInt8(min(255, (Int(px[o]) * keep) >> 8 + lr[i]))
                        px[o + 1] = UInt8(min(255, (Int(px[o + 1]) * keep) >> 8 + lg[i]))
                        px[o + 2] = UInt8(min(255, (Int(px[o + 2]) * keep) >> 8 + lb[i]))
                    }
                }
                o += 4
            }
        }
    }

    /// Trait épais (petits carrés le long du segment).
    func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ width: Double, _ c: VisColor, _ a: Double) {
        let n = max(1, Int(max(abs(x1 - x0), abs(y1 - y0)) / max(1, width * 0.7)))
        for i in 0...n {
            let t = Double(i) / Double(n)
            fillRect(x0 + (x1 - x0) * t - width / 2, y0 + (y1 - y0) * t - width / 2, width, width, c, a)
        }
    }

    /// Grain de pellicule : module la lumière existante (le noir reste noir, comme un « overlay »).
    func grain(_ amount: Double) {
        guard amount > 0.005 else { return }
        let amt = Int(min(1, amount) * 256)
        let ox = Int.random(in: 0..<256), oy = Int.random(in: 0..<256)
        noise.withUnsafeBufferPointer { nz in
            for yy in 0..<h {
                let row = ((yy + oy) & 255) << 8
                var o = yy * w * 4
                for xx in 0..<w {
                    let r = Int(px[o]), g = Int(px[o + 1]), b = Int(px[o + 2])
                    if r | g | b != 0 {
                        let m = 256 + (((Int(nz[row + ((xx + ox) & 255)]) - 128) * amt) >> 7)
                        px[o] = UInt8(max(0, min(255, (r * m) >> 8)))
                        px[o + 1] = UInt8(max(0, min(255, (g * m) >> 8)))
                        px[o + 2] = UInt8(max(0, min(255, (b * m) >> 8)))
                    }
                    o += 4
                }
            }
        }
    }

    /// Lignes de balayage du capteur : une ligne sur 4 assombrie.
    func scanlines(every: Int, darken: Double) {
        let keep = Int((1 - darken) * 256)
        var yy = 0
        while yy < h {
            var o = yy * w * 4
            for _ in 0..<w {
                px[o] = UInt8((Int(px[o]) * keep) >> 8)
                px[o + 1] = UInt8((Int(px[o + 1]) * keep) >> 8)
                px[o + 2] = UInt8((Int(px[o + 2]) * keep) >> 8)
                o += 4
            }
            yy += max(2, every)
        }
    }
}
