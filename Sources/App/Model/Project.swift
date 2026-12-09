import Foundation

enum Layout {
    static let banks = 4
    static let padsPerBank = 16
    static let pads = 64
    static let patterns = 16
    static let maxSteps = 64
}

/// Paramètres de pad, dans le même ordre que SC_P_* côté C++.
enum PadParam: Int32 {
    case gain = 0, pan, pitch, start, end, attack, release, filter, reso, reverse, reverb
    case delay, driveType, drive, driveTone, driveMix, lofiBits, lofiRate
    case scDepth, scLength, scCurve, scMask
    case mode, speed, sync, grainSize, grainDensity, grainSpray, grainScan, grainSpread
    case loop, loopStart, loopEnd, holdSteps
    case reverbBus, delayBus
    case nudge, stretchBpm, level
    case comp, compPunch, eqLow, eqMid, eqMidFreq, eqHigh, chorus, chorusRate
    case res, resDecay, resRoot, resN2, resN3
    case ott, ottTime, ottIn, ottOut, ottUp, ottDown, ottLow, ottMid, ottHigh
}

/// Type d'un bus d'effets (SC_BUS_*).
enum BusType: Int, Codable, CaseIterable, Identifiable {
    case reverb = 0, convo = 1, delay = 2
    var id: Int { rawValue }
    var short: String {
        switch self {
        case .reverb: return "rev"
        case .convo: return "conv"
        case .delay: return "dly"
        }
    }
    var title: String {
        switch self {
        case .reverb: return "reverb"
        case .convo: return "convolution"
        case .delay: return "delay"
        }
    }
    /// Les envois « reverb » vont aux bus reverb et convolution.
    var isReverbLike: Bool { self != .delay }
}

/// Réglages d'un bus, dans l'ordre de SC_BUS_* côté C++.
enum BusParam: Int, CaseIterable {
    case level = 0, lowcut, highcut, width, duck, predelay, size, decay, damp, diffusion, mod, freeze
    case time, timeMs, sync, feedback, pingpong, drive, mute, shimmer
    case scDepth, scLength, scCurve, scMask
}

/// Réponses impulsionnelles intégrées (sc_make_ir).
let irNames = ["room", "hall", "plate", "cathedral", "spring", "sheet", "lo-fi", "reversed"]

/// Bus d'effets du mix. slot = emplacement dans le moteur (0..7).
struct FxBus: Codable, Identifiable, Equatable {
    var slot: Int
    var name: String
    var type: BusType
    var values: [Float]
    var irKind = 1              // réponse intégrée, -1 = fichier importé
    var irFile: String?         // fichier de la réponse importée (dossier Samples du projet)
    var irName: String?
    var irLength: Float = 0.6   // fraction de 4 s (intégrées) ou du fichier
    var irReverse = false

    var id: Int { slot }

    static let maxBuses = 8   // SC_NUM_BUSES

    static let defaults: [Float] = [1, 120, 12000, 1, 0, 20, 0.5, 2.4, 0.35, 0.7, 0.3, 0,
                                    3, 375, 1, 0.4, 1, 0.2, 0, 0, 0, 4, 0.5, 4369]

    init(slot: Int, type: BusType, name: String) {
        self.slot = slot
        self.type = type
        self.name = name
        values = Self.defaults
        if type == .convo { values[BusParam.predelay.rawValue] = 0; values[BusParam.lowcut.rawValue] = 80 }
        if type == .delay { values[BusParam.lowcut.rawValue] = 150; values[BusParam.highcut.rawValue] = 7000 }
        if type == .reverb { values[BusParam.lowcut.rawValue] = 400; values[BusParam.highcut.rawValue] = 4000 }
    }

    subscript(_ p: BusParam) -> Float {
        get { p.rawValue < values.count ? values[p.rawValue] : Self.defaults[p.rawValue] }
        set {
            while values.count < Self.defaults.count { values.append(Self.defaults[values.count]) }
            values[p.rawValue] = newValue
        }
    }

    var muted: Bool { self[.mute] > 0.5 }
}

/// Mode de lecture d'un sample (SC_P_MODE).
enum PlayMode: Int, Codable, CaseIterable, Identifiable {
    case resample = 0, stretch, grain
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .resample: return "resample"
        case .stretch: return "stretch"
        case .grain: return "grain"
        }
    }
}

