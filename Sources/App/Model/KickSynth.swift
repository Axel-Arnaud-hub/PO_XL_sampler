import Foundation

/// Réglages du synthé de kick (ordre = SC_K_* côté C++).
struct KickParams: Codable, Equatable {
    var tune: Float = 65.41        // Hz (C2)
    var punch: Float = 30          // demi-tons
    var pitchDecay: Float = 28     // ms
    var length: Float = 320        // ms
    var curve: Float = 0.15
    var click: Float = 0.35
    var driveType = 1              // 0 off, 1 douce, 2 dure, 3 gabber
    var drive: Float = 0.25
    var tone: Float = 0.85
    var tail: Float = 0
    var tailTone: Float = 0        // 0..1 : la queue perd ses aigus
    var wave: Float = 0            // 0 sinus, 0.5 triangle, 1 scie
    var attack: Float = 0          // couche d'attaque (« tok » hardstyle)
    var midFreq: Float = 1000      // filtre résonant après la saturation (Hz)
    var midGain: Float = 0         // dB, 0 = coupé
    var shape: [Float] = KickParams.flatShape   // courbe de volume sur un temps
    var preset = "bouncy"

    static let shapePoints = 32   // SC_K_SHAPE_POINTS
    static let flatShape = [Float](repeating: 1, count: 32)
    var shapeIsFlat: Bool { shape.allSatisfy { $0 > 0.999 } }

    init(tune: Float = 65.41, punch: Float = 30, pitchDecay: Float = 28, length: Float = 320, curve: Float = 0.15,
         click: Float = 0.35, driveType: Int = 1, drive: Float = 0.25, tone: Float = 0.85, tail: Float = 0,
         tailTone: Float = 0, wave: Float = 0, attack: Float = 0, midFreq: Float = 1000, midGain: Float = 0,
         shape: [Float] = KickParams.flatShape, preset: String = "bouncy") {
        self.tune = tune; self.punch = punch; self.pitchDecay = pitchDecay; self.length = length
        self.curve = curve; self.click = click; self.driveType = driveType; self.drive = drive
        self.tone = tone; self.tail = tail; self.tailTone = tailTone; self.wave = wave; self.attack = attack
        self.midFreq = midFreq; self.midGain = midGain; self.shape = shape; self.preset = preset
    }

