import Foundation

/// Point d'un visage en nuage de points : position, normale, et quelques poids d'animation.
struct FacePoint {
    var x: Double, y: Double, z: Double
    var nx: Double, ny: Double, nz: Double
    var lid: Double     // paupière (visages procéduraux)
    var row: Int
}

/// Visage procédural (masque vu de face, comme une caméra de profondeur) : ellipsoïde + traits.
/// Utilisé par les visualiseurs « giant », « sun » et « ghost ». Repère : y vers le bas.
enum ProceduralFace {
    @inline(__always) static func G(_ x: Double, _ y: Double) -> Double { exp(-(x * x + y * y)) }

    static func z(_ x: Double, _ y: Double, _ jaw: Double) -> Double? {
        let yy = y > 0.6 ? y - jaw * 0.16 * min(1, (y - 0.6) / 0.1) : y   // la mâchoire descend
        let e = (x / 0.8) * (x / 0.8) + (yy / 1.12) * (yy / 1.12)
        if e >= 1 { return nil }
        var z = (1 - e).squareRoot() * 0.85
        for s in [-1.0, 1.0] {
            z += 0.07 * G((x - s * 0.3) / 0.2, (yy + 0.36) / 0.07)     // arcade
            z -= 0.13 * G((x - s * 0.3) / 0.15, (yy + 0.17) / 0.09)    // orbite
            z += 0.05 * G((x - s * 0.3) / 0.12, (yy + 0.15) / 0.05)    // paupière fermée
            z += 0.06 * G((x - s * 0.42) / 0.2, (yy - 0.25) / 0.2)     // pommette
        }
        z += 0.3 * G(x / 0.08, (yy - 0.12) / 0.26) + 0.1 * G(x / 0.12, (yy - 0.33) / 0.07)   // nez
        z += 0.06 * G(x / 0.22, (yy - 0.56) / 0.045) + 0.06 * G(x / 0.19, (yy - 0.68) / 0.05)  // lèvres
        z -= (0.04 + 0.2 * jaw) * G(x / (0.18 + 0.04 * jaw), (y - 0.62) / (0.015 + 0.08 * jaw)) // bouche
        z += 0.05 * G(x / 0.2, (yy - 0.95) / 0.12)                     // menton
        return z
    }

    static func lid(_ x: Double, _ y: Double) -> Double {
        var m = 0.0
        for s in [-1.0, 1.0] { m = max(m, G((x - s * 0.3) / 0.13, (y + 0.15) / 0.025)) }
        return m
    }

    /// Nuage de points en lignes de balayage ; chaque point garde sa normale pour l'éclairage.
    static func build(step: Double, jaw: Double) -> [FacePoint] {
        var pts: [FacePoint] = []
        var y = -1.15
        while y <= 1.15 {
            var x = -0.82
            while x <= 0.82 {
                if let zz = z(x, y, jaw) {
                    let zx = (z(x + 0.01, y, jaw) ?? zz) - zz, zy = (z(x, y + 0.01, jaw) ?? zz) - zz
                    let nx = -zx / 0.01, ny = -zy / 0.01, nl = (nx * nx + ny * ny + 1).squareRoot()
                    pts.append(FacePoint(x: x, y: y, z: zz, nx: nx / nl, ny: ny / nl, nz: 1 / nl,
                                         lid: lid(x, y), row: Int(((y + 1.15) / step).rounded())))
                }
                x += step * 0.8
            }
            y += step
        }
        return pts
    }

    /// Projection en perspective (rotation lacet / tangage / roulis).
    @inline(__always)
    static func project(_ p: FacePoint, _ rot: (Double, Double, Double), _ cx: Double, _ cy: Double,
                        _ scale: Double, _ push: Double) -> (Double, Double, Double, Double) {
        let (yaw, pitch, roll) = rot
        var x = p.x, y = p.y, z = p.z - 0.4
        var t = x * cos(roll) - y * sin(roll); y = x * sin(roll) + y * cos(roll); x = t
        t = x * cos(yaw) + z * sin(yaw); z = -x * sin(yaw) + z * cos(yaw); x = t
        t = y * cos(pitch) - z * sin(pitch); z = y * sin(pitch) + z * cos(pitch); y = t
        let k = 3 / (3 - z - push)
        return (cx + x * scale * k, cy + y * scale * k, z, k)
    }
}

/// Visage réaliste : tête scannée « Infinite, 3D Head Scan » de Lee Perry-Smith (Infinite Realities,
/// licence CC BY 3.0), rasterisée hors ligne en carte de profondeur (VisFace.json : profondeur,
/// normales, occlusion, densité des bords w, texture al).
struct RealFaceData: Decodable {
    let W: Int, H: Int
    let s: Double, zmin: Double, zmax: Double, x0: Double, y1: Double
    let mouth: Double, mw: Double
    let eyes: [[Double]]
    let d: String, nx: String, ny: String, ao: String, w: String, al: String

    static func load() -> RealFaceData? {
        guard let url = Bundle.main.url(forResource: "VisFace", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RealFaceData.self, from: data)
    }

    static func bytes(_ s: String) -> [UInt8] { [UInt8](Data(base64Encoded: s) ?? Data()) }
}