/// Réglages globaux, dans le même ordre que SC_G_* côté C++.
enum GlobalParam: Int32 {
    case reverbDecay = 0, reverbDamp, delaySteps, delayFeedback, delayTone, delayPingPong, clipSoft
}

/// Types de saturation (SC_P_DRIVE_TYPE).
enum DriveType: Int, CaseIterable, Identifiable {
    case off = 0, soft, tube, hard, fold, gabber
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .off: return "off"
        case .soft: return "soft"
        case .tube: return "tube"
        case .hard: return "hard"
        case .fold: return "fold"
        case .gabber: return "gabber"
        }
    }
}

struct DrivePreset: Identifiable {
    let name: String
    let type: DriveType
    let drive: Float
    let tone: Float
    let mix: Float
    var id: String { name }

    static let all: [DrivePreset] = [
        DrivePreset(name: "warm", type: .tube, drive: 0.25, tone: 0.85, mix: 1),
        DrivePreset(name: "tape", type: .soft, drive: 0.35, tone: 0.75, mix: 1),
        DrivePreset(name: "crunch", type: .hard, drive: 0.45, tone: 0.8, mix: 1),
        DrivePreset(name: "hard techno", type: .soft, drive: 0.7, tone: 0.65, mix: 1),
        DrivePreset(name: "hardcore", type: .hard, drive: 0.85, tone: 0.7, mix: 1),
        DrivePreset(name: "gabber", type: .gabber, drive: 0.9, tone: 0.55, mix: 1),
        DrivePreset(name: "fold", type: .fold, drive: 0.4, tone: 0.8, mix: 0.7),
    ]
}

enum ScaleType: String, Codable, CaseIterable, Identifiable {
    case minor = "Mineure"
    case major = "Majeure"
    case dorian = "Dorien"
    case phrygian = "Phrygien"
    case harmonicMinor = "Mineure harmonique"
    case pentaMinor = "Penta mineure"
    case pentaMajor = "Penta majeure"
    case chromatic = "Chromatique"

    var id: String { rawValue }

    /// Nom affiché (la valeur brute, en français, reste celle des projets sauvés).
    var title: String {
        switch self {
        case .minor: return "minor"
        case .major: return "major"
        case .dorian: return "dorian"
        case .phrygian: return "phrygian"
        case .harmonicMinor: return "harmonic minor"
        case .pentaMinor: return "penta minor"
        case .pentaMajor: return "penta major"
        case .chromatic: return "chromatic"
        }
    }

    var intervals: [Int] {
        switch self {
        case .minor: return [0, 2, 3, 5, 7, 8, 10]
        case .major: return [0, 2, 4, 5, 7, 9, 11]
        case .dorian: return [0, 2, 3, 5, 7, 9, 10]
        case .phrygian: return [0, 1, 3, 5, 7, 8, 10]
        case .harmonicMinor: return [0, 2, 3, 5, 7, 8, 11]
        case .pentaMinor: return [0, 3, 5, 7, 10]
        case .pentaMajor: return [0, 2, 4, 7, 9]
        case .chromatic: return Array(0..<12)
        }
    }
}

/// Mélodique : les 16 pads du mode Jouer suivent la gamme.
/// Batterie : le son est découpé à l'enregistrement, chaque pad joue une slice.
enum PadKind: String, Codable, CaseIterable, Identifiable {
    case melodic
    case drum
    var id: String { rawValue }
    var title: String { self == .melodic ? "melodic" : "drum" }

    /// Comme sur le PO-33 : pads 1 à 8 mélodiques, 9 à 16 batterie.
    static func defaultFor(pad: Int) -> PadKind {
        pad % Layout.padsPerBank >= 8 ? .drum : .melodic
    }
}

let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

