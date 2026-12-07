import AVFoundation

/// Audio stéréo en mémoire, 32 bits flottants.
struct AudioData {
    var left: [Float]
    var right: [Float]
    var sampleRate: Double

    var frames: Int { left.count }

    init(left: [Float], right: [Float], sampleRate: Double) {
        self.left = left
        self.right = right
        self.sampleRate = sampleRate
    }

    /// Copie un buffer AVAudio (mono ou stéréo, non entrelacé).
    init(buffer: AVAudioPCMBuffer) {
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        sampleRate = buffer.format.sampleRate
        guard n > 0, channels > 0, let data = buffer.floatChannelData else {
            left = []
            right = []
            return
        }
        left = Array(UnsafeBufferPointer(start: data[0], count: n))
        right = channels > 1 ? Array(UnsafeBufferPointer(start: data[1], count: n)) : left
    }

    func makeBuffer() -> AVAudioPCMBuffer? {
        guard frames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let data = buffer.floatChannelData
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            data[0][i] = left[i]
            data[1][i] = right[i]
        }
        return buffer
    }

    var mono: [Float] {
        var out = [Float](repeating: 0, count: frames)
        for i in 0..<frames { out[i] = 0.5 * (left[i] + right[i]) }
        return out
    }
}

enum SampleError: LocalizedError {
    case unreadable
    case empty
    case conversion

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Unreadable audio file"
        case .empty: return "Empty audio file"
        case .conversion: return "Sample rate conversion failed"
        }
    }
}

enum SampleIO {
    /// Lit n'importe quel format géré par iOS (WAV, AIFF, CAF, FLAC, M4A, MP3)
    /// et le convertit à la fréquence du moteur.
    static func load(url: URL, targetRate: Double) throws -> AudioData {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let length = AVAudioFrameCount(file.length)
        guard length > 0 else { throw SampleError.empty }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else {
            throw SampleError.unreadable
        }
        try file.read(into: buffer)
        let data = AudioData(buffer: buffer)
        guard data.frames > 0 else { throw SampleError.empty }
        return try resample(data, to: targetRate)
    }

    /// Conversion de fréquence en qualité maximale (algorithme "mastering" d'Apple).
    static func resample(_ data: AudioData, to rate: Double) throws -> AudioData {
        if abs(data.sampleRate - rate) < 0.5 { return data }
        guard let input = data.makeBuffer(),
              let outFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let converter = AVAudioConverter(from: input.format, to: outFormat)
        else { throw SampleError.conversion }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering

        let capacity = AVAudioFrameCount(Double(data.frames) * rate / data.sampleRate) + 8192
        guard let output = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else {
            throw SampleError.conversion
        }
        var delivered = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if delivered {
                inputStatus.pointee = .endOfStream
                return nil
            }
            delivered = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error { throw error ?? SampleError.conversion }
        let result = AudioData(buffer: output)
        guard result.frames > 0 else { throw SampleError.conversion }
        return result
    }

    /// Écrit en CAF 32 bits flottants, sans perte.
    static func write(_ data: AudioData, to url: URL) throws {
        guard let buffer = data.makeBuffer() else { throw SampleError.empty }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: data.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    /// Écrit en WAV 24 bits (export, lisible partout : FL Studio, PO, etc.).
    static func writeWav(_ data: AudioData, to url: URL) throws {
        guard let buffer = data.makeBuffer() else { throw SampleError.empty }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: data.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    /// Écrit en M4A (AAC 256 kb/s) : léger, lisible partout. iOS n'encode pas le MP3 sans librairie externe.
    static func writeM4a(_ data: AudioData, to url: URL) throws {
        guard let buffer = data.makeBuffer() else { throw SampleError.empty }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: data.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }

    /// Crêtes pour dessiner la forme d'onde.
    static func peaks(_ data: AudioData, bins: Int = 600) -> [Float] {
        guard data.frames > 0, bins > 0 else { return [] }
        var out = [Float](repeating: 0, count: bins)
        let per = max(1, data.frames / bins)
        for b in 0..<bins {
            let start = b * data.frames / bins
            let end = min(data.frames, start + per)
            var m: Float = 0
            var i = start
            while i < end {
                m = max(m, abs(data.left[i]), abs(data.right[i]))
                i += 1
            }
            out[b] = m
        }
        return out
    }

    /// Retire le silence au début (seuil en dB), en gardant quelques ms avant l'attaque.
    static func trimLeadingSilence(_ data: AudioData, thresholdDb: Float, prerollMs: Double = 5) -> AudioData {
        let threshold = powf(10, thresholdDb / 20)
        var first = 0
        while first < data.frames, abs(data.left[first]) < threshold, abs(data.right[first]) < threshold {
            first += 1
        }
        if first >= data.frames { return data }
        let start = max(0, first - Int(prerollMs * 0.001 * data.sampleRate))
        if start == 0 { return data }
        return AudioData(left: Array(data.left[start...]), right: Array(data.right[start...]),
                         sampleRate: data.sampleRate)
    }

    /// Ramène la crête à -1 dBFS.
    static func normalize(_ data: AudioData) -> AudioData {
        var peak: Float = 0
        for i in 0..<data.frames { peak = max(peak, abs(data.left[i]), abs(data.right[i])) }
        guard peak > 1e-6 else { return data }
        let gain = 0.891 / peak
        return AudioData(left: data.left.map { $0 * gain }, right: data.right.map { $0 * gain },
                         sampleRate: data.sampleRate)
    }
}
