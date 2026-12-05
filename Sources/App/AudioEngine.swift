import AVFoundation

/// Relie AVAudioEngine au moteur C++.
/// Le bloc de rendu tourne sur le thread audio et ne fait qu'appeler sc_render.
final class AudioEngine: ObservableObject {
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var bufferMs: Double = 0
    @Published private(set) var errorMessage: String?

    private let engine = AVAudioEngine()
    private let core: OpaquePointer
    private var sourceNode: AVAudioSourceNode?

    init() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(48_000)
            try session.setPreferredIOBufferDuration(0.005)  // environ 5 ms de latence
            try session.setActive(true)
        } catch {
            errorMessage = "Session audio : \(error.localizedDescription)"
        }

        let sr = session.sampleRate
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

        do {
            try engine.start()
        } catch {
            errorMessage = "Moteur audio : \(error.localizedDescription)"
        }

        sampleRate = sr
        bufferMs = session.ioBufferDuration * 1000
    }

    func trigger(pad: Int, velocity: Float = 1.0) {
        sc_trigger(core, Int32(pad), velocity)
    }

    deinit {
        engine.stop()
        sc_destroy(core)
    }
}
