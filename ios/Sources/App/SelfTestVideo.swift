import AVFoundation
import CoreGraphics

/// Filigrane et compression, de bout en bout, dans le simulateur de GitHub : une vidéo est fabriquée avec un logo qui
/// change de coin, l'app doit le trouver seule, l'enlever, puis alléger la vidéo. « ok », ou ce qui ne va pas.
enum SelfTestVideo {
    private static let width = 192, height = 336, rate = 10, count = 80

    static func run() -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = folder.appendingPathComponent("source.mp4"), clean = folder.appendingPathComponent("propre.mp4")
            let light = folder.appendingPathComponent("legere.mp4")
            if let trouble = try write(source) { return trouble }
            guard let look = WatermarkLook(url: source) else { return "vidéo illisible" }
            guard look.width == width, look.height == height else { return "sens de la vidéo : \(look.width)×\(look.height)" }
            if let trouble = upright(source, look) { return trouble }
            let zones = look.detect()
            guard zones.count == 2 else { return "\(zones.count) logo(s) trouvé(s) au lieu de 2" }
            guard let cleaner = WatermarkCleaner(look, boxes: zones.map(\.box), mode: .erase, strength: 0.5), cleaner.unsure == 0 else { return "logo non appris" }
            try VideoPipe().run(look.asset, to: clean, plan: .init(video: 3000), edit: { cleaner.clean($0) }) { _ in }
            let before = trace(source), after = trace(clean)
            guard before.images >= count - 6, after.images >= before.images - 1 else { return "images perdues : \(before.images) puis \(after.images)" }
            guard before.gap > 50, after.gap < 14 else { return "logo mal effacé : \(Int(before.gap)) puis \(Int(after.gap))" }

            let bytes = fileSize(source.path), limit = bytes * 0.4
            let outcome = try CompressionWork.run(AVURLAsset(url: source), bytes: bytes, choice: .limit(limit), hevc: false, to: light, pipe: VideoPipe()) { _ in }
            guard case .done(let size) = outcome else { return "compression : \(outcome)" }
            guard size <= limit * 1.02 else { return "compression : \(Int(size)) octets pour \(Int(limit)) demandés" }
            let length = AVURLAsset(url: light).duration.seconds
            guard abs(length - Double(count) / Double(rate)) < 0.4 else { return "compression : durée \(length)" }
            return "ok"
        } catch {
            return "erreur : \(error.localizedDescription)"
        }
    }

    private static func corner(_ k: Int) -> (Int, Int) { k < count / 2 ? (12, 40) : (106, 264) }

    private static func isLogo(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && x < 72 && y >= 0 && y < 24 && (x / 5) % 2 == 0 && ((y / 5) % 3 != 1 || (x / 10) % 3 == 0)
    }

    private static func back(_ x: Int, _ y: Int, _ k: Int) -> (Float, Float, Float) {
        let x = Float(x), y = Float(y), t = Float(k) * 3
        return (128 + 46 * sin((x + 3 * t) / 19) + 40 * sin((y - 2 * t) / 27), 120 + 50 * sin((x - 2 * t + y) / 31) + 30 * sin((y + 3 * t) / 13),
                140 + 44 * sin((x + y + 2.5 * t) / 23) + 36 * sin((x - 3 * t) / 41))
    }

    /// Écrite couchée et marquée « à tourner », comme une vidéo filmée avec le téléphone debout.
    private static func write(_ url: URL) throws -> String? {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: height, AVVideoHeightKey: width,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(width), ty: 0)
        input.transform = turn
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: VideoReading.format, kCVPixelBufferWidthKey as String: height, kCVPixelBufferHeightKey as String: width,
        ])
        writer.add(input)
        guard writer.startWriting() else { return "écriture impossible : \(writer.error?.localizedDescription ?? "")" }
        writer.startSession(atSourceTime: .zero)
        let all = [Bool](repeating: true, count: width * height)
        for k in 0..<count {
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return "pas de mémoire vidéo" }
            CVPixelBufferLockBaseAddress(buffer, [])
            let (left, top) = corner(k)
            var patch = Patch(width: width, height: height)
            for y in 0..<height {
                for x in 0..<width {
                    let c = back(x, y, k), i = (y * width + x) * 3
                    let a: Float = isLogo(x - left, y - top) ? 0.7 : 0
                    patch.data[i] = c.0 + (255 - c.0) * a
                    patch.data[i + 1] = c.1 + (255 - c.1) * a
                    patch.data[i + 2] = c.2 + (255 - c.2) * a
                }
            }
            FramePixels(buffer, turn: turn)?.put(patch, left: 0, top: 0, mask: all)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            for _ in 0..<2000 where !input.isReadyForMoreMediaData { usleep(5000) }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: CMTimeScale(rate))) else {
                return "image refusée : \(writer.error?.localizedDescription ?? "")"
            }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return writer.status == .completed ? nil : "fichier non terminé : \(writer.error?.localizedDescription ?? "")"
    }

    /// L'aperçu doit être dans le même sens que celui d'iOS.
    private static func upright(_ url: URL, _ look: WatermarkLook) -> String? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let one = try? generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil),
              let two = WatermarkPreview.image(look, at: 1, cleaner: nil) else { return "aperçu impossible" }
        let a = gray(one), b = gray(two)
        let gap = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
        return gap < 14 ? nil : "aperçu dans le mauvais sens (\(Int(gap)))"
    }

    private static func gray(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 48 * 84)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: 48, height: 84, bitsPerComponent: 8, bytesPerRow: 48,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 48, height: 84))
        }
        return data
    }

    /// Écart moyen avec le vrai fond sous le logo, et nombre d'images.
    private static func trace(_ url: URL) -> (gap: Double, images: Int) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return (0, 0) }
        var sum = 0.0, points = 0.0, k = 0
        VideoReading.frames(asset, track, spans: [(0, 60)], rate: 1000) { pixels in
            let (left, top) = corner(k)
            if k % 6 == 3 {
                let patch = pixels.patch(left: left, top: top, width: 72, height: 24)
                for y in 0..<24 {
                    for x in 0..<72 where isLogo(x, y) {
                        let c = back(left + x, top + y, k), i = (y * 72 + x) * 3
                        sum += Double(abs(patch.data[i] - c.0) + abs(patch.data[i + 1] - c.1) + abs(patch.data[i + 2] - c.2)) / 3
                        points += 1
                    }
                }
            }
            k += 1
            return true
        }
        return (sum / max(points, 1), k)
    }
}
