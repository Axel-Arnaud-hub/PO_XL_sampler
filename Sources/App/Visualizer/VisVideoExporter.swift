import Accelerate
import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// Export vidéo : le mix rendu hors temps réel, et un visualiseur dessiné image par image sur ce son
/// (mêmes scènes que le plein écran), encodé en H.264 1080 × 1920 à 30 i/s puis réuni avec l'audio
/// AAC dans un .mp4. Tourne en arrière-plan ; les repères du moteur (pas, fx, déclenchements de pads)
/// font réagir les scènes exactement comme en direct.
enum VisVideoExporter {
    static let width = 1080, height = 1920, fps = 30
    static let block = 256   // un repère du moteur tous les 256 échantillons

    enum ExportError: Error { case writer, encode, merge, cancelled }

    struct Timeline {
        var steps: [Int32]
        var fx: [UInt32]
        var hits: [UInt32]   // 5 compteurs par bloc
    }

    /// `progress` est appelé (hors fil principal) avec une valeur 0..1.
    static func export(kind: VisKind, left: [Float], right: [Float], sampleRate: Double, timeline: Timeline,
                       tempo: Float, tint: VisColor, audioURL: URL, to url: URL,
                       isCancelled: () -> Bool, progress: (Double) -> Void) throws {
        let dir = url.deletingLastPathComponent()
        let videoOnly = dir.appendingPathComponent("video-only.mp4")
        try? FileManager.default.removeItem(at: videoOnly)
        try? FileManager.default.removeItem(at: url)

        // 1. vidéo seule
        guard let writer = try? AVAssetWriter(outputURL: videoOnly, fileType: .mp4) else { throw ExportError.writer }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 24_000_000,
                AVVideoMaxKeyFrameIntervalKey: fps,          // une image clé par seconde : pas de dérive
                AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw ExportError.writer }
        writer.add(input)
        guard writer.startWriting() else { throw ExportError.writer }
        writer.startSession(atSourceTime: .zero)

        let frames = left.count
        let mono = (0..<frames).map { 0.5 * (left[$0] + right[$0]) }
        let duration = Double(frames) / sampleRate
        let total = max(1, Int((duration * Double(fps)).rounded(.up)))
        let raster = VisRaster(w: width, h: height)   // dessiné à la taille finale, sans mise à l'échelle
        let analyzer = VisAnalyzer(sampleRate: sampleRate)
        let nb = timeline.steps.count
        var cursor = 0   // bloc de repères de l'image en cours
        let scene = kind.make(w: width, h: height) {
            guard cursor < nb else { return MascotInput() }
            let s = Int(timeline.steps[cursor])
            return MascotInput(step: s, playing: s >= 0, fx: Int(timeline.fx[cursor]))
        }
        if let m = scene as? VisMascotScene { m.tempo = Double(tempo) }
        let dt = 1.0 / Double(fps)

        do { try mono.withUnsafeBufferPointer { mp in
            for f in 0..<total {
                if isCancelled() { throw ExportError.cancelled }
                let t = Double(f) * dt
                let end = min(frames, Int(t * sampleRate))
                cursor = min(max(0, nb - 1), end / block)
                var now = [UInt32](repeating: 0, count: 5)
                if nb > 0 { for c in 0..<5 { now[c] = timeline.hits[cursor * 5 + c] } }
                var F = analyzer.listen(mono: mp, end: end, now: now, t: t, dt: dt)
                F.tempo = Double(tempo)
                if nb > 0 {
                    F.fx = Int(timeline.fx[cursor])
                    F.step = Int(timeline.steps[cursor])
                }
                scene.draw(F, raster, tint)
                while !input.isReadyForMoreMediaData {
                    if isCancelled() { throw ExportError.cancelled }
                    if writer.status == .failed { throw ExportError.encode }
                    usleep(2000)
                }
                guard let pool = adaptor.pixelBufferPool else { throw ExportError.encode }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let buffer = pb else { throw ExportError.encode }
                CVPixelBufferLockBaseAddress(buffer, [])
                // toile R G B X -> image vidéo B G R A, pixel pour pixel (chaque image est entièrement réécrite)
                if let base = CVPixelBufferGetBaseAddress(buffer) {
                    var src = vImage_Buffer(data: raster.px, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                            rowBytes: width * 4)
                    var dst = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
                                            rowBytes: CVPixelBufferGetBytesPerRow(buffer))
                    let map: [UInt8] = [2, 1, 0, 3]
                    vImagePermuteChannels_ARGB8888(&src, &dst, map, vImage_Flags(kvImageNoFlags))
                    let bpr = CVPixelBufferGetBytesPerRow(buffer)
                    let p = base.assumingMemoryBound(to: UInt8.self)
                    for y in 0..<height {
                        var o = y * bpr + 3
                        for _ in 0..<width { p[o] = 255; o += 4 }
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                if !adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) {
                    throw ExportError.encode
                }
                if f % 15 == 0 { progress(0.95 * Double(f) / Double(total)) }
            }
        } } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: videoOnly)
            throw error
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw ExportError.encode }

        // 2. vidéo + audio dans un seul fichier (sans réencodage)
        let comp = AVMutableComposition()
        let vAsset = AVURLAsset(url: videoOnly), aAsset = AVURLAsset(url: audioURL)
        guard let vTrack = vAsset.tracks(withMediaType: .video).first,
              let aTrack = aAsset.tracks(withMediaType: .audio).first,
              let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw ExportError.merge }
        let length = CMTime(seconds: duration, preferredTimescale: 600)
        let vRange = CMTimeRange(start: .zero, duration: CMTimeMinimum(length, vAsset.duration))
        let aRange = CMTimeRange(start: .zero, duration: CMTimeMinimum(length, aAsset.duration))
        try cv.insertTimeRange(vRange, of: vTrack, at: .zero)
        try ca.insertTimeRange(aRange, of: aTrack, at: .zero)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.merge
        }
        session.outputURL = url
        session.outputFileType = .mp4
        let merged = DispatchSemaphore(value: 0)
        session.exportAsynchronously { merged.signal() }
        merged.wait()
        try? FileManager.default.removeItem(at: videoOnly)
        guard session.status == .completed else { throw ExportError.merge }
        progress(1)
    }
}
