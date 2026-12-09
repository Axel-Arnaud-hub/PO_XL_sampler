import Foundation
import SwiftUI

enum PadMode: String, CaseIterable, Identifiable {
    case sounds = "sounds"
    case play = "play"
    case steps = "steps"
    case fx = "fx"
    case mix = "mix"
    case patterns = "pat"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .sounds: return "square.grid.2x2"
        case .play: return "pianokeys"
        case .steps: return "circle.grid.3x3"
        case .fx: return "sparkles"
        case .mix: return "slider.vertical.3"
        case .patterns: return "square.stack"
        }
    }
}

let fxNames = ["loop 16", "loop 12", "loop short", "loop shorter",
               "unison", "unison low", "octave +", "octave −",
               "stutter 4", "stutter 3", "reverse", "filter lp",
               "filter hp", "disto", "reverb", "bitcrush",
               "scratch", "scratch fast", "repeat", "tape stop",
               "ring mod", "pump", "half speed", "pitch dive",
               "delay throw", "wow", "roll accel", "glitch",
               "freeze", "noise riser"]

/// Intensités des effets enregistrées 8 fois par pas (SC_FX_SUBSTEPS).
let fxSubsteps = 8

/// Nombre d'effets punch-in du moteur (SC_NUM_FX).
let fxCount = fxNames.count

let bankNames = ["A", "B", "C", "D"]

/// Audio mono gardé pour la loupe de l'éditeur de slices (un seul fichier à la fois).
private struct ZoomCache {
    let file: String
    let mono: [Float]
}

private struct SampleInfo {
    let id: Int32
    let frames: Int
    let peaks: [Float]
}

/// Valeurs qui changent 30 fois par seconde. Elles sont isolées ici pour que
/// seules les petites vues qui les affichent se redessinent : le reste de
/// l'écran (boutons, menus) n'est plus perturbé pendant la lecture.
final class LiveState: ObservableObject {
    @Published var currentStep = -1
    @Published var trackStep = -1   // pas en cours de la séquence du pad choisi
    @Published var playingPattern = 0
    @Published var activeMask: UInt32 = 0
    @Published var voiceCounts = [Int](repeating: 0, count: 16)  // voix qui sonnent, par pad de la banque
    @Published var peak: Float = 0
    @Published var stepsTick = 0
    @Published var chainSlot = -1   // case de la chaîne en lecture
    @Published var chainRep = 0     // répétition en cours dans cette case
    @Published var scopeMin = [Float](repeating: 0, count: 128)
    @Published var scopeMax = [Float](repeating: 0, count: 128)
}

/// État de l'appli, côté interface. Toutes les méthodes s'appellent sur le thread principal.
final class AppState: ObservableObject {
    let audio = AudioEngine()
    let live = LiveState()
    let browser = SampleBrowser()

    @Published var project = Project()
    @Published private(set) var projectID: String?   // dossier du projet ouvert
    @Published var showHome = true                     // écran d'accueil au lancement
    @Published var showVisualizer = false              // visualiseur plein écran (appui long sur la mascotte)
    @Published var editingStep: StepRef?               // appui long sur un pas
    @Published var noFxHeld = false
    @Published var bank = 0
    @Published var selectedPad = 0          // 0..63
    @Published var mode: PadMode = .sounds {
        didSet { if mode != oldValue { releaseArpKeys() } }
    }
    @Published var pattern = 0              // pattern affiché et édité
    @Published var pageSel = 0              // page de 16 pas choisie
    /// Page de 16 pas affichée, ramenée dans la séquence du pad choisi (un pad de 16 pas après un pad de 64
    /// restait sur la page 3 : la grille paraissait vide et les boutons de page étaient cachés).
    var page: Int {
        get { min(pageSel, max(0, (trackLength + 15) / 16 - 1)) }
        set { pageSel = newValue }
    }
    /// Grille fx en mode « edit » : toucher une case ouvre le choix de l'effet.
    @Published var fxEditMode = false {
        didSet { if fxEditMode { releaseAllFx() } else { fxSlotPicking = nil } }
    }
    @Published var fxSlotPicking: Int? = nil
    /// Effet sous une case de la grille (propre au projet), nil si la case est vide.
    func fxIndex(_ cell: Int) -> Int? {
        guard cell >= 0 && cell < project.fxSlots.count else { return nil }
        let fx = project.fxSlots[cell]
        return fx >= 0 && fx < fxCount ? fx : nil
    }
    /// Cases dont l'effet se règle au doigt.
    var fxDragCells: Set<Int> {
        Set((0..<Layout.padsPerBank).filter { fxIndex($0).map { AppState.fxWithAmount.contains($0) } ?? false })
    }
    /// Grille fx des nouveaux projets (réglée depuis l'accueil), gardée dans les réglages de l'appli.
    static var defaultFxSlots: [Int] {
        get {
            if let a = UserDefaults.standard.array(forKey: "defaultFxSlots") as? [Int], a.count == 16 {
                return a.map { $0 >= -1 && $0 < fxCount ? $0 : -1 }
            }
            return Array(0..<16)
        }
        set { UserDefaults.standard.set(newValue, forKey: "defaultFxSlots") }
    }