struct PadConfig: Codable, Equatable {
    var sampleFile: String?
    var name = ""
    var gain: Float = 1
    var pan: Float = 0
    var pitch: Float = 0
    var start: Float = 0
    var end: Float = 1
    var attack: Float = 1
    var release: Float = 5
    var filter: Float = 0
    var reso: Float = 0
    var reverse = false
    var reverb: Float = 0
    var muted = false
    var soloed = false
    var kind = PadKind.melodic
    var poly = 1                // voix simultanées : 1 (mono), 2, 4 ou 8
    // lecture
    var playMode = PlayMode.resample
    var speed: Float = 1        // stretch : vitesse sans changer la hauteur
    var sync: Float = 0         // stretch : durée calée sur N pas (0 = off) ; grain : durée en pas (0 = auto)
    var grainSize: Float = 80
    var grainDensity: Float = 4
    var grainSpray: Float = 0.05
    var grainScan: Float = 0.5
    var grainSpread: Float = 0.2
    var loop = false
    var loopStart: Float = 0
    var loopEnd: Float = 1
    var holdSteps: Float = 0    // 0 = tant que le pad est tenu
    var slices: [Float] = []   // débuts des slices (0..1), pads batterie
    var reverbBus = 0           // bus qui reçoit l'envoi reverb
    var delayBus = 1            // bus qui reçoit l'envoi delay
    var nudge: Float = 0        // décalage des pas, fraction de pas -0.5..0.5
    var stretchBpm: Float = 0   // tempo du projet quand le stretch a été posé (0 = ne suit pas)
    var sliceEnds: [Float] = [] // fin retouchée de chaque slice (0 = jusqu'à la suivante)
    var chopBpm: Float = 0      // tempo trouvé par la découpe calée sur les temps
    // effets d'insert
    var delay: Float = 0
    var driveType = 0
    var drive: Float = 0.5
    var driveTone: Float = 1
    var driveMix: Float = 1
    var level: Float = 1        // volume après les effets du pad (1 = 0 dB)
    var comp: Float = 0.5       // compresseur : quantité
    var compPunch: Float = 0.5
    var eqLow: Float = 0        // dB
    var eqMid: Float = 0
    var eqMidFreq: Float = 1000
    var eqHigh: Float = 0
    var chorus: Float = 0.4     // mix
    var chorusRate: Float = 0.8 // Hz
    var res: Float = 0.5        // résonateur : mix
    var resDecay: Float = 0.6
    var resOctave = 3           // octave de la fondamentale (gamme du projet)
    var ott: Float = 1          // depth
    var ottTime: Float = 0.5
    var ottIn: Float = 0        // dB
    var ottOut: Float = 0
    var ottUp: Float = 1
    var ottDown: Float = 1
    var ottLow: Float = 0       // dB
    var ottMid: Float = 0
    var ottHigh: Float = 0
    var fxRack: [String]?       // effets du rack (nil = ancien projet : déduits des réglages)
    var fxBypass: [String] = [] // effets du rack coupés sans être retirés
    var lofiBits: Float = 24
    var lofiRate: Float = 48_000
    var scDepth: Float = 0
    var scLength: Float = 4
    var scCurve: Float = 0.5
    var scMask = 0x1111         // pas 1, 5, 9, 13
    var sourceDir: String?      // dossier d'où vient le fichier importé (pour rouvrir l'import au même endroit)
    var sourceRoot: String?     // navigateur : dossier ajouté (id) d'où vient le sample
    var sourcePath: String?     // navigateur : chemin du fichier dans ce dossier (pour ◀ ▶)
    var kick: KickParams?       // pad joué par le synthé de kick au lieu d'un sample
    var bass: BassParams?       // pad joué par le synthé de basse (temps réel)

    /// Le pad produit un son (sample, kick ou basse).
    var hasContent: Bool { sampleFile != nil || bass != nil }

    init() {}

    init(kind: PadKind) {
        self.kind = kind
    }

    init(sampleFile: String, name: String, kind: PadKind) {
        self.sampleFile = sampleFile
        self.name = name
        self.kind = kind
    }

