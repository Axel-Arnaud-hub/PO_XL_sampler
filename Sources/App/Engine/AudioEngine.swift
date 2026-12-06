import AVFoundation
import UIKit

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
            try AVAudioSession.sharedInstance().setActive(true)
            engine.prepare()
            try engine.start()
            lastError = nil
        } catch {
            lastError = "Moteur audio : \(error.localizedDescription)"
            Log.write(lastError ?? "")
        }
    }

    /// Reconstruit le graphe audio (après une réinitialisation des services média ou un moteur muet).
    func rebuild() {
        Log.write("Reconstruction du graphe audio")
        if isTapping {
            engine.inputNode.removeTap(onBus: 0)
            isTapping = false
        }
        engine.stop()
        if let node = sourceNode {
            engine.disconnectNodeOutput(node)
            engine.detach(node)
            engine.attach(node)
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        inputPrepared = false
        start()
    }

    /// Retour au premier plan : on réactive la session et on relance le moteur s'il s'est arrêté
    /// (autre appli qui a pris l'audio, appel, mise en veille…).
    func resume() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            Log.write("Réactivation de la session : \(error.localizedDescription)")
        }
        if !engine.isRunning {
            Log.write("Moteur arrêté au retour dans l'appli, redémarrage")
            start()
            if !engine.isRunning { rebuild() }
        }
    }

    /// Redémarre après un appel, un changement de sortie (casque, interface USB-C)...
    private func observeSystem() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                Log.write("Audio interrompu par le système")
            } else {
                self?.resume()
            }
        })
        // iOS ne prévient pas toujours de la fin d'une interruption (autre appli qui a joué du son) :
        // on vérifie à chaque retour au premier plan.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.resume()
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.engine.isRunning else { return }
            self.start()
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,
                                            object: engine, queue: .main) { [weak self] _ in
            Log.write("Configuration audio modifiée, redémarrage")
            self?.start()
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Log.write("Services média réinitialisés")
            self?.rebuild()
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
