import Accelerate
import Foundation

/// Ce que le visualiseur sait de la musique à chaque image (même contenu que « Ears » du canevas DA).
struct VisFrame {
    var t: Double = 0
    var dt: Double = 1.0 / 60
    var hitKick = false, hitSnare = false, hitHat = false
    var kick: Double = 0, snare: Double = 0, hat: Double = 0      // enveloppes après chaque coup
    var sub: Double = 0, low: Double = 0, mid: Double = 0, high: Double = 0, level: Double = 0
    var spec = [Double](repeating: 0, count: 64)                // spectre en 64 bandes log, 0..1
    var fx = 0                                                   // fx punch-in actifs (masque)
    var step = -1                                                // pas du séquenceur (-1 à l'arrêt)
    var tempo = 120.0
}

/// Analyse du master : FFT 2048 (fenêtre de Blackman, comme l'AnalyserNode du canevas),
/// 4 bandes normalisées par leur crête récente, attaques par flux spectral, plus les
/// déclenchements de pads venus du moteur (kick / snare / hat), qui priment.
final class VisAnalyzer {
    private let n = 2048
    private let log2n: vDSP_Length = 11
    private let setup: FFTSetup
    private let sampleRate: Double
    private var window: [Float]
    private var input: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var mag: [Float]
    private var prev: [Float] = []
    private var hist: [[Double]] = [[], [], []]
    private var last: [Double] = [-1, -1, -1]
    private var envKick = 0.0, envSnare = 0.0, envHat = 0.0
    private var lvl = [0.0, 0.0, 0.0, 0.0]
    private var peak = [1e-3, 1e-3, 1e-3, 1e-3]
    private var spec = [Double](repeating: 0, count: 64)
    private var hits = [UInt32](repeating: 0, count: 5)
    private var hitsReady = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 48_000
        setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))!
        var win = [Float](repeating: 0, count: 2048)
        vDSP_blkman_window(&win, vDSP_Length(2048), 0)
        window = win
        input = [Float](repeating: 0, count: 2048)
        real = [Float](repeating: 0, count: 1024)
        imag = [Float](repeating: 0, count: 1024)
        mag = [Float](repeating: 0, count: 1024)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func listen(core: OpaquePointer, t: Double, dt: Double) -> VisFrame {
        input.withUnsafeMutableBufferPointer { _ = sc_read_vis_audio(core, $0.baseAddress, Int32(n)) }
        var now = [UInt32](repeating: 0, count: 5)
        now.withUnsafeMutableBufferPointer { sc_get_vis_hits(core, $0.baseAddress) }
        return analyze(t: t, dt: dt, now: now)
    }

    /// Hors temps réel (export vidéo) : `mono` = tout le morceau, `end` = position de l'image,
    /// `now` = compteurs de déclenchements à cet instant.
    func listen(mono: UnsafeBufferPointer<Float>, end: Int, now: [UInt32], t: Double, dt: Double) -> VisFrame {
        for i in 0..<n {
            let j = end - n + i
            input[i] = j >= 0 && j < mono.count ? mono[j] : 0
        }
        return analyze(t: t, dt: dt, now: now)
    }

    private func analyze(t: Double, dt: Double, now: [UInt32]) -> VisFrame {
        var F = VisFrame()
        F.t = t
        F.dt = dt
        // 1. derniers échantillons du master -> spectre (|X| / N, comme getFloatFrequencyData)
        for i in 0..<n { input[i] *= window[i] }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                input.withUnsafeBufferPointer { inp in
                    inp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                mag.withUnsafeMutableBufferPointer { mp in
                    vDSP_zvabs(&split, 1, mp.baseAddress!, 1, vDSP_Length(n / 2))
                }
            }
        }
        let scale = Float(1.0 / Double(2 * n))   // zrip donne 2 × la TFD
        for i in 0..<(n / 2) { mag[i] *= scale }
        mag[0] = 0

        // 2. attaques par flux spectral
        F.hitKick = onset(0, flux(35, 140), t, 0.18)
        F.hitSnare = onset(1, flux(900, 3500), t, 0.12)
        F.hitHat = onset(2, flux(6000, 16000), t, 0.06)

        // 3. déclenchements de pads venus du moteur (kick, snare, hat)
        if hitsReady && now.count >= 3 {
            if now[0] != hits[0] { F.hitKick = true; last[0] = t }
            if now[1] != hits[1] { F.hitSnare = true; last[1] = t }
            if now[2] != hits[2] { F.hitHat = true; last[2] = t }
        }
        hits = now
        hitsReady = true

        // 4. bandes
        let bands: [(Double, Double)] = [(30, 90), (90, 300), (300, 3000), (3000, 16000)]
        for (i, b) in bands.enumerated() {
            let v = band(b.0, b.1)
            peak[i] = max(v, peak[i] * exp(-dt / 6))
            let x = min(1, v / peak[i])
            lvl[i] += (x - lvl[i]) * (x > lvl[i] ? 0.6 : 0.12)
        }
        for i in 0..<64 {
            let f0 = 30 * pow(16000.0 / 30, Double(i) / 64), f1 = 30 * pow(16000.0 / 30, Double(i + 1) / 64)
            let v = band(f0, f1)
            spec[i] += (min(1, v * 40) - spec[i]) * 0.4
        }
        prev = mag

        // 5. enveloppes
        if F.hitKick { envKick = 1 }
        if F.hitSnare { envSnare = 1 }
        if F.hitHat { envHat = 1 }
        envKick *= exp(-dt * 7)
        envSnare *= exp(-dt * 9)
        envHat *= exp(-dt * 18)
        F.kick = envKick
        F.snare = envSnare
        F.hat = envHat
        F.sub = lvl[0]
        F.low = lvl[1]
        F.mid = lvl[2]
        F.high = lvl[3]
        F.level = (lvl[0] + lvl[1] + lvl[2] + lvl[3]) / 4
        F.spec = spec
        return F
    }

    private func range(_ f0: Double, _ f1: Double) -> (Int, Int) {
        let a = max(1, Int(floor(f0 / sampleRate * Double(n))))
        let b = min(n / 2 - 1, Int(ceil(f1 / sampleRate * Double(n))))
        return (a, max(a, b))
    }

    private func band(_ f0: Double, _ f1: Double) -> Double {
        let (a, b) = range(f0, f1)
        var s: Float = 0
        for i in a...b { s += mag[i] }
        return Double(s) / Double(b - a + 1)
    }

    private func flux(_ f0: Double, _ f1: Double) -> Double {
        guard prev.count == mag.count else { return 0 }
        let (a, b) = range(f0, f1)
        var s: Float = 0
        for i in a...b { s += max(0, mag[i] - prev[i]) }
        return Double(s) / Double(b - a + 1)
    }

    private func onset(_ key: Int, _ v: Double, _ t: Double, _ minGap: Double) -> Bool {
        hist[key].append(v)
        if hist[key].count > 43 { hist[key].removeFirst() }
        let h = hist[key]
        let mean = h.reduce(0, +) / Double(h.count)
        let sd = sqrt(h.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(h.count))
        let hit = v > mean + 1.6 * sd && v > 0.004 && t - last[key] > minGap
        if hit { last[key] = t }
        return hit
    }
}