    // Décodage tolérant : un champ absent (ancienne version) prend sa valeur par défaut.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PadConfig()
        sampleFile = try c.decodeIfPresent(String.self, forKey: .sampleFile)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        gain = try c.decodeIfPresent(Float.self, forKey: .gain) ?? d.gain
        pan = try c.decodeIfPresent(Float.self, forKey: .pan) ?? d.pan
        pitch = try c.decodeIfPresent(Float.self, forKey: .pitch) ?? d.pitch
        start = try c.decodeIfPresent(Float.self, forKey: .start) ?? d.start
        end = try c.decodeIfPresent(Float.self, forKey: .end) ?? d.end
        attack = try c.decodeIfPresent(Float.self, forKey: .attack) ?? d.attack
        release = try c.decodeIfPresent(Float.self, forKey: .release) ?? d.release
        filter = try c.decodeIfPresent(Float.self, forKey: .filter) ?? d.filter
        reso = try c.decodeIfPresent(Float.self, forKey: .reso) ?? d.reso
        reverse = try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? d.reverse
        reverb = try c.decodeIfPresent(Float.self, forKey: .reverb) ?? d.reverb
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? d.muted
        soloed = try c.decodeIfPresent(Bool.self, forKey: .soloed) ?? d.soloed
        kind = (try? c.decodeIfPresent(PadKind.self, forKey: .kind)) ?? d.kind
        poly = try c.decodeIfPresent(Int.self, forKey: .poly) ?? d.poly
        playMode = (try? c.decodeIfPresent(PlayMode.self, forKey: .playMode)) ?? d.playMode
        speed = try c.decodeIfPresent(Float.self, forKey: .speed) ?? d.speed
        sync = try c.decodeIfPresent(Float.self, forKey: .sync) ?? d.sync
        grainSize = try c.decodeIfPresent(Float.self, forKey: .grainSize) ?? d.grainSize
        grainDensity = try c.decodeIfPresent(Float.self, forKey: .grainDensity) ?? d.grainDensity
        grainSpray = try c.decodeIfPresent(Float.self, forKey: .grainSpray) ?? d.grainSpray
        grainScan = try c.decodeIfPresent(Float.self, forKey: .grainScan) ?? d.grainScan
        grainSpread = try c.decodeIfPresent(Float.self, forKey: .grainSpread) ?? d.grainSpread
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? d.loop
        loopStart = try c.decodeIfPresent(Float.self, forKey: .loopStart) ?? d.loopStart
        loopEnd = try c.decodeIfPresent(Float.self, forKey: .loopEnd) ?? d.loopEnd
        holdSteps = try c.decodeIfPresent(Float.self, forKey: .holdSteps) ?? d.holdSteps
        slices = try c.decodeIfPresent([Float].self, forKey: .slices) ?? []
        sliceEnds = try c.decodeIfPresent([Float].self, forKey: .sliceEnds) ?? []
        reverbBus = try c.decodeIfPresent(Int.self, forKey: .reverbBus) ?? d.reverbBus
        delayBus = try c.decodeIfPresent(Int.self, forKey: .delayBus) ?? d.delayBus
        nudge = try c.decodeIfPresent(Float.self, forKey: .nudge) ?? 0
        stretchBpm = try c.decodeIfPresent(Float.self, forKey: .stretchBpm) ?? 0
        level = try c.decodeIfPresent(Float.self, forKey: .level) ?? d.level
        comp = try c.decodeIfPresent(Float.self, forKey: .comp) ?? d.comp
        compPunch = try c.decodeIfPresent(Float.self, forKey: .compPunch) ?? d.compPunch
        eqLow = try c.decodeIfPresent(Float.self, forKey: .eqLow) ?? d.eqLow
        eqMid = try c.decodeIfPresent(Float.self, forKey: .eqMid) ?? d.eqMid
        eqMidFreq = try c.decodeIfPresent(Float.self, forKey: .eqMidFreq) ?? d.eqMidFreq
        eqHigh = try c.decodeIfPresent(Float.self, forKey: .eqHigh) ?? d.eqHigh
        chorus = try c.decodeIfPresent(Float.self, forKey: .chorus) ?? d.chorus
        chorusRate = try c.decodeIfPresent(Float.self, forKey: .chorusRate) ?? d.chorusRate
        res = try c.decodeIfPresent(Float.self, forKey: .res) ?? d.res
        resDecay = try c.decodeIfPresent(Float.self, forKey: .resDecay) ?? d.resDecay
        resOctave = try c.decodeIfPresent(Int.self, forKey: .resOctave) ?? d.resOctave
        ott = try c.decodeIfPresent(Float.self, forKey: .ott) ?? d.ott
        ottTime = try c.decodeIfPresent(Float.self, forKey: .ottTime) ?? d.ottTime
        ottIn = try c.decodeIfPresent(Float.self, forKey: .ottIn) ?? d.ottIn
        ottOut = try c.decodeIfPresent(Float.self, forKey: .ottOut) ?? d.ottOut
        ottUp = try c.decodeIfPresent(Float.self, forKey: .ottUp) ?? d.ottUp
        ottDown = try c.decodeIfPresent(Float.self, forKey: .ottDown) ?? d.ottDown
        ottLow = try c.decodeIfPresent(Float.self, forKey: .ottLow) ?? d.ottLow
        ottMid = try c.decodeIfPresent(Float.self, forKey: .ottMid) ?? d.ottMid
        ottHigh = try c.decodeIfPresent(Float.self, forKey: .ottHigh) ?? d.ottHigh
        fxRack = try? c.decodeIfPresent([String].self, forKey: .fxRack)
        fxBypass = (try? c.decodeIfPresent([String].self, forKey: .fxBypass)) ?? []
        chopBpm = try c.decodeIfPresent(Float.self, forKey: .chopBpm) ?? 0
        delay = try c.decodeIfPresent(Float.self, forKey: .delay) ?? d.delay
        driveType = try c.decodeIfPresent(Int.self, forKey: .driveType) ?? d.driveType
        drive = try c.decodeIfPresent(Float.self, forKey: .drive) ?? d.drive
        driveTone = try c.decodeIfPresent(Float.self, forKey: .driveTone) ?? d.driveTone
        driveMix = try c.decodeIfPresent(Float.self, forKey: .driveMix) ?? d.driveMix
        lofiBits = try c.decodeIfPresent(Float.self, forKey: .lofiBits) ?? d.lofiBits
        lofiRate = try c.decodeIfPresent(Float.self, forKey: .lofiRate) ?? d.lofiRate
        scDepth = try c.decodeIfPresent(Float.self, forKey: .scDepth) ?? d.scDepth
        scLength = try c.decodeIfPresent(Float.self, forKey: .scLength) ?? d.scLength
        scCurve = try c.decodeIfPresent(Float.self, forKey: .scCurve) ?? d.scCurve
        scMask = try c.decodeIfPresent(Int.self, forKey: .scMask) ?? d.scMask
        sourceDir = try c.decodeIfPresent(String.self, forKey: .sourceDir)
        sourceRoot = try c.decodeIfPresent(String.self, forKey: .sourceRoot)
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        kick = try? c.decodeIfPresent(KickParams.self, forKey: .kick)
        bass = try? c.decodeIfPresent(BassParams.self, forKey: .bass)
    }
}

