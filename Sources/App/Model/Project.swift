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

let noteNames = ["Do", "Do#", "Ré", "Ré#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]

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

    init() {}

    init(sampleFile: String, name: String) {
        self.sampleFile = sampleFile
        self.name = name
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
    }
}

struct StepData: Codable {
    var pattern: Int
    var pad: Int
    var step: Int
    var velocity: Float
    var note: Float
}

struct Project: Codable {
    var version = 1
    var tempo: Float = 130
    var swing: Float = 0
    var scaleRoot = 0
    var scaleType = ScaleType.minor
    var pads = [PadConfig](repeating: PadConfig(), count: Layout.pads)
    var steps: [StepData] = []
    var patternLengths = [Int](repeating: 16, count: Layout.patterns)
    var chain: [Int] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Project()
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
        tempo = try c.decodeIfPresent(Float.self, forKey: .tempo) ?? d.tempo
        swing = try c.decodeIfPresent(Float.self, forKey: .swing) ?? d.swing
        scaleRoot = try c.decodeIfPresent(Int.self, forKey: .scaleRoot) ?? d.scaleRoot
        scaleType = (try? c.decodeIfPresent(ScaleType.self, forKey: .scaleType)) ?? d.scaleType
        var loadedPads = try c.decodeIfPresent([PadConfig].self, forKey: .pads) ?? d.pads
        while loadedPads.count < Layout.pads { loadedPads.append(PadConfig()) }
        pads = Array(loadedPads.prefix(Layout.pads))
        steps = try c.decodeIfPresent([StepData].self, forKey: .steps) ?? []
        var lengths = try c.decodeIfPresent([Int].self, forKey: .patternLengths) ?? d.patternLengths
        while lengths.count < Layout.patterns { lengths.append(16) }
        patternLengths = Array(lengths.prefix(Layout.patterns))
        chain = try c.decodeIfPresent([Int].self, forKey: .chain) ?? []
    }
}
