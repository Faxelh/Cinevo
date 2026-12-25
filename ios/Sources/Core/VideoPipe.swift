import AVFoundation
import CoreMedia
import CoreVideo
import VideoToolbox

enum VideoPipeError: LocalizedError {
    case unreadable
    case cancelled
    case failed(String?)

    var errorDescription: String? {
        switch self {
        case .unreadable: return L("Cette vidéo ne peut pas être lue.")
        case .cancelled: return L("Annulé")
        case .failed(let reason): return reason ?? L("Export impossible pour cette vidéo.")
        }
    }
}

/// Accès aux pixels d'une image vidéo (YCbCr 4:2:0, 8 ou 10 bits), dans le sens où on la regarde.
/// Seules les petites zones retouchées passent en couleurs : le reste de l'image n'est jamais converti.
struct FramePixels {
    let width: Int
    let height: Int
    private let luma: UnsafeMutableRawPointer
    private let chroma: UnsafeMutableRawPointer
    private let lumaRow: Int
    private let chromaRow: Int
    private let chromaWidth: Int
    private let chromaHeight: Int
    private let deep: Bool
    // Passage d'un point affiché à un point mémoire (vidéo tournée ou en miroir).
    private let a: Int
    private let b: Int
    private let c: Int
    private let d: Int
    private let x0: Int
    private let y0: Int

    /// Le tampon doit rester verrouillé pendant l'utilisation.
    init?(_ buffer: CVPixelBuffer, turn: CGAffineTransform) {
        let format = CVPixelBufferGetPixelFormatType(buffer)
        deep = format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        guard deep || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(buffer) == 2,
              let one = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let two = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return nil }
        luma = one
        chroma = two
        lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let sideways = abs(turn.b) > 0.5
        if sideways {
            a = 0; d = 0
            b = turn.b > 0 ? 1 : -1
            c = turn.c > 0 ? 1 : -1
        } else {
            b = 0; c = 0
            a = turn.a < -0.5 ? -1 : 1
            d = turn.d < -0.5 ? -1 : 1
        }
        width = sideways ? h : w
        height = sideways ? w : h
        x0 = a + c < 0 ? width - 1 : 0
        y0 = b + d < 0 ? height - 1 : 0
    }

    @inline(__always)
    private func at(_ x: Int, _ y: Int) -> (u: Int, v: Int) {
        (a * (x - x0) + b * (y - y0), c * (x - x0) + d * (y - y0))
    }

    @inline(__always)
    private func read(_ base: UnsafeMutableRawPointer, _ row: Int, _ index: Int) -> Float {
        deep ? Float(base.load(fromByteOffset: row + index * 2, as: UInt16.self)) / 256 : Float(base.load(fromByteOffset: row + index, as: UInt8.self))
    }

    @inline(__always)
    private func write(_ value: Float, _ base: UnsafeMutableRawPointer, _ row: Int, _ index: Int) {
        if deep {
            base.storeBytes(of: UInt16(min(max(value * 256, 0), 65_535)) & 0xFFC0, toByteOffset: row + index * 2, as: UInt16.self)
        } else {
            base.storeBytes(of: UInt8(min(max(value + 0.5, 0), 255)), toByteOffset: row + index, as: UInt8.self)
        }
    }

    @inline(__always)
    private func chromaPlace(_ u: Int, _ v: Int) -> (row: Int, index: Int) {
        (min(v / 2, chromaHeight - 1) * chromaRow, min(u / 2, chromaWidth - 1) * 2)
    }

    /// Un extrait en rouge, vert, bleu (0…255).
    func patch(left: Int, top: Int, width w: Int, height h: Int) -> Patch {
        var out = [Float](repeating: 0, count: w * h * 3)
        out.withUnsafeMutableBufferPointer { data in
            for y in 0..<h {
                for x in 0..<w {
                    let (u, v) = at(left + x, top + y)
                    let light = 1.164_38 * (read(luma, v * lumaRow, u) - 16)
                    let place = chromaPlace(u, v)
                    let blue = read(chroma, place.row, place.index) - 128
                    let red = read(chroma, place.row, place.index + 1) - 128
                    let i = (y * w + x) * 3
                    data[i] = min(max(light + 1.792_74 * red, 0), 255)
                    data[i + 1] = min(max(light - 0.213_25 * blue - 0.532_91 * red, 0), 255)
                    data[i + 2] = min(max(light + 2.112_4 * blue, 0), 255)
                }
            }
        }
        return Patch(width: w, height: h, data: out)
    }

    /// Repose l'extrait, seulement là où `mask` est vrai.
    func put(_ patch: Patch, left: Int, top: Int, mask: [Bool]) {
        let w = patch.width, h = patch.height
        for by in stride(from: 0, to: h, by: 2) {
            for bx in stride(from: 0, to: w, by: 2) {
                var touched = false
                var red: Float = 0, green: Float = 0, blue: Float = 0, count: Float = 0
                for y in by..<min(by + 2, h) {
                    for x in bx..<min(bx + 2, w) {
                        let i = y * w + x
                        let r = patch.data[i * 3], g = patch.data[i * 3 + 1], b = patch.data[i * 3 + 2]
                        red += r; green += g; blue += b; count += 1
                        guard mask[i] else { continue }
                        touched = true
                        let (u, v) = at(left + x, top + y)
                        write(16 + 0.182_59 * r + 0.614_23 * g + 0.062_01 * b, luma, v * lumaRow, u)
                    }
                }
                guard touched else { continue }
                red /= count; green /= count; blue /= count
                let (u, v) = at(left + bx, top + by)
                let place = chromaPlace(u, v)
                write(128 - 0.100_64 * red - 0.338_57 * green + 0.439_22 * blue, chroma, place.row, place.index)
                write(128 + 0.439_22 * red - 0.398_94 * green - 0.040_27 * blue, chroma, place.row, place.index + 1)
            }
        }
    }

    /// Image grise réduite (moyenne de chaque petit bloc), pour chercher un logo.
    func small(_ w: Int, _ h: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        let step = max(1, width / w / 5)          // une 4K n'a pas besoin de tous ses points
        for y in 0..<h {
            let top = y * height / h, bottom = max(top + 1, (y + 1) * height / h)
            for x in 0..<w {
                let left = x * width / w, right = max(left + 1, (x + 1) * width / w)
                var sum: Float = 0, count: Float = 0
                for yy in stride(from: top, to: bottom, by: step) {
                    for xx in stride(from: left, to: right, by: step) {
                        let (u, v) = at(xx, yy)
                        sum += read(luma, v * lumaRow, u)
                        count += 1
                    }
                }
                let mean = sum / count
                out[y * w + x] = UInt8(min(max((mean - 16) * 1.164_38 + 0.5, 0), 255))
            }
        }
        return out
    }
}