    // anciens projets : les réglages absents prennent leur valeur neutre
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = KickParams()
        tune = try c.decodeIfPresent(Float.self, forKey: .tune) ?? d.tune
        punch = try c.decodeIfPresent(Float.self, forKey: .punch) ?? d.punch
        pitchDecay = try c.decodeIfPresent(Float.self, forKey: .pitchDecay) ?? d.pitchDecay
        length = try c.decodeIfPresent(Float.self, forKey: .length) ?? d.length
        curve = try c.decodeIfPresent(Float.self, forKey: .curve) ?? d.curve
        click = try c.decodeIfPresent(Float.self, forKey: .click) ?? d.click
        driveType = try c.decodeIfPresent(Int.self, forKey: .driveType) ?? d.driveType
        drive = try c.decodeIfPresent(Float.self, forKey: .drive) ?? d.drive
        tone = try c.decodeIfPresent(Float.self, forKey: .tone) ?? d.tone
        tail = try c.decodeIfPresent(Float.self, forKey: .tail) ?? d.tail
        tailTone = try c.decodeIfPresent(Float.self, forKey: .tailTone) ?? 0
        wave = try c.decodeIfPresent(Float.self, forKey: .wave) ?? 0
        attack = try c.decodeIfPresent(Float.self, forKey: .attack) ?? 0
        midFreq = try c.decodeIfPresent(Float.self, forKey: .midFreq) ?? 1000
        midGain = try c.decodeIfPresent(Float.self, forKey: .midGain) ?? 0
        let sh = try c.decodeIfPresent([Float].self, forKey: .shape) ?? KickParams.flatShape
        shape = sh.count == KickParams.flatShape.count ? sh : KickParams.flatShape
        preset = try c.decodeIfPresent(String.self, forKey: .preset) ?? ""
    }

    /// Valeurs dans l'ordre SC_K_* ; beatMs = durée d'un temps au tempo du projet.
    func array(beatMs: Float) -> [Float] {
        [tune, punch, pitchDecay, length, curve, click, Float(driveType), drive, tone, tail,
         tailTone, wave, attack, midFreq, midGain, beatMs] + shape
    }

    /// Courbe d'exemple : à fond à l'attaque, creux jusqu'au 2e pas, puis deuxième coup qui retombe.
    static let bounceShape: [Float] = (0..<32).map { i in
        i < 8 ? 1 - 0.88 * Float(i) / 8 : max(0, 1 - Float(i - 8) / 24)
    }

    static let driveNames = ["off", "soft", "hard", "gabber"]

    /// Tous accordés sur C2 (65,41 Hz).
    static let presets: [KickParams] = [
        // sinus tout simple avec une chute de hauteur, sans clic ni saturation
        KickParams(tune: 65.41, punch: 24, pitchDecay: 40, length: 400, curve: 0.2, click: 0,
                   driveType: 0, drive: 0, tone: 1, tail: 0, preset: "init"),
        KickParams(tune: 65.41, punch: 30, pitchDecay: 28, length: 320, curve: 0.15, click: 0.35,
                   driveType: 1, drive: 0.25, tone: 0.85, tail: 0, preset: "bouncy"),
        KickParams(tune: 65.41, punch: 36, pitchDecay: 22, length: 420, curve: 0.35, click: 0.45,
                   driveType: 1, drive: 0.55, tone: 0.72, tail: 0.2, preset: "hardbounce"),
        KickParams(tune: 65.41, punch: 40, pitchDecay: 35, length: 650, curve: 0.55, click: 0.4,
                   driveType: 2, drive: 0.6, tone: 0.62, tail: 0.4, preset: "hard techno"),
        KickParams(tune: 65.41, punch: 44, pitchDecay: 30, length: 800, curve: 0.8, click: 0.5,
                   driveType: 3, drive: 0.7, tone: 0.62, tail: 0.6, preset: "hardcore"),
        KickParams(tune: 65.41, punch: 48, pitchDecay: 26, length: 700, curve: 0.85, click: 0.6,
                   driveType: 3, drive: 0.95, tone: 0.66, tail: 0.8, preset: "gabber"),
        // attaque « tok » séparée, corps saturé qui chante dans les médiums
        KickParams(tune: 65.41, punch: 46, pitchDecay: 16, length: 620, curve: 0.75, click: 0.15,
                   driveType: 3, drive: 0.75, tone: 0.75, tail: 0.3, tailTone: 0.35, wave: 0.2, attack: 0.8,
                   midFreq: 1300, midGain: 9, preset: "hardstyle"),
        // queue en scie très saturée (rawstyle)
        KickParams(tune: 65.41, punch: 44, pitchDecay: 18, length: 650, curve: 0.85, click: 0.15,
                   driveType: 2, drive: 0.9, tone: 0.64, tail: 0.2, tailTone: 0.3, wave: 1, attack: 0.7,
                   midFreq: 900, midGain: 12, preset: "zaag"),
        // deux coups dans le temps (courbe de volume)
        KickParams(tune: 65.41, punch: 40, pitchDecay: 35, length: 650, curve: 0.55, click: 0.4,
                   driveType: 2, drive: 0.6, tone: 0.62, tail: 0.4, shape: KickParams.bounceShape, preset: "double"),
        // classiques courts (120 à 300 ms)
        KickParams(tune: 65.41, punch: 30, pitchDecay: 18, length: 260, curve: 0.45, click: 0.55,
                   driveType: 1, drive: 0.2, tone: 0.9, wave: 0.15, attack: 0.25, preset: "909"),
        KickParams(tune: 65.41, punch: 14, pitchDecay: 45, length: 300, curve: 0.3, click: 0.1,
                   driveType: 0, drive: 0, tone: 1, preset: "808 short"),
        KickParams(tune: 65.41, punch: 26, pitchDecay: 24, length: 230, curve: 0.5, click: 0.35,
                   driveType: 1, drive: 0.15, tone: 0.85, preset: "house"),
        KickParams(tune: 65.41, punch: 32, pitchDecay: 10, length: 140, curve: 0.7, click: 0.5,
                   driveType: 1, drive: 0.3, tone: 0.9, preset: "tight"),
        KickParams(tune: 65.41, punch: 38, pitchDecay: 14, length: 200, curve: 0.55, click: 0.6,
                   driveType: 2, drive: 0.35, tone: 0.8, attack: 0.2, midFreq: 2500, midGain: 4, preset: "punchy"),
        KickParams(tune: 65.41, punch: 18, pitchDecay: 30, length: 220, curve: 0.5, click: 0,
                   driveType: 1, drive: 0.4, tone: 0.45, preset: "thud"),
        KickParams(tune: 65.41, punch: 40, pitchDecay: 8, length: 180, curve: 0.6, click: 0.7,
                   driveType: 2, drive: 0.3, tone: 0.9, wave: 0.3, attack: 0.3, preset: "electro"),
        KickParams(tune: 65.41, punch: 20, pitchDecay: 15, length: 120, curve: 0.8, click: 0.25,
                   driveType: 0, drive: 0, tone: 1, preset: "minimal"),
    ]

    /// Calcule le son (mono dupliqué en stéréo).
    func render(sampleRate: Double, tempo: Float) -> AudioData {
        let maxFrames = Int(sampleRate * 2.6)
        var out = [Float](repeating: 0, count: maxFrames)
        let values = array(beatMs: 60_000 / max(40, tempo))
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
        return "\(noteNames[((n % 12) + 12) % 12])\(n / 12 - 1)"
    }
}
