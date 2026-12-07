import AVFoundation

/// Accumule l'audio de l'entrée (micro ou interface USB-C) pendant un enregistrement.
/// append() est appelé par le thread du "tap" d'AVAudioEngine, take() par l'interface.
final class InputRecorder {
    private let lock = NSLock()
    private var left: [Float] = []
    private var right: [Float] = []
    private var sampleRate: Double = 48_000
    private var maxFrames = 0

    func reset(sampleRate: Double, maxSeconds: Double = 300) {
        lock.lock()
        self.sampleRate = sampleRate
        maxFrames = Int(sampleRate * maxSeconds)
        left = []
        right = []
        left.reserveCapacity(Int(sampleRate * 10))
        right.reserveCapacity(Int(sampleRate * 10))
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard n > 0, channels > 0 else { return }
        lock.lock()
        if left.count + n <= maxFrames {
            left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: n))
            let r = channels > 1 ? data[1] : data[0]
            right.append(contentsOf: UnsafeBufferPointer(start: r, count: n))
        }
        lock.unlock()
    }

    func take() -> AudioData {
        lock.lock()
        let result = AudioData(left: left, right: right, sampleRate: sampleRate)
        left = []
        right = []
        lock.unlock()
        return result
    }
}