/// Passages d'une vidéo, image par image, sans rien écrire.
enum VideoReading {
    static let format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    static func output(_ track: AVAssetTrack, deep: Bool = false) -> AVAssetReaderTrackOutput {
        AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : format,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
    }

    /// Appelle `use` pour `rate` images par seconde de chaque passage. `use` renvoie faux pour arrêter.
    static func frames(_ asset: AVAsset, _ track: AVAssetTrack, spans: [(start: Double, length: Double)], rate: Double,
                       use: (FramePixels) -> Bool) {
        for span in spans {
            guard let reader = try? AVAssetReader(asset: asset) else { return }
            reader.timeRange = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 600),
                                           duration: CMTime(seconds: span.length, preferredTimescale: 600))
            let output = Self.output(track)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return }
            reader.add(output)
            guard reader.startReading() else { return }
            var due: Double?
            var go = true
            while go {
                let more = autoreleasepool { () -> Bool in
                    guard let sample = output.copyNextSampleBuffer() else { return false }
                    let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    guard time >= (due ?? time) - 0.01, let buffer = CMSampleBufferGetImageBuffer(sample) else { return true }
                    due = max((due ?? time) + 1 / rate, time + 0.5 / rate)
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                    if let pixels = FramePixels(buffer, turn: track.preferredTransform) { go = use(pixels) }
                    return true
                }
                if !more { break }
            }
            reader.cancelReading()
            if !go { return }
        }
    }

    /// L'image à cet instant, dans un tampon qu'on peut retoucher.
    static func frame(_ asset: AVAsset, _ track: AVAssetTrack, at time: Double) -> CVPixelBuffer? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, time), preferredTimescale: 600),
                                       duration: CMTime(seconds: 1, preferredTimescale: 600))
        let output = Self.output(track)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            if let buffer = CMSampleBufferGetImageBuffer(sample) { return buffer }
        }
        return nil
    }
}

