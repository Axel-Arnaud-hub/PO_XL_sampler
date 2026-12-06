import Foundation

/// Réglages du synthé de kick (ordre = SC_K_* côté C++).
struct KickParams: Codable, Equatable {
    var tune: Float = 52           // Hz
    var punch: Float = 30          // demi-tons
    var pitchDecay: Float = 28     // ms
    var length: Float = 320        // ms
    var curve: Float = 0.15
    var click: Float = 0.35
    var driveType = 1              // 0 off, 1 douce, 2 dure, 3 gabber
    var drive: Float = 0.25
    var tone: Float = 0.85
    var tail: Float = 0
    var preset = "bouncy"

    var array: [Float] {
        [tune, punch, pitchDecay, length, curve, click, Float(driveType), drive, tone, tail]
    }

    static let driveNames = ["off", "douce", "dure", "gabber"]

    static let presets: [KickParams] = [
        KickParams(tune: 52, punch: 30, pitchDecay: 28, length: 320, curve: 0.15, click: 0.35,
                   driveType: 1, drive: 0.25, tone: 0.85, tail: 0, preset: "bouncy"),
        KickParams(tune: 55, punch: 36, pitchDecay: 22, length: 420, curve: 0.35, click: 0.45,
                   driveType: 1, drive: 0.55, tone: 0.72, tail: 0.2, preset: "hardbounce"),
        KickParams(tune: 48, punch: 40, pitchDecay: 35, length: 650, curve: 0.55, click: 0.4,
                   driveType: 2, drive: 0.6, tone: 0.62, tail: 0.4, preset: "hard techno"),
        KickParams(tune: 58, punch: 44, pitchDecay: 30, length: 800, curve: 0.8, click: 0.5,
                   driveType: 3, drive: 0.7, tone: 0.62, tail: 0.6, preset: "hardcore"),
        KickParams(tune: 62, punch: 48, pitchDecay: 26, length: 700, curve: 0.85, click: 0.6,
                   driveType: 3, drive: 0.95, tone: 0.66, tail: 0.8, preset: "gabber"),
    ]

    /// Calcule le son (mono dupliqué en stéréo).
    func render(sampleRate: Double) -> AudioData {
        let maxFrames = Int(sampleRate * 2.6)
        var out = [Float](repeating: 0, count: maxFrames)
        let values = array
        let frames = out.withUnsafeMutableBufferPointer { buf in
            Int(sc_render_kick(values, Int32(values.count), sampleRate, buf.baseAddress, Int32(maxFrames)))
        }
        let mono = Array(out.prefix(max(0, frames)))
        return AudioData(left: mono, right: mono, sampleRate: sampleRate)
    }

    /// Nom de la note la plus proche de la fréquence d'accord.
    var noteName: String {
        let midi = 69 + 12 * log2(Double(tune) / 440)
        let n = Int(midi.rounded())
        return "\(noteNames[((n % 12) + 12) % 12].lowercased())\(n / 12 - 1)"
    }
}
