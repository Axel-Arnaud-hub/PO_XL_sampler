import Foundation

/// Réglages du synthé de basse (ordre = SC_B_* côté C++). v3 : 45 valeurs.
struct BassParams: Codable, Equatable {
    // v1
    var wave = 0               // 0 scie, 1 carré, 2 sinus, 3 triangle
    var detune: Float = 0      // cents (2e oscillateur)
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
    // v2
    var filterType = 0         // 0 ladder 24, 1 diode 303, 2 12 dB, 3 passe-bande
    var pwm: Float = 0.5
    var unison = 1
    var spread: Float = 12
    var drift: Float = 0.25
    var accent: Float = 0.5
    var glide: Float = 0
    var fold: Float = 0
    var driveType = 0          // 0 lampe, 1 dure, 2 fuzz
    var lfoRate: Float = 2
    var lfoDepth: Float = 0
    var lfoDest = 0            // 0 filtre, 1 hauteur, 2 volume, 3 largeur
    var lfoSync = true
    var noise: Float = 0
    var keytrack: Float = 0.3
    var subOct = 0             // 0 fondamentale, 1 octave en dessous
    var dive: Float = 0
    var diveTime: Float = 300
    var osc2Oct = 0
    var osc2Level: Float = -1  // -1 = selon le désaccord (réglages v1)
    var hpf: Float = 20
    // v3
    var sustain: Float = 1      // niveau tenu (si decay > 0)
    var decay: Float = 0        // ms ; 0 = courbe v2 (length + curve)
    var release: Float = 8      // ms
    var preDrive: Float = 0     // saturation avant le filtre
    var gate: Float = 0         // durée en pas (0 = length en ms)
    var fmIndex: Float = 0.3    // onde FM
    var fmRatio = 2
    var preset = ""

    init() {}

    var array: [Float] {
        [Float(wave), detune, sub, octUp, Float(octave), bounce, bounceTime, cutoff, reso, filterEnv,
         filterDecay, attack, length, curve, reverse ? 1 : 0, drive, level,
         Float(filterType), pwm, Float(unison), spread, drift, accent, glide, fold, Float(driveType),
         lfoRate, lfoDepth, Float(lfoDest), lfoSync ? 1 : 0, noise, keytrack, Float(subOct), dive, diveTime,
         Float(osc2Oct), osc2Level, hpf,
         sustain, decay, release, preDrive, gate, fmIndex, Float(fmRatio)]
    }

    init(values v: [Float], name: String) {
        func at(_ i: Int, _ d: Float) -> Float { i < v.count ? v[i] : d }
        let d = BassParams()
        wave = Int(at(0, 0)); detune = at(1, d.detune); sub = at(2, d.sub); octUp = at(3, d.octUp)
        octave = Int(at(4, 0)); bounce = at(5, d.bounce); bounceTime = at(6, d.bounceTime); cutoff = at(7, d.cutoff)
        reso = at(8, d.reso); filterEnv = at(9, d.filterEnv); filterDecay = at(10, d.filterDecay)
        attack = at(11, d.attack); length = at(12, d.length); curve = at(13, d.curve); reverse = at(14, 0) > 0.5
        drive = at(15, d.drive); level = at(16, d.level)
        filterType = Int(at(17, 0)); pwm = at(18, d.pwm); unison = Int(at(19, 1)); spread = at(20, d.spread)
        drift = at(21, d.drift); accent = at(22, d.accent); glide = at(23, 0); fold = at(24, 0)
        driveType = Int(at(25, 0)); lfoRate = at(26, d.lfoRate); lfoDepth = at(27, 0); lfoDest = Int(at(28, 0))
        lfoSync = at(29, 1) > 0.5; noise = at(30, 0); keytrack = at(31, d.keytrack); subOct = Int(at(32, 0))
        dive = at(33, 0); diveTime = at(34, d.diveTime); osc2Oct = Int(at(35, 0)); osc2Level = at(36, d.osc2Level)
        hpf = at(37, d.hpf)
        sustain = at(38, d.sustain); decay = at(39, d.decay); release = at(40, d.release)
        preDrive = at(41, d.preDrive); gate = at(42, d.gate); fmIndex = at(43, d.fmIndex); fmRatio = Int(at(44, 2))
        preset = name
    }

