import Foundation

/// Réglages du synthé de basse (ordre = SC_B_* côté C++).
struct BassParams: Codable, Equatable {
    var wave = 0               // 0 dent de scie, 1 carré, 2 sinus
    var detune: Float = 0      // cents
    var sub: Float = 0.5
    var octUp: Float = 0
    var octave = 0             // 0 = do2
    var bounce: Float = 7      // demi-tons
    var bounceTime: Float = 25 // ms
    var cutoff: Float = 250    // Hz
    var reso: Float = 0.35
    var filterEnv: Float = 0.7
    var filterDecay: Float = 90
    var attack: Float = 1
    var length: Float = 220
    var curve: Float = 0.45
    var reverse = false
    var drive: Float = 0.6
    var level: Float = 1
    var preset = ""

    var array: [Float] {
        [Float(wave), detune, sub, octUp, Float(octave), bounce, bounceTime, cutoff, reso, filterEnv,
         filterDecay, attack, length, curve, reverse ? 1 : 0, drive, level]
    }

    static let waveNames = ["scie", "carré", "sinus"]

    private static func make(_ name: String, _ v: [Float]) -> BassParams {
        BassParams(wave: Int(v[0]), detune: v[1], sub: v[2], octUp: v[3], octave: Int(v[4]), bounce: v[5],
                   bounceTime: v[6], cutoff: v[7], reso: v[8], filterEnv: v[9], filterDecay: v[10],
                   attack: v[11], length: v[12], curve: v[13], reverse: v[14] > 0.5, drive: v[15],
                   level: v[16], preset: name)
    }

    static let presets: [BassParams] = [
        make("donky", [1, 0, 0.2, 0, 1, 12, 18, 900, 0.55, 0.6, 60, 1, 180, 0.6, 0, 0.25, 1]),
        make("hardbounce", [0, 8, 0.5, 0, 0, 7, 25, 250, 0.35, 0.75, 90, 1, 220, 0.45, 0, 0.7, 1]),
        make("bouncy", [0, 0, 0.7, 0, 0, 5, 30, 180, 0.2, 0.5, 70, 1, 160, 0.55, 0, 0.3, 1]),
        make("reverse bass", [0, 12, 0.6, 0, 0, 0, 20, 300, 0.3, 0.7, 80, 1, 230, 0.3, 1, 0.6, 1]),
        make("reese", [0, 28, 0.6, 0, 0, 0, 20, 600, 0.25, 0.15, 300, 8, 900, 0.05, 0, 0.35, 1]),
        make("hyperpop", [2, 20, 0.4, 0.5, 0, 19, 140, 8000, 0.1, 0.2, 200, 2, 900, 0.1, 0, 1.0, 1]),
        make("B3K", [0, 6, 1.0, 0.15, 0, 5, 12, 700, 0.2, 0.5, 120, 1, 260, 0.4, 0, 0.85, 1]),
    ]

    /// Une note (do) calculée hors temps réel, pour dessiner la forme d'onde.
    func previewPeaks(sampleRate: Double, bins: Int = 300) -> [Float] {
        let maxFrames = Int(sampleRate * 4.2)
        var out = [Float](repeating: 0, count: maxFrames)
        let values = array
        let frames = out.withUnsafeMutableBufferPointer { buf in
            Int(sc_render_bass(values, Int32(values.count), sampleRate, 0, buf.baseAddress, Int32(maxFrames)))
        }
        guard frames > 0 else { return [] }
        let note = Array(out.prefix(frames))
        return SampleIO.peaks(AudioData(left: note, right: note, sampleRate: sampleRate), bins: bins)
    }
}