struct StepData: Codable {
    var pattern: Int
    var pad: Int
    var step: Int
    var velocity: Float
    var note: Float
    var start: Float?    // réglages du pas (appui long) : nil = ceux du pad
    var end: Float?
    var retrig: Int?
    var chord: [Int]?    // notes (ou chops) jouées en plus sur ce pas
    var lens: [Int]?     // durée de chaque note en pas (note du pas puis accord), nil = toutes libres
}

/// Intensité d'un effet punch-in enregistrée sur un pas.
struct FxAmountData: Codable {
    var pattern: Int
    var step: Int
    var fx: Int
    var value: Float
    var subs: [Float]? = nil   // 8 valeurs par pas (-1 = aucune) quand elles varient dans le pas
}

struct Project: Codable {
    var version = 1
    var name = "untitled"
    var tempo: Float = 130
    var swing: Float = 0
    var scaleRoot = 0
    var scaleType = ScaleType.minor
    var transpose: Float = 0
    var reverbDecay: Float = 2.4
    var reverbDamp: Float = 0.35
    var delaySteps: Float = 3
    var delayFeedback: Float = 0.4
    var delayTone: Float = 0.6
    var delayPingPong = true
    var clipSoft: Float = 0.3           // clipper du master : 0 dur .. 1 doux
    var pads = (0..<Layout.pads).map { PadConfig(kind: PadKind.defaultFor(pad: $0)) }
    var steps: [StepData] = []
    var patternLengths = [Int](repeating: 16, count: Layout.patterns)
    var chain: [Int] = []
    var chainReps: [Int] = []           // répétitions de chaque case de la chaîne (vide ou manquant = 1)
    var chainOn = true                  // false : la chaîne est gardée mais seul le pattern choisi joue
    var chainSlots = 16                 // cases affichées (16 à 64, par rangées de 8)
    var arpMode = 0                     // arpège du mode jouer : 0 off, 1 up, 2 down, 3 up-down
    var arpRate: Float = 1              // durée d'une note en pas (0.5 = 1/32, 1 = 1/16, 2 = 1/8)
    var trackLengths: [[Int]] = []      // [pattern][pad], vide = 16 partout
    var fxAutomation: [[Int]] = []      // [pattern][pas] masque des effets enregistrés
    var patternMutes: [[Int]] = []      // [pattern] pads mutés sur ce pattern
    var fxAmounts: [FxAmountData] = []  // intensités enregistrées (filtres, disto, reverb, bitcrush)
    var fxLevels: [Float] = []          // dernière intensité au doigt de chaque effet, vide = défaut
    var fxSlots: [Int] = Array(0..<16)  // effet placé sur chaque case de la grille fx
    var buses: [FxBus] = [FxBus(slot: 0, type: .reverb, name: "rev 1"), FxBus(slot: 1, type: .delay, name: "dly 1")]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Project()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        tempo = try c.decodeIfPresent(Float.self, forKey: .tempo) ?? d.tempo
        swing = try c.decodeIfPresent(Float.self, forKey: .swing) ?? d.swing
        scaleRoot = try c.decodeIfPresent(Int.self, forKey: .scaleRoot) ?? d.scaleRoot
        scaleType = (try? c.decodeIfPresent(ScaleType.self, forKey: .scaleType)) ?? d.scaleType
        transpose = try c.decodeIfPresent(Float.self, forKey: .transpose) ?? 0
        reverbDecay = try c.decodeIfPresent(Float.self, forKey: .reverbDecay) ?? d.reverbDecay
        reverbDamp = try c.decodeIfPresent(Float.self, forKey: .reverbDamp) ?? d.reverbDamp
        delaySteps = try c.decodeIfPresent(Float.self, forKey: .delaySteps) ?? d.delaySteps
        delayFeedback = try c.decodeIfPresent(Float.self, forKey: .delayFeedback) ?? d.delayFeedback
        delayTone = try c.decodeIfPresent(Float.self, forKey: .delayTone) ?? d.delayTone
        clipSoft = try c.decodeIfPresent(Float.self, forKey: .clipSoft) ?? d.clipSoft
        delayPingPong = try c.decodeIfPresent(Bool.self, forKey: .delayPingPong) ?? d.delayPingPong
        var loadedPads = try c.decodeIfPresent([PadConfig].self, forKey: .pads) ?? d.pads
        while loadedPads.count < Layout.pads { loadedPads.append(PadConfig(kind: PadKind.defaultFor(pad: loadedPads.count))) }
        pads = Array(loadedPads.prefix(Layout.pads))
        steps = try c.decodeIfPresent([StepData].self, forKey: .steps) ?? []
        var lengths = try c.decodeIfPresent([Int].self, forKey: .patternLengths) ?? d.patternLengths
        while lengths.count < Layout.patterns { lengths.append(16) }
        patternLengths = Array(lengths.prefix(Layout.patterns))
        chain = try c.decodeIfPresent([Int].self, forKey: .chain) ?? []
        chainReps = (try? c.decodeIfPresent([Int].self, forKey: .chainReps)) ?? []
        chainOn = try c.decodeIfPresent(Bool.self, forKey: .chainOn) ?? true
        chainSlots = (try? c.decodeIfPresent(Int.self, forKey: .chainSlots)) ?? 16
        arpMode = try c.decodeIfPresent(Int.self, forKey: .arpMode) ?? 0
        arpRate = try c.decodeIfPresent(Float.self, forKey: .arpRate) ?? 1
        trackLengths = (try? c.decodeIfPresent([[Int]].self, forKey: .trackLengths)) ?? []
        fxAutomation = (try? c.decodeIfPresent([[Int]].self, forKey: .fxAutomation)) ?? []
        patternMutes = (try? c.decodeIfPresent([[Int]].self, forKey: .patternMutes)) ?? []
        fxAmounts = (try? c.decodeIfPresent([FxAmountData].self, forKey: .fxAmounts)) ?? []
        fxLevels = (try? c.decodeIfPresent([Float].self, forKey: .fxLevels)) ?? []
        if let slots = try? c.decodeIfPresent([Int].self, forKey: .fxSlots), slots.count == 16 {
            fxSlots = slots.map { $0 >= 0 && $0 < fxCount ? $0 : -1 }
        }
        if let saved = try? c.decodeIfPresent([FxBus].self, forKey: .buses) {
            buses = saved
        } else {
            // ancien projet : la reverb et le delay globaux deviennent les deux bus par défaut
            var rev = FxBus(slot: 0, type: .reverb, name: "rev 1")
            rev[.decay] = reverbDecay
            rev[.lowcut] = 120
            rev[.highcut] = 12000
            rev[.damp] = reverbDamp
            var dly = FxBus(slot: 1, type: .delay, name: "dly 1")
            dly[.time] = delaySteps
            dly[.feedback] = delayFeedback
            dly[.highcut] = 500 * powf(36, delayTone)
            dly[.pingpong] = delayPingPong ? 1 : 0
            buses = [rev, dly]
        }
    }
}