    // Décodage tolérant : un réglage v1 (sans les champs v2) garde son son de base.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BassParams()
        func f(_ k: CodingKeys, _ def: Float) -> Float {
            if let v = try? c.decodeIfPresent(Float.self, forKey: k) { return v }
            return def
        }
        func i(_ k: CodingKeys, _ def: Int) -> Int {
            if let v = try? c.decodeIfPresent(Int.self, forKey: k) { return v }
            return def
        }
        func b(_ k: CodingKeys, _ def: Bool) -> Bool {
            if let v = try? c.decodeIfPresent(Bool.self, forKey: k) { return v }
            return def
        }
        wave = i(.wave, d.wave); detune = f(.detune, d.detune); sub = f(.sub, d.sub); octUp = f(.octUp, d.octUp)
        octave = i(.octave, d.octave); bounce = f(.bounce, d.bounce); bounceTime = f(.bounceTime, d.bounceTime)
        cutoff = f(.cutoff, d.cutoff); reso = f(.reso, d.reso); filterEnv = f(.filterEnv, d.filterEnv)
        filterDecay = f(.filterDecay, d.filterDecay); attack = f(.attack, d.attack); length = f(.length, d.length)
        curve = f(.curve, d.curve); reverse = b(.reverse, false)
        drive = f(.drive, d.drive); level = f(.level, d.level)
        filterType = i(.filterType, d.filterType); pwm = f(.pwm, d.pwm); unison = i(.unison, d.unison)
        spread = f(.spread, d.spread); drift = f(.drift, d.drift); accent = f(.accent, d.accent)
        glide = f(.glide, d.glide); fold = f(.fold, d.fold); driveType = i(.driveType, d.driveType)
        lfoRate = f(.lfoRate, d.lfoRate); lfoDepth = f(.lfoDepth, d.lfoDepth); lfoDest = i(.lfoDest, d.lfoDest)
        lfoSync = b(.lfoSync, true)
        noise = f(.noise, d.noise); keytrack = f(.keytrack, d.keytrack); subOct = i(.subOct, d.subOct)
        dive = f(.dive, d.dive); diveTime = f(.diveTime, d.diveTime); osc2Oct = i(.osc2Oct, d.osc2Oct)
        osc2Level = f(.osc2Level, d.osc2Level); hpf = f(.hpf, d.hpf)
        sustain = f(.sustain, d.sustain); decay = f(.decay, d.decay); release = f(.release, d.release)
        preDrive = f(.preDrive, d.preDrive); gate = f(.gate, d.gate); fmIndex = f(.fmIndex, d.fmIndex)
        fmRatio = i(.fmRatio, d.fmRatio)
        if let name = try? c.decodeIfPresent(String.self, forKey: .preset) { preset = name } else { preset = "" }
    }

    static let waveNames = ["saw", "square", "sine", "tri", "fm"]
    static let filterNames = ["ladder", "303", "12 dB", "band", "formant"]
    static let driveNames = ["tube", "hard", "fuzz"]
    static let lfoDestNames = ["filter", "pitch", "volume", "width"]

    private static func make(_ name: String, _ v: [Float]) -> BassParams {
        BassParams(values: v, name: name)
    }

    static let presets: [BassParams] = [
        // onde en dent de scie brute : filtre contourné, ni dérive ni saturation, enveloppe tenue
        make("init", [0, 0, 0, 0, 0, 0, 20, 12000, 0, 0, 100, 1, 300, 0, 0, 0, 0.8, 0, 0.5, 1, 12, 0, 0, 0, 0, 0, 2, 0, 0, 1, 0, 0, 0, 0, 300, 0, 0, 20, 1, 10, 8, 0, 1, 0.3, 2]),
        make("acid", [0, 0, 0.15, 0, 0, 0, 20, 320, 0.8, 0.7, 170, 1, 105, 0.3, 0, 0.35, 1.13, 1, 0.5, 1, 12, 0.2, 0.9, 60, 0, 0, 2, 0, 0, 1, 0, 0.4, 0, 0, 300, 0, 0, 40]),
        make("donk", [1, 0, 0.2, 0, 1, 12, 18, 650, 0.5, 0.65, 60, 1, 170, 0.6, 0, 0.25, 1.55, 0, 0.32, 1, 12, 0.15, 0.5, 0, 0, 0, 2, 0, 0, 1, 0, 0.3, 0, 0, 300, 0, 0, 20]),
        // v3, calés sur les exemples d'Axel (spectre mesuré sur le contretemps) :
        make("hardbounce", [0, 0, 0, 0, 0, 0, 20, 190, 0.85, 0.45, 40, 1, 300, 0, 0, 0.5, 0.75, 0, 0.5, 1, 12, 0, 0, 0, 0, 1, 2, 0, 0, 1, 0, 0, 0, 0, 300, 0, 0, 60, 1, 150, 10, 0, 1.8, 0.3, 2]),
        make("1tbsp", [2, 0, 0, 0, 0, 0, 20, 5000, 0, 0, 100, 1, 300, 0, 0, 0.45, 0.65, 2, 0.5, 1, 12, 0, 0, 0, 0, 2, 2, 0, 0, 1, 0, 0, 0, 0, 300, 0, 0, 20, 1, 150, 10, 0, 1.85, 0.3, 2]),
        make("nanana", [4, 0, 0, 0, 0, 0, 20, 5000, 0, 0.35, 40, 1, 300, 0, 0, 0.3, 0.75, 0, 0.5, 1, 12, 0, 0, 0, 0, 2, 2, 0, 0, 1, 0, 0, 0, 0, 300, 0, 0, 20, 1, 150, 10, 0, 1.85, 0.2, 2]),
        make("B3K", [0, 0, 1, 0, 0, 4, 12, 750, 0.2, 0.5, 110, 1, 150, 0.45, 0, 0.85, 0.9, 0, 0.5, 3, 9, 0.3, 0.5, 0, 0.08, 1, 2, 0, 0, 1, 0, 0.3, 0, 0, 300, 0, 0, 130]),
        make("reese", [0, 24, 0.6, 0, 0, 0, 20, 520, 0.25, 0.15, 300, 8, 950, 0.05, 0, 0.35, 0.92, 0, 0.5, 2, 10, 0.4, 0.5, 0, 0, 0, 0.35, 0.25, 0, 0, 0, 0.3, 0, 0, 300, 0, 0.9, 60]),
        make("hoover", [1, 0, 0.35, 0, 0, -5, 90, 2600, 0.1, 0.2, 300, 6, 1300, 0.15, 0, 0.5, 0.82, 2, 0.3, 7, 28, 0.35, 0.5, 110, 0, 0, 5, 0.35, 3, 0, 0, 0.3, 0, 0, 300, -1, 0.7, 50]),
        make("808 dive", [2, 0, 0, 0, 0, 2, 10, 9000, 0, 0, 120, 1, 1150, 0.12, 0, 0.75, 0.74, 0, 0.5, 1, 12, 0.1, 0.5, 0, 0.3, 1, 2, 0, 0, 1, 0, 0, 0, 12, 700, 0, 0, 20]),
        make("house", [1, 0, 0.5, 0, 0, 0, 20, 600, 0.3, 0.45, 150, 1, 240, 0.4, 0, 0.15, 1.49, 0, 0.5, 1, 12, 0.3, 0.5, 0, 0, 0, 2, 0, 0, 1, 0, 0.3, 0, 0, 300, 1, 0.3, 20]),
        make("gabber", [1, 0, 0.45, 0, 1, 0, 20, 1500, 0.4, 0.5, 80, 1, 190, 0.5, 0, 1, 1.01, 0, 0.5, 3, 15, 0.25, 0.5, 0, 0.3, 1, 2, 0, 0, 1, 0, 0.3, 0, 0, 300, 0, 0, 100]),
        make("wobble", [0, 5, 0.6, 0, 0, 0, 20, 300, 0.55, 0.1, 120, 4, 3200, 0, 0, 0.55, 0.79, 0, 0.5, 1, 12, 0.25, 0.5, 0, 0, 0, 2, 0.85, 0, 1, 0, 0, 0, 0, 300, -1, 0.6, 60]),
        make("reverse", [0, 12, 0.6, 0, 0, 0, 20, 300, 0.3, 0.7, 80, 1, 230, 0.3, 1, 0.6, 1.05, 0, 0.5, 1, 12, 0.25, 0.5, 0, 0, 0, 2, 0, 0, 1, 0, 0.3, 0, 0, 300, 0, 0.7, 20]),
        make("electroclash", [0, 0, 0.2, 0, 0, 0, 20, 280, 0.6, 0.9, 120, 1, 160, 0.7, 0, 0.4, 1.21, 0, 0.5, 1, 12, 0.5, 0.5, 0, 0, 0, 2, 0, 0, 1, 0, 0.5, 0, 0, 300, 0, 0, 20]),
        make("lofi", [1, 7, 0.45, 0, 0, 0, 20, 420, 0.2, 0.35, 200, 3, 320, 0.3, 0, 0.45, 1.25, 2, 0.45, 1, 12, 0.8, 0.5, 0, 0, 0, 2, 0, 0, 1, 0.05, 0.3, 0, 0, 300, 0, 0.5, 20]),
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