    func setFxSlot(_ cell: Int, fx: Int) {
        guard cell >= 0 && cell < project.fxSlots.count else { return }
        releaseAllFx()
        project.fxSlots[cell] = fx
        markDirty()
    }
    @Published var isPlaying = false
    @Published var liveRecord = false
    @Published var metronome = false
    @Published var samplingArmed = false
    /// Resample en cours : on choisit la source puis la destination.
    @Published var resampleStage: ResampleStage? = nil
    /// Copier-coller de pad : pad source en attente de sa destination.
    @Published var copySource: Int? = nil
    /// Coller aussi les pas du pad (tous les patterns).
    @Published var copyWithSteps = false
    @Published var resampleSource: ResampleSource = .piste
    @Published var recordingPad: Int?
    @Published var stepsVersion = 0
    @Published var muteVersion = 0          // mutes par pattern (lus dans le moteur)
    @Published var message: String?
    @Published var exporting = false       // stems en cours de rendu
    @Published var soloMode = false
    @Published var chainMode = false
    @Published var velocityByPosition = false
    @Published var trimThresholdDb: Float = -50
    @Published var normalizeRecordings = true
    @Published var haptics: Bool = UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true {
        didSet { UserDefaults.standard.set(haptics, forKey: "haptics") }
    }
    @Published var appearance: Appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .dark {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
    }
    @Published var accent: Accent = Accent(rawValue: UserDefaults.standard.string(forKey: "accent") ?? "") ?? .lime {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "accent") }
    }

    /// Dernière note (mélodique) ou slice (batterie) jouée par pad, utilisée en mode Pas.
    private(set) var lastVariation = [Int](repeating: 0, count: Layout.pads)
    private var zoomCache: ZoomCache?

    private var samples: [String: SampleInfo] = [:]
    private var timer: Timer?
    private var dirty = false
    private var lastChange = Date()
    private var scopeVersion: UInt32 = 0
    private var scopeMinBuf = [Float](repeating: 0, count: 128)
    private var scopeMaxBuf = [Float](repeating: 0, count: 128)

    private let fm = FileManager.default
    private var documents: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var projectsRoot: URL { documents.appendingPathComponent("Projets") }
    private var projectDir: URL { projectsRoot.appendingPathComponent(projectID ?? "_") }
    private var samplesDir: URL { projectDir.appendingPathComponent("Samples") }
    private var projectURL: URL { projectDir.appendingPathComponent("projet.json") }

    var core: OpaquePointer { audio.core }

    init() {
        try? fm.createDirectory(at: projectsRoot, withIntermediateDirectories: true)
        migrateLegacyProject()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)  // continue pendant qu'on glisse un curseur
        timer = t
    }

    // MARK: - Boucle d'affichage (30 fois par seconde)

    private var voiceBuf = [Int32](repeating: 0, count: 16)

    private func tick() {
        let step = Int(sc_get_step(core))
        if step != live.currentStep { live.currentStep = step }
        let ts = Int(sc_get_track_step(core, Int32(selectedPad)))
        if ts != live.trackStep { live.trackStep = ts }
        let pat = Int(sc_get_pattern(core))
        if pat != live.playingPattern { live.playingPattern = pat }
        let (slot, rep) = chainSlotAt(Int(sc_get_chain_index(core)))
        if slot != live.chainSlot { live.chainSlot = slot }
        if rep != live.chainRep { live.chainRep = rep }
        let mask = UInt32(sc_active_pads(core, Int32(bank)))
        if mask != live.activeMask { live.activeMask = mask }
        voiceBuf.withUnsafeMutableBufferPointer { sc_pad_voice_counts(core, Int32(bank), $0.baseAddress) }
        let counts = voiceBuf.map { Int($0) }
        if counts != live.voiceCounts { live.voiceCounts = counts }
        let p = max(sc_read_peak(core), live.peak * 0.85)
        let shown = p < 0.002 ? 0 : p
        if abs(shown - live.peak) > 0.01 || (shown == 0 && live.peak != 0) { live.peak = shown }
        if liveRecord && isPlaying { live.stepsTick &+= 1 }
        if mode == .mix {
            let v = scopeMinBuf.withUnsafeMutableBufferPointer { mn in
                scopeMaxBuf.withUnsafeMutableBufferPointer { mx in
                    sc_read_scope(core, mn.baseAddress, mx.baseAddress, Int32(128))
                }
            }
            if v != scopeVersion {
                scopeVersion = v
                live.scopeMin = scopeMinBuf
                live.scopeMax = scopeMaxBuf
            }
        }
        sc_collect_garbage(core)
        if dirty && Date().timeIntervalSince(lastChange) > 3 { save() }
    }

    func markDirty() {
        dirty = true
        lastChange = Date()
    }

    // MARK: - Pads

    func padIndex(_ index: Int) -> Int { bank * Layout.padsPerBank + index }

    func hasSample(_ pad: Int) -> Bool { project.pads[pad].sampleFile != nil }

    func padLabel(_ pad: Int) -> String {
        "\(bankNames[pad / Layout.padsPerBank])\(pad % Layout.padsPerBank + 1)"
    }

    var selected: PadConfig { project.pads[selectedPad] }

    func setMode(_ newMode: PadMode) {
        if mode == .fx { releaseAllFx() }
        if newMode != .sounds { resampleStage = nil; copySource = nil }
        mode = newMode
    }

    func setBank(_ b: Int) {
        bank = b
    }

    func padDown(_ index: Int, velocity: Float) {
        if let src = copySource {
            pastePad(from: src, to: padIndex(index))
            return
        }
        if resampleStage != nil {
            resamplePad(padIndex(index))
            return
        }
        let vel = velocityByPosition ? velocity : 1
        // ● armé à l'arrêt : le premier coup lance la lecture et s'enregistre sur le pas 1
        if liveRecord && !isPlaying && !samplingArmed && (mode == .sounds || mode == .play || mode == .fx) {
            togglePlay()
        }
        switch mode {
        case .sounds:
            let pad = padIndex(index)
            selectedPad = pad
            if samplingArmed {
                beginSampling(pad: pad)
            } else {
                sc_trigger(core, Int32(pad), vel, 0, -1)
            }
        case .play:
            let pad = selectedPad
            if project.arpMode > 0 {
                let drum = project.pads[pad].kind == .drum
                let semis = drum ? 0 : keySemitones(index)
                sc_arp_key(core, Int32(index), 1, Int32(pad), vel, Float(semis), drum ? Int32(index) : -1)
                lastVariation[pad] = drum ? index : semis
                return
            }
            if project.pads[pad].kind == .drum {
                sc_trigger(core, Int32(pad), vel, 0, Int32(index))
                lastVariation[pad] = index
            } else {
                let semis = keySemitones(index)
                sc_trigger(core, Int32(pad), vel, Float(semis), -1)
                lastVariation[pad] = semis
            }
        case .steps:
            toggleStep(page * Layout.padsPerBank + index)
        case .fx:
            if fxEditMode { fxSlotPicking = index; return }
            if let fx = fxIndex(index) { sc_set_fx(core, Int32(fx), 1) }
        case .mix:
            let pad = padIndex(index)
            if soloMode {
                project.pads[pad].soloed.toggle()
                applyMix(pad)
            } else {
                sc_set_pattern_mute(core, Int32(pattern), Int32(pad), isMuted(pad) ? 0 : 1)
                muteVersion &+= 1
            }
            markDirty()
        case .patterns:
            if chainMode {
                chainAssign(index)
            } else {
                pattern = index
                sc_set_pattern(core, Int32(index))
                page = 0
                stepsVersion &+= 1
            }
            markDirty()
        }
    }

    func padUp(_ index: Int) {
        switch mode {
        case .fx: if !fxEditMode, let fx = fxIndex(index) { sc_set_fx(core, Int32(fx), 0) }
        case .sounds:
            if recordingPad != nil { endSampling() } else { sc_release(core, Int32(padIndex(index)), 0, -1) }
        case .play:
            if project.arpMode > 0 {
                sc_arp_key(core, Int32(index), 0, 0, 0, 0, -1)
                return
            }
            // doigt levé : arrête les notes en boucle « tenu »
            let pad = selectedPad
            if project.pads[pad].kind == .drum {
                sc_release(core, Int32(pad), 0, Int32(index))
            } else {
                sc_release(core, Int32(pad), Float(keySemitones(index)), -1)
            }
        default: break
        }
    }

    // MARK: - Intensité des fx punch-in (glisser sur le pad tenu)

    /// Effets dont l'intensité se règle au doigt : filtres, disto, reverb, bitcrush, tape stop, ring mod, pump, pitch dive.
    static let fxWithAmount: Set<Int> = [11, 12, 13, 14, 15, 19, 20, 21, 23, 24, 25, 27, 28, 29]

    /// Dernière intensité de chaque effet (0…1), mise à jour au relâché du doigt.
    @Published private(set) var fxLevels: [Float] = (0..<fxCount).map { sc_fx_default_amount(Int32($0)) }
    /// Valeur pendant le glisser (non publiée : la jauge est dessinée par la grille).
    private var liveFxLevels: [Float] = (0..<fxCount).map { sc_fx_default_amount(Int32($0)) }

    func fxLevel(_ fx: Int) -> Float { liveFxLevels[fx] }

    func setFxLevel(_ fx: Int, _ value: Float, commit: Bool) {
        guard AppState.fxWithAmount.contains(fx) else { return }
        let v = min(1, max(0, value))
        liveFxLevels[fx] = v
        sc_set_fx_amount(core, Int32(fx), v)
        if commit, fxLevels[fx] != v {
            fxLevels[fx] = v
            markDirty()
        }
    }

    func releaseAllFx() {
        for fx in 0..<fxCount { sc_set_fx(core, Int32(fx), 0) }
    }

    func keySemitones(_ index: Int) -> Int {
        let iv = project.scaleType.intervals
        return project.scaleRoot + (index / iv.count) * 12 + iv[index % iv.count]
    }

    func noteLabel(_ semis: Int) -> String {
        "\(noteNames[((semis % 12) + 12) % 12])\(Int(floor(Double(semis) / 12)) + 3)"
    }

    func preview(_ pad: Int) {
        sc_trigger(core, Int32(pad), 1, 0, -1)
        // note tenue (boucle ou grain) : on la relâche au bout de 2 s
        let cfg = project.pads[pad]
        if (cfg.loop || cfg.playMode == .grain) && cfg.holdSteps == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                sc_release(self.core, Int32(pad), 0, -1)
            }
        }
    }

    func previewSlice(_ pad: Int, _ slice: Int) {
        if project.pads[pad].kind == .drum { lastVariation[pad] = slice }
        sc_trigger(core, Int32(pad), 1, 0, Int32(slice))
    }

    // MARK: - Paramètres envoyés au moteur

    func apply(_ pad: Int) {
        let cfg = project.pads[pad]
        let id = cfg.sampleFile.flatMap { samples[$0]?.id } ?? -1
        sc_set_pad_sample(core, Int32(pad), id)
        sc_set_pad_kind(core, Int32(pad), cfg.kind == .drum ? 1 : 0)
        sc_set_pad_poly(core, Int32(pad), Int32(cfg.poly))
        if let bass = cfg.bass {
            let values = bass.array
            sc_set_pad_bass(core, Int32(pad), values, Int32(values.count))
        } else {
            sc_set_pad_bass(core, Int32(pad), nil, 0)
        }
        applySlices(pad)
        applyParams(pad)
        applyMix(pad)
    }

    func applyParams(_ pad: Int) {
        var c = project.pads[pad]
        // effets hors du rack ou coupés : valeurs neutres envoyées au moteur (les réglages restent)
        if !c.fxOn(.drive) { c.driveType = 0 }
        if !c.fxOn(.lofi) { c.lofiBits = 24; c.lofiRate = 48_000 }
        if !c.fxOn(.sends) { c.reverb = 0; c.delay = 0 }
        if !c.fxOn(.sidechain) { c.scDepth = 0 }
        let eqOn = c.fxOn(.eq)
        let (third, fifth) = project.scaleType.resonatorIntervals
        let resRoot = Float(12 * (c.resOctave + 1) + project.scaleRoot)
        let values: [(PadParam, Float)] = [
            (.gain, c.gain), (.pan, c.pan), (.pitch, c.pitch), (.start, c.start), (.end, c.end),
            (.attack, c.attack), (.release, c.release), (.filter, c.filter), (.reso, c.reso),
            (.reverse, c.reverse ? 1 : 0), (.reverb, c.reverb),
            (.delay, c.delay), (.driveType, Float(c.driveType)), (.drive, c.drive), (.driveTone, c.driveTone),
            (.driveMix, c.driveMix), (.lofiBits, c.lofiBits),
            (.lofiRate, c.lofiRate >= 47_900 ? 192_000 : c.lofiRate),
            (.scDepth, c.scDepth), (.scLength, c.scLength), (.scCurve, c.scCurve), (.scMask, Float(c.scMask)),
            (.mode, Float(c.playMode.rawValue)), (.speed, c.speed), (.sync, c.sync),
            (.grainSize, c.grainSize), (.grainDensity, c.grainDensity), (.grainSpray, c.grainSpray),
            (.grainScan, c.grainScan), (.grainSpread, c.grainSpread),
            (.loop, c.loop ? 1 : 0), (.loopStart, c.loopStart), (.loopEnd, c.loopEnd), (.holdSteps, c.holdSteps),
            (.reverbBus, Float(c.reverbBus)), (.delayBus, Float(c.delayBus)), (.nudge, c.nudge),
            (.stretchBpm, c.stretchBpm), (.level, c.level),
            (.comp, c.fxOn(.comp) ? max(0.001, c.comp) : 0), (.compPunch, c.compPunch),
            (.eqLow, eqOn ? c.eqLow : 0), (.eqMid, eqOn ? c.eqMid : 0), (.eqMidFreq, c.eqMidFreq), (.eqHigh, eqOn ? c.eqHigh : 0),
            (.chorus, c.fxOn(.chorus) ? c.chorus : 0), (.chorusRate, c.chorusRate),
            (.res, c.fxOn(.res) ? c.res : 0), (.resDecay, c.resDecay),
            (.resRoot, resRoot), (.resN2, Float(third)), (.resN3, Float(fifth)),
            (.ott, c.fxOn(.ott) ? c.ott : 0), (.ottTime, c.ottTime), (.ottIn, c.ottIn), (.ottOut, c.ottOut),
            (.ottUp, c.ottUp), (.ottDown, c.ottDown), (.ottLow, c.ottLow), (.ottMid, c.ottMid), (.ottHigh, c.ottHigh),
        ]
        for (param, value) in values { sc_set_pad_param(core, Int32(pad), param.rawValue, value) }
        markDirty()
    }

    func applyGlobals() {
        let p = project
        let values: [(GlobalParam, Float)] = [
            (.reverbDecay, p.reverbDecay), (.reverbDamp, p.reverbDamp), (.delaySteps, p.delaySteps),
            (.delayFeedback, p.delayFeedback), (.delayTone, p.delayTone), (.delayPingPong, p.delayPingPong ? 1 : 0),
            (.clipSoft, p.clipSoft),
        ]
        for (param, value) in values { sc_set_global(core, param.rawValue, value) }
        markDirty()
    }

    // MARK: - Bus d'effets (onglet mix)

    /// Bus dont le réglage est ouvert (appui long sur le bus).
    struct BusRef: Identifiable, Equatable {
        let slot: Int
        var id: Int { slot }
    }
    @Published var editingBus: BusRef? = nil
    private var irSignature: [Int: String] = [:]   // évite de recalculer une réponse inchangée

    func bus(_ slot: Int) -> FxBus? { project.buses.first { $0.slot == slot } }

    func applyBuses() {
        for slot in 0..<FxBus.maxBuses {
            if let b = bus(slot) {
                sc_set_bus_type(core, Int32(slot), Int32(b.type.rawValue))
                applyBusParams(slot)
                applyBusIR(slot, immediate: true)
            } else {
                sc_set_bus_type(core, Int32(slot), -1)
                irSignature[slot] = nil
            }
        }
    }

    func applyBusParams(_ slot: Int) {
        guard let b = bus(slot) else { return }
        for p in BusParam.allCases { sc_set_bus_param(core, Int32(slot), Int32(p.rawValue), b[p]) }
    }

    func setBusParam(_ slot: Int, _ p: BusParam, _ value: Float) {
        guard let i = project.buses.firstIndex(where: { $0.slot == slot }) else { return }
        project.buses[i][p] = value
        sc_set_bus_param(core, Int32(slot), Int32(p.rawValue), value)
        markDirty()
    }

    func updateBus(_ slot: Int, _ change: (inout FxBus) -> Void) {
        guard let i = project.buses.firstIndex(where: { $0.slot == slot }) else { return }
        change(&project.buses[i])
        applyBusParams(slot)
        applyBusIR(slot)
        markDirty()
    }

    private var irWork: [Int: DispatchWorkItem] = [:]

    /// Prépare la réponse impulsionnelle d'un bus de convolution (intégrée ou importée).
    /// Pendant un réglage au doigt, le calcul attend que le curseur se pose (0,2 s).
    func applyBusIR(_ slot: Int, immediate: Bool = false) {
        irWork[slot]?.cancel()
        if immediate {
            buildBusIR(slot)
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.buildBusIR(slot) }
        irWork[slot] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func buildBusIR(_ slot: Int) {
        guard let b = bus(slot), b.type == .convo else {
            if irSignature[slot] != nil { sc_set_bus_ir(core, Int32(slot), nil, nil, 0) }
            irSignature[slot] = nil
            return
        }
        let sig = "\(b.irKind)|\(b.irFile ?? "")|\(b.irLength)|\(b.irReverse)"
        guard irSignature[slot] != sig else { return }
        irSignature[slot] = sig
        let sr = audio.sampleRate
        let maxFrames = Int(4 * sr)
        var left: [Float], right: [Float]
        if b.irKind >= 0 {
            left = [Float](repeating: 0, count: maxFrames)
            right = [Float](repeating: 0, count: maxFrames)
            let n = Int(sc_make_ir(Int32(b.irKind), 4 * max(0.05, b.irLength), sr, &left, &right, Int32(maxFrames)))
            left.removeSubrange(n...)
            right.removeSubrange(n...)
        } else if let file = b.irFile,
                  let data = try? SampleIO.load(url: samplesDir.appendingPathComponent(file), targetRate: sr) {
            let n = min(maxFrames, max(64, Int(Float(data.frames) * max(0.05, b.irLength))))
            left = Array(data.left.prefix(n))
            right = Array(data.right.prefix(n))
            // fondu de fin, puis énergie ramenée au niveau des réponses intégrées
            let fade = min(n, Int(0.03 * sr))
            for i in 0..<fade {
                let g = Float(i) / Float(max(1, fade))
                left[n - 1 - i] *= g
                right[n - 1 - i] *= g
            }
            var e: Float = 0
            for i in 0..<n { e += left[i] * left[i] + right[i] * right[i] }
            if e > 0 {
                let g = sqrtf(0.5 / e)
                for i in 0..<n { left[i] *= g; right[i] *= g }
            }
        } else {
            sc_set_bus_ir(core, Int32(slot), nil, nil, 0)
            return
        }
        if b.irReverse && b.irKind != 7 {
            left.reverse()
            right.reverse()
        }
        sc_set_bus_ir(core, Int32(slot), left, right, Int32(left.count))
    }

    /// Ajoute un bus dans le premier emplacement libre (2 convolutions au plus : elles coûtent cher).
    func addBus(_ type: BusType) {
        let used = Set(project.buses.map { $0.slot })
        guard let slot = (0..<FxBus.maxBuses).first(where: { !used.contains($0) }) else {
            message = "8 buses max"
            return
        }
        if type == .convo && project.buses.filter({ $0.type == .convo }).count >= 2 {
            message = "2 convolutions max"
            return
        }
        let n = project.buses.filter { $0.type == type }.count + 1
        project.buses.append(FxBus(slot: slot, type: type, name: "\(type.short) \(n)"))
        project.buses.sort { $0.slot < $1.slot }
        applyBuses()
        markDirty()
        editingBus = BusRef(slot: slot)
    }

    func removeBus(_ slot: Int) {
        guard let b = bus(slot) else { return }
        project.buses.removeAll { $0.slot == slot }
        // les pads qui envoyaient là passent au premier bus du même genre
        let fallback = project.buses.first { $0.type.isReverbLike == b.type.isReverbLike }?.slot ?? slot
        for p in project.pads.indices {
            if project.pads[p].reverbBus == slot { project.pads[p].reverbBus = fallback }
            if project.pads[p].delayBus == slot { project.pads[p].delayBus = fallback }
        }
        applyBuses()
        for p in project.pads.indices { applyParams(p) }
        editingBus = nil
        markDirty()
    }

    func toggleBusMute(_ slot: Int) {
        guard let b = bus(slot) else { return }
        setBusParam(slot, .mute, b.muted ? 0 : 1)
    }

    /// Bus proposés pour l'envoi reverb (reverb + convolution) ou delay.
    func sendTargets(reverb: Bool) -> [FxBus] {
        project.buses.filter { reverb ? $0.type.isReverbLike : $0.type == .delay }
    }

    func setSendBus(pad: Int, reverb: Bool, slot: Int) {
        if reverb { project.pads[pad].reverbBus = slot } else { project.pads[pad].delayBus = slot }
        applyParams(pad)
    }

    /// Importe une réponse impulsionnelle (fichier audio) dans le projet.
    func importIR(_ url: URL, slot: Int) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try SampleIO.load(url: url, targetRate: audio.sampleRate)
            try? fm.createDirectory(at: samplesDir, withIntermediateDirectories: true)
            let file = "ir-" + UUID().uuidString + ".caf"
            try SampleIO.write(data, to: samplesDir.appendingPathComponent(file))
            updateBus(slot) {
                $0.irKind = -1
                $0.irFile = file
                $0.irName = url.deletingPathExtension().lastPathComponent.lowercased()
                $0.irLength = 1
            }
            message = String(format: "IR imported · %.1f s", Double(data.frames) / audio.sampleRate)
        } catch {
            message = "\(url.lastPathComponent) : \(error.localizedDescription)"
        }
    }

    func applyPreset(_ preset: DrivePreset, pad: Int) {
        project.pads[pad].driveType = preset.type.rawValue
        project.pads[pad].drive = preset.drive
        project.pads[pad].driveTone = preset.tone
        project.pads[pad].driveMix = preset.mix
        applyParams(pad)
    }

    /// Copie les effets d'insert d'un pad vers tous les pads de sa banque.
    func copyFxToBank(from pad: Int) {
        let src = project.pads[pad]
        let first = (pad / Layout.padsPerBank) * Layout.padsPerBank
        for p in first..<(first + Layout.padsPerBank) where p != pad {
            project.pads[p].delay = src.delay
            project.pads[p].reverb = src.reverb
            project.pads[p].reverbBus = src.reverbBus
            project.pads[p].delayBus = src.delayBus
            project.pads[p].driveType = src.driveType
            project.pads[p].drive = src.drive
            project.pads[p].driveTone = src.driveTone
            project.pads[p].driveMix = src.driveMix
            project.pads[p].lofiBits = src.lofiBits
            project.pads[p].lofiRate = src.lofiRate
            project.pads[p].scDepth = src.scDepth
            project.pads[p].scLength = src.scLength
            project.pads[p].scCurve = src.scCurve
            project.pads[p].scMask = src.scMask
            for k in [\PadConfig.comp, \.compPunch, \.eqLow, \.eqMid, \.eqMidFreq, \.eqHigh, \.chorus, \.chorusRate,
                      \.res, \.resDecay, \.ott, \.ottTime, \.ottIn, \.ottOut, \.ottUp, \.ottDown, \.ottLow, \.ottMid, \.ottHigh] {
                project.pads[p][keyPath: k] = src[keyPath: k]
            }
            project.pads[p].resOctave = src.resOctave
            project.pads[p].fxRack = src.rack.map(\.rawValue)
            project.pads[p].fxBypass = src.fxBypass
            applyParams(p)
        }
        message = "fx copied to bank \(bankNames[pad / Layout.padsPerBank])"
    }

    func sidechainCurve(depth: Float, curve: Float, points: Int = 64) -> [Float] {
        var out = [Float](repeating: 1, count: points)
        out.withUnsafeMutableBufferPointer { sc_sidechain_curve(depth, curve, $0.baseAddress, Int32(points)) }
        return out
    }

    func applyMix(_ pad: Int) {
        sc_set_mute(core, Int32(pad), project.pads[pad].muted ? 1 : 0)
        sc_set_solo(core, Int32(pad), project.pads[pad].soloed ? 1 : 0)
    }

    /// Mute du pad sur le pattern affiché.
    func isMuted(_ pad: Int) -> Bool {
        sc_get_pattern_mute(core, Int32(pattern), Int32(pad)) == 1
    }

    func clearMutes() {
        for pad in 0..<Layout.pads {
            project.pads[pad].muted = false
            project.pads[pad].soloed = false
            sc_set_pattern_mute(core, Int32(pattern), Int32(pad), 0)
            applyMix(pad)
        }
        muteVersion &+= 1
        markDirty()
    }

    /// Polyphonie d'un pad : 1, 2, 4 ou 8 voix.
    func setPoly(_ voices: Int, pad: Int) {
        project.pads[pad].poly = voices
        sc_set_pad_poly(core, Int32(pad), Int32(voices))
        markDirty()
    }

    func setKind(_ kind: PadKind, pad: Int) {
        project.pads[pad].kind = kind
        if kind == .drum && project.pads[pad].slices.isEmpty { rechop(pad: pad, method: .beats) }
        apply(pad)
    }

    // MARK: - Transport

    func togglePlay() {
        isPlaying.toggle()
        sc_set_playing(core, isPlaying ? 1 : 0)
    }

    /// Bouton stop : arrête la lecture et coupe tous les sons.
    func stopAll() {
        if isPlaying {
            isPlaying = false
            sc_set_playing(core, 0)
        }
        releaseAllFx()
        sc_stop_all(core)
    }

    func setNoFx(_ on: Bool) {
        noFxHeld = on
        sc_set_no_fx(core, on ? 1 : 0)
    }

    func clearFxAutomation() {
        sc_clear_fx_automation(core, Int32(pattern))
        message = "pattern fx cleared"
        markDirty()
    }

    func setLiveRecord(_ on: Bool) {
        liveRecord = on
        sc_set_recording(core, on ? 1 : 0)
        if on { markDirty() }
    }

    func setMetronome(_ on: Bool) {
        metronome = on
        sc_set_metronome(core, on ? 1 : 0)
    }

    func setTempo(_ bpm: Float) {
        project.tempo = min(300, max(40, (bpm * 10).rounded() / 10))
        sc_set_tempo(core, project.tempo)
        markDirty()
        scheduleKickTempoRender()
    }

    func setSwing(_ swing: Float) {
        project.swing = swing
        sc_set_swing(core, swing)
        markDirty()
    }

    func setTranspose(_ semis: Float) {
        project.transpose = semis.rounded()
        sc_set_global_pitch(core, project.transpose)
        markDirty()
    }

    // MARK: - Chaîne : 16 à 64 cases, chacune un pattern répété ×1 à ×16

    static let chainSlotsMin = 16, chainSlotsMax = 64
    /// Cases affichées : réglage du projet, jamais moins que la chaîne remplie, par rangées de 8.
    var chainSlots: Int {
        let need = min(Self.chainSlotsMax, project.chain.count)
        let n = max(Self.chainSlotsMin, project.chainSlots, need)
        return min(Self.chainSlotsMax, (n + 7) / 8 * 8)
    }

    /// Ajoute (+1) ou retire (−1) une rangée de 8 cases ; on ne retire que des cases vides.
    func chainRows(_ d: Int) {
        let filledRows = (project.chain.count + 7) / 8 * 8
        let n = chainSlots + 8 * d
        guard n >= Self.chainSlotsMin, n <= Self.chainSlotsMax, d > 0 || n >= filledRows else { return }
        project.chainSlots = n
        chainSel = min(chainSel, n - 1)
        markDirty()
    }
    @Published var chainSel = 0   // case choisie

    func chainReps(_ i: Int) -> Int {
        i < project.chainReps.count ? max(1, project.chainReps[i]) : 1
    }

    /// Recale chainReps sur chain (même longueur).
    private func normalizeChain() {
        var reps = project.chainReps
        while reps.count < project.chain.count { reps.append(1) }
        project.chainReps = Array(reps.prefix(project.chain.count)).map { max(1, min(16, $0)) }
    }

    func applyChain() {
        normalizeChain()
        var flat: [Int32] = []
        if project.chainOn {
            for (i, p) in project.chain.enumerated() {
                flat += Array(repeating: Int32(p), count: chainReps(i))
            }
        }
        flat.withUnsafeBufferPointer { sc_set_chain(core, $0.baseAddress, Int32($0.count)) }
    }

    /// Position dépliée du moteur → (case, répétition).
    func chainSlotAt(_ flat: Int) -> (Int, Int) {
        guard flat >= 0, isPlaying, project.chainOn else { return (-1, 0) }
        var t = flat
        for i in project.chain.indices {
            let r = chainReps(i)
            if t < r { return (i, t) }
            t -= r
        }
        return (-1, 0)
    }

    /// Tap sur un pattern en mode chain : il va dans la case choisie (remplace ou ajoute), puis case suivante.
    func chainAssign(_ pat: Int) {
        normalizeChain()
        let i = min(chainSel, project.chain.count)
        guard i < chainSlots else { return }
        if i < project.chain.count {
            project.chain[i] = pat
        } else {
            project.chain.append(pat)
            project.chainReps.append(1)
        }
        chainSel = min(chainSlots - 1, i + 1)
        pattern = pat
        stepsVersion &+= 1
        applyChain()
        markDirty()
    }

    func chainSelect(_ i: Int) {
        chainSel = min(i, project.chain.count, chainSlots - 1)
    }

    func chainRepeat(_ d: Int) {
        normalizeChain()
        guard chainSel < project.chain.count else { return }
        project.chainReps[chainSel] = max(1, min(16, project.chainReps[chainSel] + d))
        applyChain()
        markDirty()
    }

    func chainMove(_ d: Int) {
        normalizeChain()
        let i = chainSel, j = chainSel + d
        guard i < project.chain.count, j >= 0, j < project.chain.count else { return }
        project.chain.swapAt(i, j)
        project.chainReps.swapAt(i, j)
        chainSel = j
        applyChain()
        markDirty()
    }

    func chainDuplicate() {
        normalizeChain()
        let i = chainSel
        guard i < project.chain.count, project.chain.count < chainSlots else { return }
        project.chain.insert(project.chain[i], at: i + 1)
        project.chainReps.insert(project.chainReps[i], at: i + 1)
        chainSel = i + 1
        applyChain()
        markDirty()
    }

    func chainDelete() {
        normalizeChain()
        let i = chainSel
        guard i < project.chain.count else { return }
        project.chain.remove(at: i)
        project.chainReps.remove(at: i)
        chainSel = min(i, project.chain.count)
        applyChain()
        markDirty()
    }

    /// Joue la chaîne ou seulement le pattern choisi (la chaîne reste en mémoire).
    func toggleChainPlayback() {
        project.chainOn.toggle()
        applyChain()
        if !project.chainOn { sc_set_pattern(core, Int32(pattern)) }
        markDirty()
    }

    // MARK: - Arpégiateur (mode jouer)

    func applyArp() {
        sc_arp_set(core, Int32(project.arpMode), project.arpRate)
    }

    func setArp(mode: Int? = nil, rate: Float? = nil) {
        if let m = mode { project.arpMode = m }
        if let r = rate { project.arpRate = r }
        applyArp()
        markDirty()
    }

    func releaseArpKeys() {
        for k in 0..<16 { sc_arp_key(core, Int32(k), 0, 0, 0, 0, -1) }
    }

    func clearChain() {
        project.chain = []
        project.chainReps = []
        chainSel = 0
        applyChain()
        markDirty()
    }

    // MARK: - Séquenceur

    func stepVelocity(pad: Int, step: Int) -> Float {
        sc_get_step_velocity(core, Int32(pattern), Int32(pad), Int32(step))
    }

    func stepNote(pad: Int, step: Int) -> Int {
        Int(sc_get_step_semitones(core, Int32(pattern), Int32(pad), Int32(step)))
    }

    /// Allume un pas avec la note active : dernière note jouée en mode Jouer,
    /// ou dernière note réglée sur un pas tenu en mode Pas.
    // MARK: - Piano roll

    struct RollNote: Equatable { var key: Int; var len: Int }  // key : demi-tons (mélodique) ou chop ; len 0 = libre

    @Published var rollView = false        // onglet steps : grille ou piano roll
    @Published var fxRollView = false      // onglet fx : pads ou roll (un rang par fx)
    @Published var fxRollPage = 0          // page de 16 pas du roll fx
    @Published var fxVersion = 0           // automation des fx modifiée depuis l'interface
    @Published var rollScaleOnly = false   // roll : notes de la gamme seulement
    @Published var rollTops: [Int: Int] = [:]  // ligne du haut du roll, par pad
    static let rollMaxNotes = 4

    func rollNotes(_ pad: Int, _ step: Int, pattern p: Int? = nil) -> [RollNote] {
        var n = [Int32](repeating: 0, count: 4), l = [Int32](repeating: 0, count: 4)
        let c = Int(sc_get_step_notes(core, Int32(p ?? pattern), Int32(pad), Int32(step), &n, &l, 4))
        return (0..<c).map { RollNote(key: Int(n[$0]), len: Int(l[$0])) }
    }

    func setRollNotes(_ pad: Int, _ step: Int, _ notes: [RollNote], velocity: Float? = nil, pattern p: Int? = nil) {
        let pt = Int32(p ?? pattern)
        let vel = velocity ?? max(0.001, sc_get_step_velocity(core, pt, Int32(pad), Int32(step)))
        let keys = notes.prefix(Self.rollMaxNotes).map { Int32($0.key) }
        let lens = notes.prefix(Self.rollMaxNotes).map { Int32($0.len) }
        keys.withUnsafeBufferPointer { k in
            lens.withUnsafeBufferPointer { l in
                sc_set_step_notes(core, pt, Int32(pad), Int32(step), k.baseAddress, l.baseAddress, Int32(k.count),
                                  vel > 0 ? vel : 1)
            }
        }
    }

    /// Note du roll qui couvre (key, step) : son pas de départ et sa durée.
    func rollNoteCovering(_ pad: Int, key: Int, step: Int) -> (start: Int, note: RollNote)? {
        for t in stride(from: step, through: max(0, step - 64), by: -1) {
            if let n = rollNotes(pad, t).first(where: { $0.key == key }), t + max(1, n.len) > step { return (t, n) }
        }
        return nil
    }

    /// Tap dans le roll : enlève la note touchée, sinon pose une note libre.
    func rollTap(pad: Int, key: Int, step: Int) {
        if let hit = rollNoteCovering(pad, key: key, step: step) {
            var notes = rollNotes(pad, hit.start)
            notes.removeAll { $0.key == key }
            setRollNotes(pad, hit.start, notes)
        } else {
            var notes = rollNotes(pad, step)
            guard notes.count < Self.rollMaxNotes else { message = "4 notes max per step"; return }
            notes.append(RollNote(key: key, len: 0))
            setRollNotes(pad, step, notes, velocity: notes.count == 1 ? 1 : nil)
            if notes.count > 1 && project.pads[pad].poly == 1 { setPoly(4, pad: pad) }
            // on entend la note posée
            let drum = project.pads[pad].kind == .drum
            sc_trigger(core, Int32(pad), 0.9, drum ? 0 : Float(key), drum ? Int32(key) : -1)
        }
        lastVariation[pad] = key
        stepsVersion &+= 1
        markDirty()
    }

    /// Étire (ou raccourcit) la note qui part de `start` : durée en pas, 1 à 64.
    func rollSetLength(pad: Int, key: Int, start: Int, len: Int) {
        var notes = rollNotes(pad, start)
        guard let i = notes.firstIndex(where: { $0.key == key }) else { return }
        let l = max(1, min(64, len))
        guard notes[i].len != l else { return }
        notes[i].len = l
        setRollNotes(pad, start, notes)
        stepsVersion &+= 1
        markDirty()
    }

    /// Pose une note et la tire tout de suite (glisser depuis une case vide).
    func rollAddNote(pad: Int, key: Int, step: Int) -> Bool {
        var notes = rollNotes(pad, step)
        guard notes.count < Self.rollMaxNotes, !notes.contains(where: { $0.key == key }) else { return false }
        notes.append(RollNote(key: key, len: 1))
        setRollNotes(pad, step, notes, velocity: notes.count == 1 ? 1 : nil)
        if notes.count > 1 && project.pads[pad].poly == 1 { setPoly(4, pad: pad) }
        stepsVersion &+= 1
        markDirty()
        return true
    }

    func rollSetVelocity(pad: Int, step: Int, _ v: Float) {
        let notes = rollNotes(pad, step)
        guard !notes.isEmpty else { return }
        setRollNotes(pad, step, notes, velocity: max(0.001, min(1, v)))
        stepsVersion &+= 1
        markDirty()
    }

    /// Lignes du roll, de haut en bas : demi-tons (tous ou ceux de la gamme) ou chops.
    func rollRows(_ pad: Int) -> [Int] {
        let cfg = project.pads[pad]
        if cfg.kind == .drum {
            let n = max(1, cfg.slices.count)
            let top = min(n - 1, rollTops[pad] ?? min(15, n - 1))
            return Array(stride(from: top, through: max(0, top - 15), by: -1))
        }
        var top = rollTops[pad] ?? (project.scaleRoot + 15)
        top = max(-33, min(48, top))
        var rows: [Int] = []
        var k = top
        while rows.count < 16 && k >= -48 {
            if !rollScaleOnly || inScale(k) { rows.append(k) }
            k -= 1
        }
        return rows
    }

    func inScale(_ semis: Int) -> Bool {
        project.scaleType.intervals.contains(((semis - project.scaleRoot) % 12 + 12) % 12)
    }

    func rollScroll(_ pad: Int, up: Bool) {
        let cfg = project.pads[pad]
        if cfg.kind == .drum {
            let n = max(1, cfg.slices.count)
            let top = rollTops[pad] ?? min(15, n - 1)
            rollTops[pad] = max(min(15, n - 1), min(n - 1, top + (up ? 8 : -8)))
        } else {
            let top = rollTops[pad] ?? (project.scaleRoot + 15)
            rollTops[pad] = max(-33, min(48, top + (up ? 6 : -6)))
        }
    }

    // MARK: - Roll fx

    /// Longueur de l'automation des fx du pattern affiché (plus longue séquence du pattern).
    var fxLength: Int { Int(sc_get_fx_len(core, Int32(pattern))) }

    /// Fx du roll : ceux de la grille fx du projet, dans l'ordre, sans doublon.
    var fxRollRows: [Int] {
        var out: [Int] = []
        for fx in project.fxSlots where fx >= 0 && fx < fxCount && !out.contains(fx) { out.append(fx) }
        return out
    }

    func fxMask(step: Int) -> Int { Int(sc_get_fx_automation(core, Int32(pattern), Int32(step))) }

    func setFxCell(step: Int, fx: Int, on: Bool) {
        guard step >= 0 && step < fxLength && fx >= 0 && fx < fxCount else { return }
        let mask = fxMask(step: step)
        let next = on ? mask | (1 << fx) : mask & ~(1 << fx)
        guard next != mask else { return }
        sc_set_fx_automation(core, Int32(pattern), Int32(step), Int32(next))
        if on { sc_set_fx_auto_amount(core, Int32(pattern), Int32(step), Int32(fx), -1) }  // intensité par défaut
        fxVersion &+= 1
        markDirty()
    }

    func fxRollScroll(forward: Bool) {
        let pages = max(1, (fxLength + 15) / 16)
        fxRollPage = max(0, min(pages - 1, fxRollPage + (forward ? 1 : -1)))
    }

    func toggleStep(_ step: Int) {
        guard step < trackLength else { return }
        let on = stepVelocity(pad: selectedPad, step: step) > 0
        sc_set_step(core, Int32(pattern), Int32(selectedPad), Int32(step), on ? 0 : 1,
                    Float(lastVariation[selectedPad]))
        stepsVersion &+= 1
        markDirty()
    }

    var patternLength: Int { Int(sc_get_pattern_length(core, Int32(pattern))) }

    /// Longueur de la séquence du pad choisi dans le pattern affiché.
    var trackLength: Int { Int(sc_get_track_length(core, Int32(pattern), Int32(selectedPad))) }

    /// Fixe la longueur de la séquence du pad choisi. Le pattern dure autant que sa plus longue séquence.
    func setTrackLength(_ steps: Int) {
        let p = Int32(pattern)
        // les pads restés « par défaut » gardent leur longueur actuelle
        for pad in 0..<Layout.pads {
            sc_set_track_length(core, p, Int32(pad), sc_get_track_length(core, p, Int32(pad)))
        }
        sc_set_track_length(core, p, Int32(selectedPad), Int32(steps))
        let longest = (0..<Layout.pads).map { Int(sc_get_track_length(core, p, Int32($0))) }.max() ?? steps
        sc_set_pattern_length(core, p, Int32(longest))
        if page * 16 >= steps { page = 0 }
        stepsVersion &+= 1
        markDirty()
    }

    // MARK: - Réglages d'un pas (appui long)

    struct StepRef: Identifiable, Equatable {
        let pattern: Int
        let pad: Int
        let step: Int
        var id: String { "\(pattern)-\(pad)-\(step)" }
    }

    func longPressStep(_ index: Int) {
        let step = page * Layout.padsPerBank + index
        guard step < trackLength else { return }
        if stepVelocity(pad: selectedPad, step: step) == 0 {
            sc_set_step(core, Int32(pattern), Int32(selectedPad), Int32(step), 1, Float(lastVariation[selectedPad]))
            stepsVersion &+= 1
            markDirty()
        } else {
            // pas déjà allumé : sa note devient la note active des prochains pas
            lastVariation[selectedPad] = stepNote(pad: selectedPad, step: step)
        }
        editingStep = StepRef(pattern: pattern, pad: selectedPad, step: step)
    }

    func stepDetail(_ r: StepRef) -> (note: Int, velocity: Float, start: Float, end: Float, retrig: Int) {
        let (p, pad, s) = (Int32(r.pattern), Int32(r.pad), Int32(r.step))
        return (Int(sc_get_step_semitones(core, p, pad, s)), sc_get_step_velocity(core, p, pad, s),
                sc_get_step_start(core, p, pad, s), sc_get_step_end(core, p, pad, s),
                Int(sc_get_step_retrigger(core, p, pad, s)))
    }

    /// Notes de l'accord du pas (sans la note principale).
    func stepChord(_ r: StepRef) -> [Int] { chordAt(Int32(r.pattern), Int32(r.pad), Int32(r.step)) }

    func chordAt(_ p: Int32, _ pad: Int32, _ s: Int32) -> [Int] {
        var buf = [Int32](repeating: 0, count: 4)
        let n = Int(sc_get_step_chord(core, p, pad, s, &buf, 4))
        return buf.prefix(n).map { Int($0) }
    }

    func setChordAt(_ p: Int32, _ pad: Int32, _ s: Int32, _ notes: [Int]) {
        let arr = notes.prefix(3).map { Int32($0) }
        arr.withUnsafeBufferPointer { sc_set_step_chord(core, p, pad, s, $0.baseAddress, Int32($0.count)) }
    }

    /// Accord du pas ; un pad mono passe en 4 voix pour que toutes les notes sonnent.
    func setStepChord(_ r: StepRef, _ notes: [Int]) {
        setChordAt(Int32(r.pattern), Int32(r.pad), Int32(r.step), notes)
        if !notes.isEmpty && project.pads[r.pad].poly == 1 { setPoly(4, pad: r.pad) }
        stepsVersion &+= 1
        markDirty()
    }

    func setStepDetail(_ r: StepRef, note: Int, velocity: Float, start: Float, end: Float, retrig: Int) {
        let (p, pad, s) = (Int32(r.pattern), Int32(r.pad), Int32(r.step))
        sc_set_step(core, p, pad, s, velocity, Float(note))
        sc_set_step_detail(core, p, pad, s, start, end, Int32(retrig))
        // la note (ou le chop) choisie sur un pas tenu devient la note active du pad
        lastVariation[r.pad] = note
        stepsVersion &+= 1
        markDirty()
    }

    /// Écoute le pas tel qu'il est réglé.
    func auditionStep(_ r: StepRef) {
        let d = stepDetail(r)
        let drum = project.pads[r.pad].kind == .drum
        // les réglages de début et fin ne passent que par le séquenceur : on écoute la note ou le chop
        for n in [d.note] + stepChord(r) {
            sc_trigger(core, Int32(r.pad), max(0.05, d.velocity), drum ? 0 : Float(n), drum ? Int32(n) : -1)
        }
    }

    func clearPattern() {
        sc_clear_pattern(core, Int32(pattern))
        stepsVersion &+= 1
        markDirty()
    }

    func clearTrack() {
        for s in 0..<Layout.maxSteps { sc_set_step(core, Int32(pattern), Int32(selectedPad), Int32(s), 0, 0) }
        stepsVersion &+= 1
        markDirty()
    }

    func copyPattern(to target: Int) {
        sc_copy_pattern(core, Int32(pattern), Int32(target))  // pas, longueurs, fx et mutes
        muteVersion &+= 1
        message = "pattern \(pattern + 1) copied to \(target + 1)"
        markDirty()
    }

    /// Copie la séquence du pad choisi (pas, notes, réglages des pas, longueur) du pattern affiché
    /// vers un autre pattern ; les autres pads de ce pattern ne bougent pas.
    func copyTrack(to target: Int) {
        let (src, dst, pad) = (Int32(pattern), Int32(target), Int32(selectedPad))
        guard src != dst else { return }
        let len = sc_get_track_length(core, src, pad)
        sc_set_track_length(core, dst, pad, len == sc_get_pattern_length(core, src) ? 0 : len)
        for st in 0..<Layout.maxSteps {
            let s = Int32(st)
            let v = sc_get_step_velocity(core, src, pad, s)
            sc_set_step(core, dst, pad, s, v, v > 0 ? sc_get_step_semitones(core, src, pad, s) : 0)
            sc_set_step_detail(core, dst, pad, s, sc_get_step_start(core, src, pad, s),
                               sc_get_step_end(core, src, pad, s), sc_get_step_retrigger(core, src, pad, s))
            setChordAt(dst, pad, s, v > 0 ? chordAt(src, pad, s) : [])
            if v > 0 { setRollNotes(Int(pad), Int(s), rollNotes(Int(pad), Int(s), pattern: Int(src)), velocity: v, pattern: Int(dst)) }
        }
        stepsVersion &+= 1
        message = "\(padLabel(selectedPad).lowercased()) steps → p\(target + 1)"
        markDirty()
    }

    func trackHasSteps(_ pad: Int) -> Bool {
        let len = Int(sc_get_track_length(core, Int32(pattern), Int32(pad)))
        for s in 0..<len where stepVelocity(pad: pad, step: s) > 0 { return true }
        return false
    }

    // MARK: - Copier-coller de pad

    /// « copier » dans l'éditeur du pad : on attend qu'un pad de destination soit touché.
    func beginCopy(from pad: Int) {
        resampleStage = nil
        samplingArmed = false
        setMode(.sounds)
        copySource = pad
    }

    func cancelCopy() {
        copySource = nil
    }

    /// Copie le son et tous les réglages du pad (sample, slices, synthé, fx, envois),
    /// et ses pas si « son + pas » est choisi. Mute et solo de la destination restent.
    func pastePad(from src: Int, to dest: Int) {
        copySource = nil
        guard src != dest else {
            message = "same pad"
            return
        }
        let old = project.pads[dest]
        var cfg = project.pads[src]
        cfg.muted = old.muted
        cfg.soloed = old.soloed
        project.pads[dest] = cfg
        if cfg.kick != nil {
            // rendu propre au pad : modifier l'un ne doit pas changer l'autre
            project.pads[dest].sampleFile = "kick-" + UUID().uuidString
            renderKick(pad: dest)
        } else {
            apply(dest)
        }
        if cfg.bass != nil { bassPeaks[dest] = bassPeaks[src] ?? cfg.bass?.previewPeaks(sampleRate: audio.sampleRate) }
        if copyWithSteps { copySteps(from: src, to: dest) }
        releaseUnusedSamples()
        selectedPad = dest
        stepsVersion &+= 1
        markDirty()
        message = "\(padLabel(src).lowercased()) → \(padLabel(dest).lowercased())" + (copyWithSteps ? " · sound + steps" : " · sound")
    }

    /// Remplace la séquence du pad de destination par celle de la source, dans les 16 patterns.
    private func copySteps(from src: Int, to dest: Int) {
        let (sp, dp) = (Int32(src), Int32(dest))
        for p in 0..<Layout.patterns {
            let pt = Int32(p)
            let len = sc_get_track_length(core, pt, sp)
            sc_set_track_length(core, pt, dp, len == sc_get_pattern_length(core, pt) ? 0 : len)
            for st in 0..<Layout.maxSteps {
                let s = Int32(st)
                let v = sc_get_step_velocity(core, pt, sp, s)
                sc_set_step(core, pt, dp, s, v, v > 0 ? sc_get_step_semitones(core, pt, sp, s) : 0)
                sc_set_step_detail(core, pt, dp, s, sc_get_step_start(core, pt, sp, s),
                                   sc_get_step_end(core, pt, sp, s), sc_get_step_retrigger(core, pt, sp, s))
                setChordAt(pt, dp, s, v > 0 ? chordAt(pt, sp, s) : [])
                if v > 0 {
                    let notes = rollNotes(Int(sp), Int(s), pattern: Int(pt))
                    setRollNotes(Int(dp), Int(s), notes, velocity: v, pattern: Int(pt))
                }
            }
        }
    }

    // MARK: - Resample

    enum ResampleStage: Equatable {
        case source
        case destination(Int)   // pad source
    }

    enum ResampleSource: String, CaseIterable, Identifiable {
        case son, piste, pattern
        var id: String { rawValue }
        var title: String { self == .son ? "sound" : (self == .piste ? "track" : "pattern") }
    }

    /// Appui long sur « sampler » : on passe en resample.
    func beginResample() {
        samplingArmed = false
        setMode(.sounds)
        resampleStage = resampleSource == .pattern ? .destination(selectedPad) : .source
    }

    func cancelResample() {
        resampleStage = nil
    }

    func setResampleSource(_ src: ResampleSource) {
        resampleSource = src
        if src == .pattern {
            resampleStage = .destination(selectedPad)
        } else if case .destination = resampleStage {
            resampleStage = .source
        }
    }

    private func resamplePad(_ pad: Int) {
        switch resampleStage {
        case .source:
            guard project.pads[pad].hasContent else {
                message = "empty pad"
                return
            }
            selectedPad = pad
            resampleStage = .destination(pad)
        case .destination(let src):
            resampleStage = nil
            bounce(from: src, to: pad)
        case nil:
            break
        }
    }

    private func bounce(from src: Int, to dest: Int) {
        let sourceCode: Int32 = resampleSource == .son ? 0 : (resampleSource == .piste ? 1 : 2)
        let maxFrames = Int(audio.sampleRate * 60)
        var left = [Float](repeating: 0, count: maxFrames)
        var right = [Float](repeating: 0, count: maxFrames)
        let n = Int(sc_bounce(core, Int32(src), sourceCode, Int32(pattern), &left, &right, Int32(maxFrames)))
        guard n > 1000 else {
            message = resampleSource == .son ? "nothing to resample" : "empty track"
            return
        }
        left.removeSubrange(n...)
        right.removeSubrange(n...)
        var peak: Float = 0
        for i in 0..<n { peak = max(peak, abs(left[i]), abs(right[i])) }
        guard peak > 0.0005 else {
            message = "silence: nothing to resample"
            return
        }
        let data = AudioData(left: left, right: right, sampleRate: audio.sampleRate)
        let name: String
        switch resampleSource {
        case .son: name = "rs \(project.pads[src].name)"
        case .piste: name = "rs track \(padLabel(src).lowercased())"
        case .pattern: name = "rs pattern \(pattern + 1)"
        }
        do {
            try storeAndAssign(data, name: String(name.prefix(24)), pad: dest)
            selectedPad = dest
            markDirty()
            message = String(format: "resample → %@ · %.1f s", padLabel(dest).lowercased(), Double(n) / audio.sampleRate)
        } catch {
            message = "resample failed: \(error.localizedDescription)"
            Log.write(message ?? "")
        }
    }

    // MARK: - Sampling

    func armSampling(_ on: Bool) {
        resampleStage = nil
        guard on else {
            samplingArmed = false
            return
        }
        setMode(.sounds)
        if audio.hasRecordPermission {
            samplingArmed = true
        } else {
            audio.requestRecordPermission { [weak self] granted in
                self?.samplingArmed = granted
                if !granted {
                    self?.message = "mic access denied"
                }
            }
        }
    }

    private func beginSampling(pad: Int) {
        if audio.startRecording() {
            recordingPad = pad
        } else {
            message = "no audio input"
        }
    }

    private func endSampling() {
        guard let pad = recordingPad else { return }
        recordingPad = nil
        var data = audio.stopRecording()
        do {
            data = try SampleIO.resample(data, to: audio.sampleRate)
            data = SampleIO.trimLeadingSilence(data, thresholdDb: trimThresholdDb)
            guard Double(data.frames) > 0.05 * audio.sampleRate else {
                message = "recording too short"
                return
            }
            if normalizeRecordings { data = SampleIO.normalize(data) }
            let name = "rec \(padLabel(pad).lowercased())"
            try storeAndAssign(data, name: name, pad: pad)
            Log.write("Sample enregistré sur le pad \(pad) : \(data.frames) frames depuis \(audio.inputName)")
        } catch {
            message = "recording failed: \(error.localizedDescription)"
            Log.write(message ?? "")
        }
    }

    /// Écrit l'audio dans le dossier du projet et l'assigne à un pad.
    /// Un pad batterie est découpé automatiquement aux attaques.
    private func storeAndAssign(_ data: AudioData, name: String, pad: Int) throws {
        let file = UUID().uuidString + ".caf"
        try SampleIO.write(data, to: samplesDir.appendingPathComponent(file))
        loadIntoEngine(file: file, data: data)
        let kind = project.pads[pad].kind
        var cfg = PadConfig(sampleFile: file, name: name, kind: kind)
        if kind == .drum {
            let (slices, bpm) = beatSlices(data.mono, sampleRate: data.sampleRate, from: 0, to: data.frames, total: data.frames)
            cfg.slices = slices
            cfg.chopBpm = bpm
        }
        project.pads[pad] = cfg
        apply(pad)
        releaseUnusedSamples()
        save()
    }

    // MARK: - Navigateur de samples

    /// Charge un fichier du navigateur sur le pad. Un pad qui a déjà un sample garde ses réglages
    /// (volume, filtre, effets, envois…) : seuls le sample, ses bornes et ses chops changent.
    func loadFromBrowser(root: UUID, path: String, pad: Int) {
        guard let url = browser.fileURL(root: root, path: path) else {
            message = "folder not found"
            return
        }
        do {
            let data = try SampleIO.load(url: url, targetRate: audio.sampleRate)
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            let old = project.pads[pad]
            try storeAndAssign(data, name: name, pad: pad)
            if old.sampleFile != nil, old.kick == nil, old.bass == nil {
                let fresh = project.pads[pad]
                var cfg = old
                cfg.sampleFile = fresh.sampleFile
                cfg.name = name
                cfg.start = 0
                cfg.end = 1
                cfg.loopStart = 0
                cfg.loopEnd = 1
                cfg.slices = fresh.slices
                cfg.sliceEnds = []
                cfg.chopBpm = fresh.chopBpm
                project.pads[pad] = cfg
                apply(pad)
            }
            project.pads[pad].sourceRoot = root.uuidString
            project.pads[pad].sourcePath = path
            project.pads[pad].sourceDir = url.deletingLastPathComponent().path
            markDirty()
        } catch {
            message = "\(url.lastPathComponent) : \(error.localizedDescription)"
            Log.write(message ?? "")
        }
    }

    /// Origine du sample du pad dans le navigateur, si son dossier est toujours là.
    func browserSource(_ pad: Int) -> (root: UUID, path: String)? {
        let cfg = project.pads[pad]
        guard cfg.kick == nil, cfg.bass == nil, cfg.sampleFile != nil,
              let r = cfg.sourceRoot.flatMap(UUID.init(uuidString:)), let p = cfg.sourcePath,
              browser.roots.contains(where: { $0.id == r }) else { return nil }
        return (r, p)
    }

    /// ◀ ▶ : charge le fichier voisin du même dossier sur le pad choisi, réglages gardés.
    func swapSample(_ delta: Int) {
        let pad = selectedPad
        guard let src = browserSource(pad) else { return }
        let files = browser.siblings(root: src.root, path: src.path)
        guard !files.isEmpty else { return }
        let i = files.firstIndex(of: src.path) ?? 0
        let next = files[(i + delta + files.count) % files.count]
        loadFromBrowser(root: src.root, path: next, pad: pad)
        if !isPlaying { preview(pad) }
    }

    /// Position du sample dans son dossier, « 3/8 ».
    func swapPosition(_ pad: Int) -> String? {
        guard let src = browserSource(pad) else { return nil }
        let files = browser.siblings(root: src.root, path: src.path)
        guard let i = files.firstIndex(of: src.path) else { return nil }
        return "\(i + 1)/\(files.count)"
    }

    // MARK: - Import

    func importFiles(_ urls: [URL]) {
        var pad = selectedPad
        var imported = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try SampleIO.load(url: url, targetRate: audio.sampleRate)
                try storeAndAssign(data, name: url.deletingPathExtension().lastPathComponent.lowercased(), pad: pad)
                let dir = url.deletingLastPathComponent().path
                project.pads[pad].sourceDir = dir
                UserDefaults.standard.set(dir, forKey: "lastImportDir")
                markDirty()
                imported += 1
                pad += 1
                if pad % Layout.padsPerBank == 0 { break }  // on reste dans la banque
            } catch {
                message = "\(url.lastPathComponent) : \(error.localizedDescription)"
                Log.write(message ?? "")
            }
        }
        if imported > 1 { message = "\(imported) samples imported" }
    }

    // MARK: - Échantillons en mémoire

    @discardableResult
    private func loadIntoEngine(file: String, data: AudioData) -> Bool {
        let id: Int32
        if let existing = samples[file] {
            id = existing.id
        } else {
            let used = Set(samples.values.map { $0.id })
            guard let free = (0..<Int32(256)).first(where: { !used.contains($0) }) else {
                message = "too many samples (256 max)"
                return false
            }
            id = free
        }
        let ok = sc_load_sample(core, id, data.left, data.right, Int32(data.frames)) == 1
        if ok { samples[file] = SampleInfo(id: id, frames: data.frames, peaks: SampleIO.peaks(data)) }
        return ok
    }

    private func ensureLoaded(_ file: String) {
        guard samples[file] == nil else { return }
        let url = samplesDir.appendingPathComponent(file)
        do {
            let data = try SampleIO.load(url: url, targetRate: audio.sampleRate)
            loadIntoEngine(file: file, data: data)
        } catch {
            Log.write("Impossible de charger \(file) : \(error.localizedDescription)")
        }
    }

    private func releaseUnusedSamples() {
        let used = Set(project.pads.compactMap { $0.sampleFile })
        for (file, info) in samples where !used.contains(file) {
            sc_unload_sample(core, info.id)
            samples[file] = nil
        }
    }

    func peaks(for pad: Int) -> [Float] {
        guard let file = project.pads[pad].sampleFile else { return [] }
        return samples[file]?.peaks ?? []
    }

    func duration(for pad: Int) -> Double {
        guard let file = project.pads[pad].sampleFile, let info = samples[file] else { return 0 }
        return Double(info.frames) / audio.sampleRate
    }

    func clearPad(_ pad: Int) {
        project.pads[pad] = PadConfig(kind: project.pads[pad].kind)
        apply(pad)
        releaseUnusedSamples()
        markDirty()
    }

    /// Écrit le sample du pad en WAV dans un dossier temporaire, sous le nom donné,
    /// pour que l'utilisateur le range où il veut (Fichiers).
    func exportSample(_ pad: Int, name: String) -> URL? {
        guard let file = project.pads[pad].sampleFile else { return nil }
        let data: AudioData
        if let kick = project.pads[pad].kick {
            data = kick.render(sampleRate: audio.sampleRate, tempo: project.tempo)
        } else {
            guard let d = try? SampleIO.load(url: samplesDir.appendingPathComponent(file), targetRate: audio.sampleRate) else {
                Log.write("Export impossible : \(file) illisible")
                return nil
            }
            data = d
        }
        let base = Self.fileSafe(name, fallback: "sample")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(base + ".wav")
        do {
            try SampleIO.writeWav(data, to: url)
            return url
        } catch {
            Log.write("Export impossible : \(error.localizedDescription)")
            return nil
        }
    }

    static func fileSafe(_ name: String, fallback: String) -> String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        for ch in ["/", "\\", ":", "?", "*", "\"", "<", ">", "|"] { base = base.replacingOccurrences(of: ch, with: "-") }
        if base.lowercased().hasSuffix(".wav") { base = String(base.dropLast(4)) }
        return base.isEmpty ? fallback : base
    }

    /// Stems pour FL Studio : un WAV 24 bits par pad qui a des pas, tous de la même longueur
    /// (le pattern affiché, ou toute la chaîne), avec les fx punch-in enregistrés.
    /// Rendu hors temps réel en arrière-plan ; `done` reçoit les fichiers (vide si rien à exporter).
    /// Mix stéréo complet du pattern ou de la chaîne (une fois, avec la queue des effets), en WAV ou M4A.
    func exportMix(chain: Bool, name: String, m4a: Bool, done: @escaping ([URL]) -> Void) {
        let core = self.core
        let sr = audio.sampleRate
        let pat = Int32(pattern)
        let useChain: Int32 = chain && project.chainOn && !project.chain.isEmpty ? 1 : 0
        let file = Self.fileSafe(name, fallback: "mix") + " \(Int(project.tempo.rounded()))bpm." + (m4a ? "m4a" : "wav")
        let (cancel, _) = beginRender("mix")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tail = Int(sr * 8)
            let frames = Int(sc_stem_frames(core, pat, useChain)) + tail
            var urls: [URL] = []
            if frames > tail {
                var l = [Float](repeating: 0, count: frames)
                var r = [Float](repeating: 0, count: frames)
                let n = Int(sc_bounce_mix(core, pat, useChain, Int32(tail), &l, &r, Int32(frames)))
                if n > 0 && !cancel.isCancelled {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Mix", isDirectory: true)
                    try? FileManager.default.removeItem(at: dir)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let url = dir.appendingPathComponent(file)
                    let data = AudioData(left: Array(l.prefix(n)), right: Array(r.prefix(n)), sampleRate: sr)
                    do {
                        if m4a { try SampleIO.writeM4a(data, to: url) } else { try SampleIO.writeWav(data, to: url) }
                        urls.append(url)
                    } catch {
                        Log.write("Mix impossible : \(error.localizedDescription)")
                    }
                }
            }
            DispatchQueue.main.async {
                self?.endRender(success: !urls.isEmpty)
                if cancel.isCancelled { done([]); return }
                if urls.isEmpty { self?.message = "export failed" }
                done(urls)
            }
        }
    }

    @Published var renderTitle = ""                  // fenêtre de rendu (mix, stems, vidéo)
    @Published var renderProgress: Double? = nil     // 0..1, nil = indéterminé
    private var renderCancel: RenderCancel?
    private var renderBackground: BackgroundRender?

    /// Démarre un rendu : fenêtre bloquante avec progression et « cancel », et tâche de fond.
    private func beginRender(_ title: String) -> (RenderCancel, BackgroundRender) {
        let cancel = RenderCancel(), bg = BackgroundRender()
        renderCancel = cancel
        renderBackground = bg
        renderTitle = title
        renderProgress = nil
        exporting = true
        bg.start(title: title, cancel: cancel)
        return (cancel, bg)
    }

    /// Fin d'un rendu (fil principal).
    private func endRender(success: Bool) {
        renderBackground?.finish(success: success)
        renderBackground = nil
        renderCancel = nil
        renderProgress = nil
        exporting = false
    }

    func cancelRender() { renderCancel?.cancel() }

    /// Export vidéo : mix rendu hors temps réel (pattern ou chaîne) + un visualiseur dessiné sur ce son, en .mp4.
    func exportVideo(chain: Bool, kind: VisKind, name: String, done: @escaping (URL?) -> Void) {
        let core = self.core
        let sr = audio.sampleRate
        let pat = Int32(pattern)
        let useChain: Int32 = chain && project.chainOn && !project.chain.isEmpty ? 1 : 0
        let base = Self.fileSafe(name, fallback: "video") + " \(Int(project.tempo.rounded()))bpm"
        let tempo = project.tempo
        let tint = accent.visTint
        let (cancel, bg) = beginRender("video · \(kind.rawValue)")
        renderProgress = 0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tail = Int(sr * 4)
            let frames = Int(sc_stem_frames(core, pat, useChain)) + tail
            var result: URL?
            if frames > tail {
                var l = [Float](repeating: 0, count: frames)
                var r = [Float](repeating: 0, count: frames)
                let blocks = frames / VisVideoExporter.block + 1
                var steps = [Int32](repeating: -1, count: blocks)
                var fx = [UInt32](repeating: 0, count: blocks)
                var hits = [UInt32](repeating: 0, count: blocks * 5)
                let n = Int(sc_bounce_mix_timeline(core, pat, useChain, Int32(tail), &l, &r, Int32(frames),
                                                   &steps, &fx, &hits, Int32(blocks)))
                if n > 0 && !cancel.isCancelled {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Video", isDirectory: true)
                    try? FileManager.default.removeItem(at: dir)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let audioURL = dir.appendingPathComponent("audio.m4a")
                    let url = dir.appendingPathComponent(base + " \(kind.rawValue).mp4")
                    let L = Array(l.prefix(n)), R = Array(r.prefix(n))
                    l = []; r = []
                    do {
                        try SampleIO.writeM4a(AudioData(left: L, right: R, sampleRate: sr), to: audioURL)
                        let nb = min(blocks, n / VisVideoExporter.block + 1)
                        let tl = VisVideoExporter.Timeline(steps: Array(steps.prefix(nb)), fx: Array(fx.prefix(nb)),
                                                           hits: Array(hits.prefix(nb * 5)))
                        try VisVideoExporter.export(kind: kind, left: L, right: R, sampleRate: sr, timeline: tl,
                                                    tempo: tempo, tint: tint, audioURL: audioURL, to: url,
                                                    isCancelled: { cancel.isCancelled }) { p in
                            let q = 0.03 + 0.97 * p
                            bg.progress(q)
                            DispatchQueue.main.async { self?.renderProgress = q }
                        }
                        try? FileManager.default.removeItem(at: audioURL)
                        result = url
                    } catch {
                        try? FileManager.default.removeItem(at: audioURL)
                        if !cancel.isCancelled { Log.write("Vidéo impossible : \(error)") }
                    }
                }
            }
            DispatchQueue.main.async {
                self?.endRender(success: result != nil)
                if cancel.isCancelled { done(nil); return }
                if result == nil { self?.message = "export failed" }
                done(result)
            }
        }
    }

    func exportStems(chain: Bool, name: String, done: @escaping ([URL]) -> Void) {
        let core = self.core
        let sr = audio.sampleRate
        let pat = Int32(pattern)
        let useChain: Int32 = chain && project.chainOn && !project.chain.isEmpty ? 1 : 0
        let pads = (0..<Layout.pads).filter { sc_pad_has_steps(core, Int32($0), pat, useChain) == 1 }
        guard !pads.isEmpty else {
            message = "no steps to export"
            done([])
            return
        }
        let prefix = Self.fileSafe(name, fallback: "stems") + " \(Int(project.tempo.rounded()))bpm"
        let names = pads.map { pad -> String in
            let n = project.pads[pad].name.trimmingCharacters(in: .whitespaces)
            return Self.fileSafe(n.isEmpty ? padLabel(pad) : "\(padLabel(pad)) \(n)", fallback: padLabel(pad))
        }
        let (cancel, bg) = beginRender("stems")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let frames = Int(sc_stem_frames(core, pat, useChain))
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Stems", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var urls: [URL] = []
            if frames > 0 {
                for (i, pad) in pads.enumerated() {
                    if cancel.isCancelled { break }
                    let p = Double(i) / Double(pads.count)
                    bg.progress(p)
                    DispatchQueue.main.async { self?.renderProgress = p }
                    var l = [Float](repeating: 0, count: frames)
                    var r = [Float](repeating: 0, count: frames)
                    let n = Int(sc_bounce_stem(core, Int32(pad), pat, useChain, &l, &r, Int32(frames)))
                    guard n == frames else { continue }
                    let url = dir.appendingPathComponent("\(prefix) \(names[i]).wav")
                    do {
                        try SampleIO.writeWav(AudioData(left: l, right: r, sampleRate: sr), to: url)
                        urls.append(url)
                    } catch {
                        Log.write("Stem impossible (\(names[i])) : \(error.localizedDescription)")
                    }
                }
            }
            DispatchQueue.main.async {
                self?.endRender(success: !urls.isEmpty)
                if cancel.isCancelled { done([]); return }
                if urls.isEmpty { self?.message = "export failed" }
                done(urls)
            }
        }
    }

    func normalizePad(_ pad: Int) {
        guard let file = project.pads[pad].sampleFile else { return }
        do {
            let data = try SampleIO.load(url: samplesDir.appendingPathComponent(file), targetRate: audio.sampleRate)
            var cfg = project.pads[pad]
            try storeAndAssign(SampleIO.normalize(data), name: cfg.name, pad: pad)
            cfg.sampleFile = project.pads[pad].sampleFile
            project.pads[pad] = cfg
            apply(pad)
        } catch {
            message = "normalize failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Synthé de kick

    func isKick(_ pad: Int) -> Bool { project.pads[pad].kick != nil }

    /// Transforme le pad en synthé de kick (preset bouncy par défaut).
    func makeKick(pad: Int) {
        var cfg = PadConfig(kind: .melodic)
        cfg.kick = KickParams.presets.first { $0.preset == "bouncy" } ?? KickParams()
        cfg.sampleFile = "kick-" + UUID().uuidString
        cfg.name = "kick"
        project.pads[pad] = cfg
        renderKick(pad: pad)
        releaseUnusedSamples()
        preview(pad)
    }

    func setKick(_ params: KickParams, pad: Int, audition: Bool = false) {
        project.pads[pad].kick = params
        renderKick(pad: pad)
        if audition { preview(pad) }
    }

    private var kickTempoWork: DispatchWorkItem?

    /// Les kicks à courbe de volume sont calés sur un temps : recalculés quand le tempo change
    /// (une fois le réglage du tempo terminé).
    private func scheduleKickTempoRender() {
        kickTempoWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            for pad in 0..<Layout.pads {
                if let k = self.project.pads[pad].kick, !k.shapeIsFlat { self.renderKick(pad: pad) }
            }
        }
        kickTempoWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func renderKick(pad: Int) {
        guard let kick = project.pads[pad].kick, let key = project.pads[pad].sampleFile else { return }
        loadIntoEngine(file: key, data: kick.render(sampleRate: audio.sampleRate, tempo: project.tempo))
        apply(pad)
    }

    // MARK: - Synthé de basse

    @Published private(set) var bassPeaks: [Int: [Float]] = [:]

    func isBass(_ pad: Int) -> Bool { project.pads[pad].bass != nil }

    func makeBass(pad: Int) {
        var cfg = PadConfig(kind: .melodic)
        cfg.bass = BassParams.presets.first { $0.preset == "hardbounce" } ?? BassParams()
        cfg.name = "bass"
        project.pads[pad] = cfg
        apply(pad)
        bassPeaks[pad] = cfg.bass?.previewPeaks(sampleRate: audio.sampleRate)
        releaseUnusedSamples()
        preview(pad)
    }

    func setBass(_ params: BassParams, pad: Int, audition: Bool = false) {
        project.pads[pad].bass = params
        apply(pad)
        bassPeaks[pad] = params.previewPeaks(sampleRate: audio.sampleRate)
        if audition { preview(pad) }
    }

    func bassPreview(_ pad: Int) -> [Float] {
        if let peaks = bassPeaks[pad] { return peaks }
        return project.pads[pad].bass?.previewPeaks(sampleRate: audio.sampleRate) ?? []
    }

    // MARK: - Découpe (pads batterie)

    enum ChopMethod {
        case beats              // calé sur les temps du sample
        case transients(Float)  // aux attaques, sensibilité 0..1
        case equal(Int)
    }

    private static func transientSlices(_ mono: [Float], sampleRate: Double, from: Int, to: Int,
                                        total: Int, sensitivity: Float) -> [Float] {
        guard to - from > 1000, total > 1 else { return [0] }
        let region = Array(mono[from..<min(to, mono.count)])
        var out = [Int32](repeating: 0, count: 16)
        let count = Int(sc_detect_onsets(region, Int32(region.count), sampleRate, &out, 16, sensitivity))
        return out.prefix(max(1, count)).map { Float(from + Int($0)) / Float(total - 1) }
    }

    private func beatSlices(_ mono: [Float], sampleRate: Double, from: Int, to: Int, total: Int) -> ([Float], Float) {
        guard to - from > 1000, total > 1 else { return ([Float(from) / Float(max(1, total - 1))], 0) }
        let region = Array(mono[from..<min(to, mono.count)])
        var out = [Int32](repeating: 0, count: 16)
        var bpm: Float = 0
        let count = Int(sc_detect_beat_slices(region, Int32(region.count), sampleRate, project.tempo,
                                              &out, 16, &bpm))
        return (out.prefix(max(1, count)).map { Float(from + Int($0)) / Float(total - 1) }, bpm)
    }

    /// Redécoupe la zone du pad en slices (le fichier d'origine n'est pas modifié).
    func rechop(pad: Int, method: ChopMethod) {
        guard let file = project.pads[pad].sampleFile, let info = samples[file] else { return }
        let cfg = project.pads[pad]
        let total = info.frames
        let startF = Int(min(cfg.start, cfg.end) * Float(total - 1))
        let endF = Int(max(cfg.start, cfg.end) * Float(total - 1))
        project.pads[pad].sliceEnds = []
        project.pads[pad].chopBpm = 0
        switch method {
        case .equal(let n):
            project.pads[pad].slices = (0..<n).map { Float(startF + (endF - startF) * $0 / n) / Float(total - 1) }
        case .transients(let sensitivity):
            guard let mono = monoData(file) else { return }
            project.pads[pad].slices = Self.transientSlices(mono, sampleRate: audio.sampleRate, from: startF,
                                                            to: endF, total: total, sensitivity: sensitivity)
        case .beats:
            guard let mono = monoData(file) else { return }
            let (slices, bpm) = beatSlices(mono, sampleRate: audio.sampleRate, from: startF, to: endF, total: total)
            project.pads[pad].slices = slices
            project.pads[pad].chopBpm = bpm
        }
        apply(pad)
        markDirty()
        let n = project.pads[pad].slices.count
        let bpm = project.pads[pad].chopBpm
        message = bpm > 0 ? "\(n) chops · \(Int(bpm.rounded())) bpm" : "\(n) chops"
    }

    /// Audio mono du fichier (gardé en cache pour la loupe et les découpes successives).
    private func monoData(_ file: String) -> [Float]? {
        if let z = zoomCache, z.file == file { return z.mono }
        guard let data = try? SampleIO.load(url: samplesDir.appendingPathComponent(file),
                                            targetRate: audio.sampleRate) else { return nil }
        zoomCache = ZoomCache(file: file, mono: data.mono)
        return data.mono
    }

    // MARK: - Retouche slice par slice

    func applySlices(_ pad: Int) {
        let cfg = project.pads[pad]
        cfg.slices.withUnsafeBufferPointer {
            sc_set_pad_slices(core, Int32(pad), $0.baseAddress, Int32($0.count))
        }
        cfg.sliceEnds.withUnsafeBufferPointer {
            sc_set_pad_slice_ends(core, Int32(pad), $0.baseAddress, Int32($0.count))
        }
    }

    /// Note active du pad en mode Pas (celle que prend un pas qu'on allume).
    func activeNoteLabel(_ pad: Int) -> String {
        project.pads[pad].kind == .drum ? "chop \(lastSlice(pad) + 1)" : noteLabel(lastVariation[pad])
    }

    /// Dernière slice jouée sur ce pad (c'est elle qu'on retouche, comme sur le PO).
    func lastSlice(_ pad: Int) -> Int {
        let n = project.pads[pad].slices.count
        return n > 0 ? min(n - 1, max(0, lastVariation[pad] % max(1, n))) : 0
    }

    /// Début et fin réels d'une slice (0..1).
    func sliceBounds(_ pad: Int, _ k: Int) -> (Float, Float) {
        let c = project.pads[pad]
        guard k >= 0, k < c.slices.count else { return (0, 1) }
        let s0 = c.slices[k]
        var s1 = k + 1 < c.slices.count ? c.slices[k + 1] : max(c.start, c.end)
        if k < c.sliceEnds.count, c.sliceEnds[k] > s0 { s1 = c.sliceEnds[k] }
        return (s0, max(s0 + 0.0005, s1))
    }

    /// Déplace le début d'une slice. La slice d'avant garde sa fin.
    func setSliceStart(_ pad: Int, _ k: Int, _ value: Float) {
        var c = project.pads[pad]
        guard k >= 0, k < c.slices.count else { return }
        let (_, end) = sliceBounds(pad, k)
        if c.sliceEnds.count < c.slices.count {
            c.sliceEnds += [Float](repeating: 0, count: c.slices.count - c.sliceEnds.count)
        }
        // la fin de la slice k devient explicite, et celle de la slice d'avant aussi
        c.sliceEnds[k] = end
        if k > 0 && c.sliceEnds[k - 1] <= 0 { c.sliceEnds[k - 1] = c.slices[k] }
        c.slices[k] = min(max(0, value), end - 0.0005)
        project.pads[pad] = c
        applySlices(pad)
        markDirty()
    }

    func setSliceEnd(_ pad: Int, _ k: Int, _ value: Float) {
        var c = project.pads[pad]
        guard k >= 0, k < c.slices.count else { return }
        if c.sliceEnds.count < c.slices.count {
            c.sliceEnds += [Float](repeating: 0, count: c.slices.count - c.sliceEnds.count)
        }
        c.sliceEnds[k] = min(1, max(value, c.slices[k] + 0.0005))
        project.pads[pad] = c
        applySlices(pad)
        markDirty()
    }

    /// Remet la slice comme la découpe l'avait posée (fin = début de la suivante).
    func resetSliceEnd(_ pad: Int, _ k: Int) {
        guard k < project.pads[pad].sliceEnds.count else { return }
        project.pads[pad].sliceEnds[k] = 0
        applySlices(pad)
        markDirty()
    }

    /// Durée du fichier du pad en frames (pour les réglages au ms près).
    func sampleFrames(_ pad: Int) -> Int {
        guard let file = project.pads[pad].sampleFile else { return 0 }
        return samples[file]?.frames ?? 0
    }

    /// Crêtes d'une partie du sample (loupe), lo..hi en 0..1.
    func zoomPeaks(_ pad: Int, from lo: Float, to hi: Float, bins: Int = 300, normalize: Bool = true) -> [Float] {
        guard let file = project.pads[pad].sampleFile, let mono = monoData(file), mono.count > 1, hi > lo else { return [] }
        let a = Int(lo * Float(mono.count - 1)), b = max(a + 1, Int(hi * Float(mono.count - 1)))
        var out = [Float](repeating: 0, count: bins)
        for k in 0..<bins {
            let s = a + (b - a) * k / bins, e = max(s + 1, a + (b - a) * (k + 1) / bins)
            var m: Float = 0
            var i = s
            while i < min(e, mono.count) { m = max(m, abs(mono[i])); i += 1 }
            out[k] = m
        }
        let peak = out.max() ?? 0
        return normalize && peak > 0 ? out.map { $0 / peak } : out
    }

    // MARK: - Sauvegarde

    func save() {
        guard projectID != nil else { return }
        try? fm.createDirectory(at: samplesDir, withIntermediateDirectories: true)
        var steps: [StepData] = []
        for p in 0..<Layout.patterns {
            project.patternLengths[p] = Int(sc_get_pattern_length(core, Int32(p)))
            for pad in 0..<Layout.pads {
                for s in 0..<Layout.maxSteps {
                    let v = sc_get_step_velocity(core, Int32(p), Int32(pad), Int32(s))
                    if v > 0 {
                        let (pp, pd, ss) = (Int32(p), Int32(pad), Int32(s))
                        let note = sc_get_step_semitones(core, pp, pd, ss)
                        let st = sc_get_step_start(core, pp, pd, ss), en = sc_get_step_end(core, pp, pd, ss)
                        let rt = Int(sc_get_step_retrigger(core, pp, pd, ss))
                        let ch = chordAt(pp, pd, ss)
                        let lens = rollNotes(pad, s, pattern: p).map { $0.len }
                        steps.append(StepData(pattern: p, pad: pad, step: s, velocity: v, note: note,
                                              start: st >= 0 ? st : nil, end: en >= 0 ? en : nil,
                                              retrig: rt > 1 ? rt : nil, chord: ch.isEmpty ? nil : ch,
                                              lens: lens.contains(where: { $0 > 0 }) ? lens : nil))
                    }
                }
            }
        }
        project.trackLengths = (0..<Layout.patterns).map { p in
            (0..<Layout.pads).map { Int(sc_get_track_length(core, Int32(p), Int32($0))) }
        }
        project.fxAutomation = (0..<Layout.patterns).map { p in
            (0..<Layout.maxSteps).map { Int(sc_get_fx_automation(core, Int32(p), Int32($0))) }
        }
        project.patternMutes = (0..<Layout.patterns).map { p in
            (0..<Layout.pads).filter { sc_get_pattern_mute(core, Int32(p), Int32($0)) == 1 }
        }
        var amounts: [FxAmountData] = []
        for p in 0..<Layout.patterns {
            for s in 0..<Layout.maxSteps where project.fxAutomation[p][s] != 0 {
                for fx in AppState.fxWithAmount.sorted() {
                    let subs = (0..<fxSubsteps).map {
                        sc_get_fx_auto_amount_sub(core, Int32(p), Int32(s), Int32(fx), Int32($0))
                    }
                    guard let first = subs.first(where: { $0 >= 0 }) else { continue }
                    let flat = subs.allSatisfy { $0 == subs[0] }
                    amounts.append(FxAmountData(pattern: p, step: s, fx: fx, value: first, subs: flat ? nil : subs))
                }
            }
        }
        project.fxAmounts = amounts
        project.fxLevels = fxLevels
        var snapshot = project
        snapshot.steps = steps
        do {
            let json = try JSONEncoder().encode(snapshot)
            try json.write(to: projectURL, options: .atomic)
            dirty = false
        } catch {
            Log.write("Sauvegarde impossible : \(error.localizedDescription)")
        }
        deleteOrphanFiles()
    }

    private func deleteOrphanFiles() {
        let used = Set(project.pads.compactMap { $0.sampleFile } + project.buses.compactMap { $0.irFile })
        guard let files = try? fm.contentsOfDirectory(atPath: samplesDir.path) else { return }
        for file in files where file.hasSuffix(".caf") && !used.contains(file) {
            try? fm.removeItem(at: samplesDir.appendingPathComponent(file))
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: projectURL) {
            do {
                project = try JSONDecoder().decode(Project.self, from: data)
            } catch {
                Log.write("Projet illisible, mis de côté : \(error.localizedDescription)")
                try? fm.moveItem(at: projectURL, to: projectDir.appendingPathComponent("projet-illisible-\(Int(Date().timeIntervalSince1970)).json"))
                project = Project()
            }
        }
        for pad in 0..<Layout.pads {
            if let kick = project.pads[pad].kick, let key = project.pads[pad].sampleFile {
                loadIntoEngine(file: key, data: kick.render(sampleRate: audio.sampleRate, tempo: project.tempo))
            } else if let file = project.pads[pad].sampleFile {
                ensureLoaded(file)
            }
            apply(pad)
        }
        for p in 0..<Layout.patterns { sc_set_pattern_length(core, Int32(p), Int32(project.patternLengths[p])) }
        for s in project.steps {
            sc_set_step(core, Int32(s.pattern), Int32(s.pad), Int32(s.step), s.velocity, s.note)
            if s.start != nil || s.end != nil || s.retrig != nil {
                sc_set_step_detail(core, Int32(s.pattern), Int32(s.pad), Int32(s.step), s.start ?? -1, s.end ?? -1,
                                   Int32(s.retrig ?? 0))
            }
            if let ch = s.chord, !ch.isEmpty { setChordAt(Int32(s.pattern), Int32(s.pad), Int32(s.step), ch) }
            if let lens = s.lens {
                var notes = rollNotes(s.pad, s.step, pattern: s.pattern)
                for i in notes.indices where i < lens.count { notes[i].len = lens[i] }
                setRollNotes(s.pad, s.step, notes, velocity: s.velocity, pattern: s.pattern)
            }
        }
        for (p, row) in project.trackLengths.prefix(Layout.patterns).enumerated() {
            for (pad, len) in row.prefix(Layout.pads).enumerated() {
                sc_set_track_length(core, Int32(p), Int32(pad), Int32(len))
            }
        }
        // mute par pattern ; un ancien projet (mute global du pad) devient muté sur tous les patterns
        for p in 0..<Layout.patterns {
            let row = p < project.patternMutes.count ? Set(project.patternMutes[p]) : []
            for pad in 0..<Layout.pads {
                sc_set_pattern_mute(core, Int32(p), Int32(pad), row.contains(pad) || project.pads[pad].muted ? 1 : 0)
            }
        }
        for pad in 0..<Layout.pads where project.pads[pad].muted {
            project.pads[pad].muted = false
            sc_set_mute(core, Int32(pad), 0)
        }
        muteVersion &+= 1
        for p in 0..<Layout.patterns { sc_clear_fx_automation(core, Int32(p)) }
        for (p, row) in project.fxAutomation.prefix(Layout.patterns).enumerated() {
            for (s, mask) in row.prefix(Layout.maxSteps).enumerated() {
                sc_set_fx_automation(core, Int32(p), Int32(s), Int32(mask))
            }
        }
        for a in project.fxAmounts where a.pattern < Layout.patterns && a.step < Layout.maxSteps && a.fx < fxCount {
            if let subs = a.subs, subs.count == fxSubsteps {
                for (k, v) in subs.enumerated() {
                    sc_set_fx_auto_amount_sub(core, Int32(a.pattern), Int32(a.step), Int32(a.fx), Int32(k), v)
                }
            } else {
                sc_set_fx_auto_amount(core, Int32(a.pattern), Int32(a.step), Int32(a.fx), a.value)
            }
        }
        fxLevels = (0..<fxCount).map { fx in
            fx < project.fxLevels.count ? project.fxLevels[fx] : sc_fx_default_amount(Int32(fx))
        }
        for fx in 0..<fxCount { sc_set_fx_amount(core, Int32(fx), fxLevels[fx]) }
        liveFxLevels = fxLevels
        project.steps = []
        sc_set_tempo(core, project.tempo)
        sc_set_swing(core, project.swing)
        sc_set_global_pitch(core, project.transpose)
        applyGlobals()
        applyBuses()
        applyChain()
        applyArp()
        dirty = false
    }

    /// Remet le moteur à zéro (avant d'ouvrir ou de créer un projet).
    private func resetEngine() {
        sc_set_playing(core, 0)
        isPlaying = false
        liveRecord = false
        releaseAllFx()
        for p in 0..<Layout.patterns {
            sc_clear_pattern(core, Int32(p))
            sc_set_pattern_length(core, Int32(p), 16)
            for pad in 0..<Layout.pads { sc_set_track_length(core, Int32(p), Int32(pad), 0) }
        }
        project = Project()
        for pad in 0..<Layout.pads { apply(pad) }
        releaseUnusedSamples()
        sc_set_tempo(core, project.tempo)
        sc_set_swing(core, project.swing)
        sc_set_global_pitch(core, 0)
        applyGlobals()
        applyBuses()
        applyChain()
        applyArp()
        pattern = 0
        page = 0
        bank = 0
        selectedPad = 0
        sc_set_pattern(core, 0)
        stepsVersion &+= 1
    }

    // MARK: - Projets

    struct ProjectEntry: Identifiable {
        let id: String
        let name: String
        let date: Date
    }

    private struct ProjectHeader: Decodable { var name: String? }

    /// Tous les projets, le plus récent d'abord.
    func listProjects() -> [ProjectEntry] {
        guard let ids = try? fm.contentsOfDirectory(atPath: projectsRoot.path) else { return [] }
        return ids.compactMap { id -> ProjectEntry? in
            let url = projectsRoot.appendingPathComponent(id).appendingPathComponent("projet.json")
            guard let data = try? Data(contentsOf: url) else { return nil }
            let name = (try? JSONDecoder().decode(ProjectHeader.self, from: data))?.name ?? "untitled"
            let date = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
            return ProjectEntry(id: id, name: name, date: date)
        }
        .sorted { $0.date > $1.date }
    }

    var lastProjectID: String? { UserDefaults.standard.string(forKey: "lastProject") }

    func openProject(_ id: String) {
        if id != projectID {
            save()
            resetEngine()
            projectID = id
            load()
            stepsVersion &+= 1
        }
        UserDefaults.standard.set(id, forKey: "lastProject")
        showHome = false
    }

    func createProject(name: String) {
        save()
        resetEngine()
        projectID = UUID().uuidString
        project.name = Self.cleanName(name)
        project.fxSlots = AppState.defaultFxSlots
        save()
        UserDefaults.standard.set(projectID, forKey: "lastProject")
        showHome = false
    }

    func renameProject(_ name: String) {
        project.name = Self.cleanName(name)
        save()
    }

    func renameProject(id: String, to name: String) {
        if id == projectID { renameProject(name); return }
        let url = projectsRoot.appendingPathComponent(id).appendingPathComponent("projet.json")
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        obj["name"] = Self.cleanName(name)
        if let out = try? JSONSerialization.data(withJSONObject: obj) { try? out.write(to: url, options: .atomic) }
    }

    /// Copie le projet ouvert sous un nouveau nom et continue dans la copie.
    func saveAs(_ name: String) {
        save()
        guard projectID != nil else { return }
        let newID = UUID().uuidString
        do {
            try fm.copyItem(at: projectDir, to: projectsRoot.appendingPathComponent(newID))
            projectID = newID
            project.name = Self.cleanName(name)
            save()
            UserDefaults.standard.set(newID, forKey: "lastProject")
            message = "saved: \(project.name)"
        } catch {
            message = "copy failed: \(error.localizedDescription)"
        }
    }

    func duplicateProject(id: String) {
        if id == projectID { save() }
        let newID = UUID().uuidString
        let entry = listProjects().first { $0.id == id }
        guard (try? fm.copyItem(at: projectsRoot.appendingPathComponent(id),
                                to: projectsRoot.appendingPathComponent(newID))) != nil else { return }
        renameProject(id: newID, to: (entry?.name ?? "project") + " copy")
    }

    func deleteProject(id: String) {
        guard id != projectID else { return }
        try? fm.removeItem(at: projectsRoot.appendingPathComponent(id))
    }

    /// Retour à l'écran d'accueil.
    func closeProject() {
        save()
        sc_set_playing(core, 0)
        isPlaying = false
        showHome = true
    }

    private static func cleanName(_ name: String) -> String {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "untitled" : String(t.prefix(40))
    }

    /// Versions d'avant le lot 6 : un seul projet dans Documents/Projet.
    private func migrateLegacyProject() {
        let legacy = documents.appendingPathComponent("Projet")
        guard fm.fileExists(atPath: legacy.appendingPathComponent("projet.json").path) else { return }
        let id = UUID().uuidString
        do {
            try fm.moveItem(at: legacy, to: projectsRoot.appendingPathComponent(id))
            renameProject(id: id, to: "my project")
            UserDefaults.standard.set(id, forKey: "lastProject")
            Log.write("Ancien projet déplacé dans Projets/\(id)")
        } catch {
            Log.write("Migration du projet impossible : \(error.localizedDescription)")
        }
    }

    // MARK: - Dossier d'import

    /// Dossier où ouvrir l'explorateur : celui du sample du pad choisi, sinon le dernier utilisé.
    var importDirectory: URL? {
        let path = project.pads[selectedPad].sourceDir ?? UserDefaults.standard.string(forKey: "lastImportDir")
        return path.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
}
