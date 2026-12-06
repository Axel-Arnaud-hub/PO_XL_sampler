import AVFoundation

/// Relie AVAudioEngine au moteur C++.
/// Le bloc de rendu tourne sur le thread audio et ne fait qu'appeler sc_render.
final class AudioEngine {
    let core: OpaquePointer
    let sampleRate: Double
    private(set) var bufferMs: Double = 0
    private(set) var lastError: String?

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let recorder = InputRecorder()
    private var inputPrepared = false
    private var isTapping = false
    private var observers: [NSObjectProtocol] = []

    init() {
        let session = AVAudioSession.sharedInstance()
        do {
            // playAndRecord : permet de sampler le micro sans changer de mode.
            // defaultToSpeaker : sinon le son sort par l'écouteur du haut, très faible.
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)  // retour haptique des pads
            try session.setPreferredSampleRate(48_000)
            try session.setPreferredIOBufferDuration(128.0 / 48_000.0)  // 128 échantillons
            try session.setActive(true)
        } catch {
            let message = "Session audio : \(error.localizedDescription)"
            lastError = message
            Log.write(message)
        }

        let sr = session.sampleRate > 0 ? session.sampleRate : 48_000
        sampleRate = sr
        core = sc_create(sr)

        let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        let core = self.core
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return noErr }
            sc_render(core, left, right, Int32(frameCount))
            return noErr
        }
        sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        start()
        bufferMs = session.ioBufferDuration * 1000
        Log.write("Moteur démarré : \(sr) Hz, buffer \(String(format: "%.1f", bufferMs)) ms")
        observeSystem()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        engine.stop()
        sc_destroy(core)
    }

    func start() {
        guard !engine.isRunning else { return }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            lastError = "Moteur audio : \(error.localizedDescription)"
            Log.write(lastError ?? "")
        }
    }

    /// Redémarre après un appel, un changement de sortie (casque, interface USB-C)...
    private func observeSystem() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self?.start()
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: .main) { [weak self] _ in
            Log.write("Configuration audio modifiée, redémarrage")
            self?.start()
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Log.write("Services média réinitialisés")
            self?.start()
        })
    }

    // MARK: - Enregistrement

    var hasRecordPermission: Bool {
        AVAudioApplication.shared.recordPermission == .granted
    }

    func requestRecordPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }

    /// Branche l'entrée dans le graphe (une seule fois, coupure audio très brève).
    private func prepareInput() {
        guard !inputPrepared else { return }
        engine.stop()
        _ = engine.inputNode
        inputPrepared = true
        start()
    }

    /// Démarre l'enregistrement depuis l'entrée active. Renvoie false si aucune entrée.
    func startRecording() -> Bool {
        guard hasRecordPermission else { return false }
        prepareInput()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            Log.write("Aucune entrée audio disponible")
            return false
        }
        if isTapping { input.removeTap(onBus: 0) }
        recorder.reset(sampleRate: format.sampleRate)
        let recorder = self.recorder
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            recorder.append(buffer)
        }
        isTapping = true
        return true
    }

    func stopRecording() -> AudioData {
        if isTapping {
            engine.inputNode.removeTap(onBus: 0)
            isTapping = false
        }
        return recorder.take()
    }

    /// Nom de l'entrée active (micro de l'iPhone, interface USB-C...).
    var inputName: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "aucune"
    }
}
