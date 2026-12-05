import Foundation
import SwiftUI

enum PadMode: String, CaseIterable, Identifiable {
    case play = "Jouer"
    case steps = "Pas"
    case keys = "Clavier"
    case fx = "FX"
    case mix = "Mix"
    case patterns = "Pat."
    var id: String { rawValue }
}

let fxNames = ["Loop 16", "Loop 12", "Loop short", "Loop shorter",
               "Unison", "Unison low", "Octave +", "Octave −",
               "Stutter 4", "Stutter 3", "Reverse", "Filtre LP",
               "Filtre HP", "Disto", "Reverb", "Bitcrush"]

private struct SampleInfo {
    let id: Int32
    let frames: Int
    let peaks: [Float]
}

/// État de l'appli, côté interface. Toutes les méthodes s'appellent sur le thread principal.
final class AppState: ObservableObject {
    let audio = AudioEngine()

    @Published var project = Project()
    @Published var bank = 0
    @Published var selectedPad = 0          // 0..63
    @Published var mode: PadMode = .play
    @Published var pattern = 0              // pattern affiché et édité
    @Published var page = 0                 // page de 16 pas
    @Published var isPlaying = false
    @Published var liveRecord = false
    @Published var metronome = false
    @Published var samplingArmed = false
    @Published var recordingPad: Int?
    @Published var currentStep = -1
    @Published var playingPattern = 0
    @Published var activePads: UInt32 = 0
    @Published var peak: Float = 0
    @Published var stepsVersion = 0
    @Published var message: String?
    @Published var soloMode = false
    @Published var chainMode = false
    @Published var velocityByPosition = false
    @Published var trimThresholdDb: Float = -50
    @Published var normalizeRecordings = true

    private var samples: [String: SampleInfo] = [:]
    private var timer: Timer?
    private var dirty = false
    private var lastChange = Date()