/// Copie une vidéo en choisissant sa définition et son débit, avec une retouche facultative de chaque image.
/// Le décodage et l'encodage passent par la puce vidéo ; la mémoire utilisée reste petite, même pour un film.
final class VideoPipe: @unchecked Sendable {
    struct Plan {
        /// Taille affichée (0 : celle de la vidéo).
        var width = 0
        var height = 0
        /// kb/s
        var video = 0
        /// kb/s (0 : son inchangé)
        var audio = 0
        var hevc = false
        /// Images par seconde au plus (0 : toutes).
        var fps = 0.0
    }

    private let lock = NSLock()
    private var stopped = false

    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }

    /// À appeler hors du fil principal. `edit` reçoit chaque image, verrouillée en écriture.
    func run(_ asset: AVAsset, to url: URL, plan: Plan, edit: ((FramePixels) -> Void)? = nil,
             progress: @escaping (Double) -> Void) throws {
        do {
            try copy(asset, to: url, plan: plan, plain: false, edit: edit, progress: progress)
        } catch VideoPipeError.failed(_) where !isStopped {
            // Certaines vidéos (HDR, tailles rares) refusent les réglages voulus : on repasse en H.264 classique.
            try? FileManager.default.removeItem(at: url)
            try copy(asset, to: url, plan: plan, plain: true, edit: edit, progress: progress)
        }
    }

    private func copy(_ asset: AVAsset, to url: URL, plan: Plan, plain: Bool, edit: ((FramePixels) -> Void)?,
                      progress: @escaping (Double) -> Void) throws {
        guard let track = asset.tracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { throw VideoPipeError.unreadable }
        writer.shouldOptimizeForNetworkUse = true
        let deep = !plain && track.hasMediaCharacteristic(.containsHDRVideo)
        let hevc = !plain && (plan.hevc || deep)
        let turn = track.preferredTransform
        let sideways = abs(turn.b) > 0.5
        let natural = track.naturalSize
        var width = sideways ? plan.height : plan.width, height = sideways ? plan.width : plan.height
        if width <= 0 || height <= 0 { width = Int(abs(natural.width).rounded()); height = Int(abs(natural.height).rounded()) }
        width = max(2, width / 2 * 2)
        height = max(2, height / 2 * 2)
        let rate = track.nominalFrameRate > 0 ? Double(track.nominalFrameRate) : 30
        let kept = plan.fps > 0 ? min(rate, plan.fps) : rate

        let video = VideoReading.output(track, deep: deep)
        video.alwaysCopiesSampleData = edit != nil
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(60, plan.video) * 1000,
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoExpectedSourceFrameRateKey: Int(kept.rounded()),
        ]
        if hevc {
            compression[AVVideoProfileLevelKey] = (deep ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
        } else {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResize,
            AVVideoCompressionPropertiesKey: compression,
        ]
        // Un réglage refusé ferait planter AVAssetWriterInput : on demande d'abord.
        guard reader.canAdd(video), writer.canApply(outputSettings: settings, forMediaType: .video) else { throw VideoPipeError.failed(nil) }
        reader.add(video)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        picture.expectsMediaDataInRealTime = false
        picture.transform = turn
        guard writer.canAdd(picture) else { throw VideoPipeError.failed(nil) }
        writer.add(picture)

        var sounds: [(AVAssetWriterInput, AVAssetReaderOutput)] = []
        for one in asset.tracks(withMediaType: .audio) {
            if let pair = sound(one, plan.audio, reader, writer) { sounds.append(pair) }
        }
        if sounds.count > 1 {     // plusieurs langues : une seule s'entend à la fois
            let group = AVAssetWriterInputGroup(inputs: sounds.map { $0.0 }, defaultInput: sounds[0].0)
            if writer.canAdd(group) { writer.add(group) }
        }

        guard reader.startReading() else { throw VideoPipeError.failed(reader.error?.localizedDescription) }
        guard writer.startWriting() else { throw VideoPipeError.failed(writer.error?.localizedDescription) }
        writer.startSession(atSourceTime: .zero)

        let total = max(asset.duration.seconds.isFinite ? asset.duration.seconds : 1, 0.1)
        let group = DispatchGroup()
        var due: Double?
        var said = 0.0
        feed(picture, video, writer, group, "cinevo.image") { sample in
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if kept < rate - 0.5 {                       // moins d'images par seconde : on en saute régulièrement
                if time < (due ?? time) - 0.25 / kept { return false }
                due = max((due ?? time) + 1 / kept, time + 0.5 / kept)
            }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return false }
            if let edit {
                CVPixelBufferLockBaseAddress(buffer, [])
                if let pixels = FramePixels(buffer, turn: turn) { edit(pixels) }
                CVPixelBufferUnlockBaseAddress(buffer, [])
            }
            if time - said > total / 200 {
                said = time
                progress(min(0.99, time / total))
                // Le téléphone chauffe : on ralentit au lieu d'insister.
                if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { usleep(120_000) }
            }
            return true
        }
        for (k, one) in sounds.enumerated() { feed(one.0, one.1, writer, group, "cinevo.son\(k)") { _ in true } }

        // Si l'écriture s'arrête, plus personne n'est rappelé : on ne reste pas bloqué.
        while group.wait(timeout: .now() + 0.5) == .timedOut {
            if writer.status != .writing { break }
            if isStopped, group.wait(timeout: .now() + 3) == .timedOut { break }
        }
        if isStopped || reader.status == .failed || writer.status != .writing {
            let reason = (reader.error ?? writer.error)?.localizedDescription
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
            throw isStopped ? VideoPipeError.cancelled : VideoPipeError.failed(reason)
        }
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw VideoPipeError.failed(writer.error?.localizedDescription)
        }
        progress(1)
    }

    /// Le son est recopié tel quel quand c'est possible, sinon refait en AAC.
    private func sound(_ track: AVAssetTrack, _ wanted: Int, _ reader: AVAssetReader, _ writer: AVAssetWriter) -> (AVAssetWriterInput, AVAssetReaderOutput)? {
        guard let first = track.formatDescriptions.first else { return nil }
        let format = first as! CMFormatDescription   // toujours ce type, garanti par AVFoundation
        let now = Double(track.estimatedDataRate) / 1000
        let aac = CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC
        if aac && (wanted <= 0 || now <= Double(wanted) * 1.15) {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
            input.expectsMediaDataInRealTime = false
            input.languageCode = track.languageCode
            if reader.canAdd(output), writer.canAdd(input) {
                reader.add(output)
                writer.add(input)
                return (input, output)
            }
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                                       AVEncoderBitRateKey: min(max(wanted > 0 ? wanted : 160, 64), 256) * 1000]
        guard writer.canApply(outputSettings: settings, forMediaType: .audio) else { return nil }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        input.languageCode = track.languageCode
        guard reader.canAdd(output), writer.canAdd(input) else { return nil }
        reader.add(output)
        writer.add(input)
        return (input, output)
    }

    private func feed(_ input: AVAssetWriterInput, _ output: AVAssetReaderOutput, _ writer: AVAssetWriter, _ group: DispatchGroup,
                      _ name: String, _ keep: @escaping (CMSampleBuffer) -> Bool) {
        final class Gate { var open = true }
        let gate = Gate()
        group.enter()
        input.requestMediaDataWhenReady(on: DispatchQueue(label: name, qos: .userInitiated)) { [weak self] in
            while gate.open && input.isReadyForMoreMediaData {
                let more = autoreleasepool { () -> Bool in
                    guard let self, !self.isStopped, writer.status == .writing, let sample = output.copyNextSampleBuffer() else { return false }
                    return keep(sample) ? input.append(sample) : true
                }
                if !more {
                    gate.open = false
                    if writer.status == .writing { input.markAsFinished() }
                    group.leave()
                }
            }
        }
    }
}

extension CompressionPlan.Source {
    /// Ce que contient une vidéo (fichier de l'app ou de Photos).
    init(_ asset: AVAsset, bytes: Double) {
        self.init()
        self.bytes = bytes
        duration = asset.duration.seconds.isFinite ? asset.duration.seconds : 0
        guard let track = asset.tracks(withMediaType: .video).first else { return }
        let size = track.naturalSize.applying(track.preferredTransform)
        width = Int(abs(size.width).rounded())
        height = Int(abs(size.height).rounded())
        fps = track.nominalFrameRate > 0 ? Double(track.nominalFrameRate) : 30
        video = Double(track.estimatedDataRate) / 1000
        audio = asset.tracks(withMediaType: .audio).reduce(0) { $0 + Double($1.estimatedDataRate) / 1000 }
        if let format = track.formatDescriptions.first {
            let kind = CMFormatDescriptionGetMediaSubType(format as! CMFormatDescription)
            hevc = kind == kCMVideoCodecType_HEVC || kind == kCMVideoCodecType_HEVCWithAlpha || kind == kCMVideoCodecType_DolbyVisionHEVC
        }
        if video < 1, duration > 0 { video = max(60, bytes * 8 / 1000 / duration - audio) }
    }
}