    private let fm = FileManager.default
    private var projectDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Projet")
    }
    private var samplesDir: URL { projectDir.appendingPathComponent("Samples") }
    private var projectURL: URL { projectDir.appendingPathComponent("projet.json") }

    var core: OpaquePointer { audio.core }

    init() {
        try? fm.createDirectory(at: samplesDir, withIntermediateDirectories: true)
        load()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)  // continue pendant qu'on glisse un curseur
        timer = t
    }

    // MARK: - Boucle d'affichage (30 fois par seconde)

    private func tick() {
        let step = Int(sc_get_step(core))
        if step != currentStep { currentStep = step }
        let pat = Int(sc_get_pattern(core))
        if pat != playingPattern { playingPattern = pat }
        let mask = UInt32(sc_active_pads(core, Int32(bank)))
        if mask != activePads { activePads = mask }
        let p = sc_read_peak(core)
        peak = max(p, peak * 0.85)
        if liveRecord && isPlaying { stepsVersion &+= 1 }  // les pas changent pendant l'enregistrement live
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

    func padDown(_ index: Int, velocity: Float) {
        let pad = padIndex(index)
        switch mode {
        case .play:
            selectedPad = pad
            if samplingArmed {
                beginSampling(pad: pad)
            } else {
                sc_trigger(core, Int32(pad), velocity, 0)
            }
        case .steps:
            toggleStep(page * Layout.padsPerBank + index)
        case .keys:
            sc_trigger(core, Int32(selectedPad), velocity, Float(keySemitones(index)))
        case .fx:
            sc_set_fx(core, Int32(index), 1)
        case .mix:
            if soloMode { project.pads[pad].soloed.toggle() } else { project.pads[pad].muted.toggle() }
            applyMix(pad)
            markDirty()
        case .patterns:
            if chainMode {
                if project.chain.count < 16 { project.chain.append(index) }
                applyChain()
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
        case .fx: sc_set_fx(core, Int32(index), 0)
        case .play: if recordingPad != nil { endSampling() }
        default: break
        }
    }

    /// Relâche tous les effets (au changement de mode).
    func releaseAllFx() {
        for fx in 0..<16 { sc_set_fx(core, Int32(fx), 0) }
    }

    func keySemitones(_ index: Int) -> Int {
        let iv = project.scaleType.intervals
        return project.scaleRoot + (index / iv.count) * 12 + iv[index % iv.count]
    }

    func keyLabel(_ index: Int) -> String {
        let s = keySemitones(index)
        return "\(noteNames[((s % 12) + 12) % 12])\(s / 12 + 3)"
    }

    func preview(_ pad: Int) {
        sc_trigger(core, Int32(pad), 1, 0)
    }

    // MARK: - Paramètres envoyés au moteur

    func apply(_ pad: Int) {
        let cfg = project.pads[pad]
        let id = cfg.sampleFile.flatMap { samples[$0]?.id } ?? -1
        sc_set_pad_sample(core, Int32(pad), id)
        applyParams(pad)
        applyMix(pad)
    }

    func applyParams(_ pad: Int) {
        let c = project.pads[pad]
        let values: [(PadParam, Float)] = [
            (.gain, c.gain), (.pan, c.pan), (.pitch, c.pitch), (.start, c.start), (.end, c.end),
            (.attack, c.attack), (.release, c.release), (.filter, c.filter), (.reso, c.reso),
            (.reverse, c.reverse ? 1 : 0), (.reverb, c.reverb),
        ]
        for (param, value) in values { sc_set_pad_param(core, Int32(pad), param.rawValue, value) }
        markDirty()
    }

    func applyMix(_ pad: Int) {
        sc_set_mute(core, Int32(pad), project.pads[pad].muted ? 1 : 0)
        sc_set_solo(core, Int32(pad), project.pads[pad].soloed ? 1 : 0)
    }

    func clearMutes() {
        for pad in 0..<Layout.pads {
            project.pads[pad].muted = false
            project.pads[pad].soloed = false
            applyMix(pad)
        }
        markDirty()
    }

    // MARK: - Transport

    func togglePlay() {
        isPlaying.toggle()
        sc_set_playing(core, isPlaying ? 1 : 0)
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
    }

    func setSwing(_ swing: Float) {
        project.swing = swing
        sc_set_swing(core, swing)
        markDirty()
    }

    func applyChain() {
        let chain = project.chain.map { Int32($0) }
        chain.withUnsafeBufferPointer { sc_set_chain(core, $0.baseAddress, Int32($0.count)) }
    }

    func clearChain() {
        project.chain = []
        applyChain()
        markDirty()
    }

    // MARK: - Séquenceur

    func stepVelocity(pad: Int, step: Int) -> Float {
        sc_get_step_velocity(core, Int32(pattern), Int32(pad), Int32(step))
    }

    func toggleStep(_ step: Int) {
        guard step < patternLength else { return }
        let on = stepVelocity(pad: selectedPad, step: step) > 0
        sc_set_step(core, Int32(pattern), Int32(selectedPad), Int32(step), on ? 0 : 1, 0)
        stepsVersion &+= 1
        markDirty()
    }

    var patternLength: Int { Int(sc_get_pattern_length(core, Int32(pattern))) }

    func setPatternLength(_ steps: Int) {
        sc_set_pattern_length(core, Int32(pattern), Int32(steps))
        if page * 16 >= steps { page = 0 }
        stepsVersion &+= 1
        markDirty()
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
        sc_copy_pattern(core, Int32(pattern), Int32(target))
        message = "Pattern \(pattern + 1) copié vers \(target + 1)"
        markDirty()
    }

    /// Pistes de la banque qui ont au moins un pas dans le pattern affiché.
    func trackHasSteps(_ pad: Int) -> Bool {
        let len = patternLength
        for s in 0..<len where stepVelocity(pad: pad, step: s) > 0 { return true }
        return false
    }

    // MARK: - Sampling

    func armSampling(_ on: Bool) {
        guard on else {
            samplingArmed = false
            return
        }
        if audio.hasRecordPermission {
            samplingArmed = true
        } else {
            audio.requestRecordPermission { [weak self] granted in
                self?.samplingArmed = granted
                if !granted {
                    self?.message = "Accès au micro refusé : Réglages > Confidentialité > Micro > Sampler"
                }
            }
        }
    }

    private func beginSampling(pad: Int) {
        if audio.startRecording() {
            recordingPad = pad
        } else {
            message = "Pas d'entrée audio disponible"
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
                message = "Enregistrement trop court"
                return
            }
            if normalizeRecordings { data = SampleIO.normalize(data) }
            let name = "REC \(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium))"
            try storeAndAssign(data, name: name, pad: pad)
            Log.write("Sample enregistré sur le pad \(pad) : \(data.frames) frames depuis \(audio.inputName)")
        } catch {
            message = "Échec de l'enregistrement : \(error.localizedDescription)"
            Log.write(message ?? "")
        }
    }

    /// Écrit l'audio dans le dossier du projet et l'assigne à un pad.
    private func storeAndAssign(_ data: AudioData, name: String, pad: Int) throws {
        let file = UUID().uuidString + ".caf"
        try SampleIO.write(data, to: samplesDir.appendingPathComponent(file))
        loadIntoEngine(file: file, data: data)
        project.pads[pad] = PadConfig(sampleFile: file, name: name)
        apply(pad)
        releaseUnusedSamples()
        save()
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
                try storeAndAssign(data, name: url.deletingPathExtension().lastPathComponent, pad: pad)
                imported += 1
                pad += 1
                if pad % Layout.padsPerBank == 0 { break }  // on reste dans la banque
            } catch {
                message = "\(url.lastPathComponent) : \(error.localizedDescription)"
                Log.write(message ?? "")
            }
        }
        if imported > 1 { message = "\(imported) samples importés" }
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
                message = "Trop de samples chargés (256 max)"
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
        project.pads[pad] = PadConfig()
        apply(pad)
        releaseUnusedSamples()
        markDirty()
    }

    func normalizePad(_ pad: Int) {
        guard let file = project.pads[pad].sampleFile else { return }
        do {
            let data = try SampleIO.load(url: samplesDir.appendingPathComponent(file), targetRate: audio.sampleRate)
            let name = project.pads[pad].name
            var cfg = project.pads[pad]
            try storeAndAssign(SampleIO.normalize(data), name: name, pad: pad)
            cfg.sampleFile = project.pads[pad].sampleFile
            project.pads[pad] = cfg
            apply(pad)
        } catch {
            message = "Normalisation impossible : \(error.localizedDescription)"
        }
    }

    // MARK: - Découpe en slices

    /// Découpe la zone du pad en slices, envoyées sur les pads de la banque courante.
    func slice(pad: Int, byTransients: Bool, sensitivity: Float = 0.5) {
        guard let file = project.pads[pad].sampleFile, let info = samples[file] else { return }
        let source = project.pads[pad]
        let total = info.frames
        let startF = Int(min(source.start, source.end) * Float(total - 1))
        let endF = Int(max(source.start, source.end) * Float(total - 1))
        guard endF - startF > 1000 else { return }

        var bounds: [Int] = []
        if byTransients {
            guard let data = try? SampleIO.load(url: samplesDir.appendingPathComponent(file),
                                                targetRate: audio.sampleRate) else { return }
            let mono = Array(data.mono[startF..<min(endF, data.frames)])
            var out = [Int32](repeating: 0, count: 16)
            let count = Int(sc_detect_onsets(mono, Int32(mono.count), audio.sampleRate, &out, 16, sensitivity))
            bounds = out.prefix(count).map { startF + Int($0) }
        } else {
            let n = 16
            bounds = (0..<n).map { startF + (endF - startF) * $0 / n }
        }
        bounds.append(endF)

        let firstPad = bank * Layout.padsPerBank
        for i in 0..<(bounds.count - 1) {
            var cfg = source
            cfg.start = Float(bounds[i]) / Float(total - 1)
            cfg.end = Float(bounds[i + 1]) / Float(total - 1)
            cfg.name = "\(source.name.prefix(10)) \(i + 1)"
            cfg.muted = false
            cfg.soloed = false
            project.pads[firstPad + i] = cfg
            apply(firstPad + i)
        }
        message = "\(bounds.count - 1) slices sur la banque \(["A", "B", "C", "D"][bank])"
        releaseUnusedSamples()
        markDirty()
    }

    // MARK: - Sauvegarde

    func save() {
        var steps: [StepData] = []
        for p in 0..<Layout.patterns {
            project.patternLengths[p] = Int(sc_get_pattern_length(core, Int32(p)))
            for pad in 0..<Layout.pads {
                for s in 0..<Layout.maxSteps {
                    let v = sc_get_step_velocity(core, Int32(p), Int32(pad), Int32(s))
                    if v > 0 {
                        let note = sc_get_step_semitones(core, Int32(p), Int32(pad), Int32(s))
                        steps.append(StepData(pattern: p, pad: pad, step: s, velocity: v, note: note))
                    }
                }
            }
        }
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
        let used = Set(project.pads.compactMap { $0.sampleFile })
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
                Log.write("Projet illisible, sauvegardé à part : \(error.localizedDescription)")
                try? fm.moveItem(at: projectURL, to: projectDir.appendingPathComponent("projet-illisible-\(Int(Date().timeIntervalSince1970)).json"))
                project = Project()
            }
        }
        for pad in 0..<Layout.pads {
            if let file = project.pads[pad].sampleFile { ensureLoaded(file) }
            apply(pad)
        }
        for p in 0..<Layout.patterns { sc_set_pattern_length(core, Int32(p), Int32(project.patternLengths[p])) }
        for s in project.steps {
            sc_set_step(core, Int32(s.pattern), Int32(s.pad), Int32(s.step), s.velocity, s.note)
        }
        project.steps = []
        sc_set_tempo(core, project.tempo)
        sc_set_swing(core, project.swing)
        applyChain()
        dirty = false
    }

    func newProject() {
        sc_set_playing(core, 0)
        isPlaying = false
        for p in 0..<Layout.patterns {
            sc_clear_pattern(core, Int32(p))
            sc_set_pattern_length(core, Int32(p), 16)
        }
        project = Project()
        for pad in 0..<Layout.pads { apply(pad) }
        releaseUnusedSamples()
        sc_set_tempo(core, project.tempo)
        sc_set_swing(core, project.swing)
        applyChain()
        pattern = 0
        sc_set_pattern(core, 0)
        save()
    }
}
