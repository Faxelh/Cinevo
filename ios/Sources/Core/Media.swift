import AVFoundation
import Photos
import UIKit

/// Ajout à l'app Photos (vidéos et photos).
enum PhotoSaver {
    static func save(video: URL?, images: [URL], completion: @escaping (Bool, String?) -> Void) {
        guard video != nil || !images.isEmpty else {
            completion(false, "Aucun fichier photo ou vidéo compatible.")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false, "Autorisation Photos : \(status). Vérifiez Réglages > Apps > Cinevo > Photos.") }
                return
            }
            let background = BackgroundWork.begin("Photos")
            performChange(videos: video.map { [$0] } ?? [], images: images) { ok, message in
                BackgroundWork.end(background)
                completion(ok, message)
            }
        }
    }
}

/// Garde l'app active quelques minutes quand on la quitte pendant un enregistrement :
/// sans cela, iOS coupe la conversion et Photos répond « interrompu ».
enum BackgroundWork {
    static func begin(_ name: String) -> UIBackgroundTaskIdentifier {
        var identifier = UIBackgroundTaskIdentifier.invalid
        let start = {
            identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
                UIApplication.shared.endBackgroundTask(identifier)
                identifier = .invalid
            }
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.sync(execute: start) }
        return identifier
    }

    static func end(_ identifier: UIBackgroundTaskIdentifier) {
        guard identifier != .invalid else { return }
        DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(identifier) }
    }
}

extension PhotoSaver {
    /// Plusieurs vidéos et photos en une fois.
    static func saveMany(videos: [URL], images: [URL], completion: @escaping (Bool, String?) -> Void) {
        guard !videos.isEmpty || !images.isEmpty else {
            completion(false, "Aucun fichier photo ou vidéo compatible.")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(false, "Autorisation Photos : \(status). Vérifiez Réglages > Apps > Cinevo > Photos.") }
                return
            }
            saveOneByOne(videos: videos, images: images, completion: completion)
        }
    }

    /// Enregistre chaque fichier séparément : une vidéo refusée ne fait plus échouer tout le lot,
    /// et chacune peut être réparée si Photos la refuse. Continue même si l'app passe en arrière-plan.
    private static func saveOneByOne(videos: [URL], images: [URL], completion: @escaping (Bool, String?) -> Void) {
        let background = BackgroundWork.begin("Photos")
        var remaining = videos.map { ($0, true) } + images.map { ($0, false) }
        var saved = 0
        var lastError: String?
        func next() {
            guard !remaining.isEmpty else {
                BackgroundWork.end(background)
                let total = videos.count + images.count
                if saved == total { completion(true, nil) }
                else if saved == 0 { completion(false, lastError) }
                else { completion(true, L("{n} sur {total} ajoutés à Photos. {error}", ["n": "\(saved)", "total": "\(total)", "error": lastError ?? ""])) }
                return
            }
            let (url, isVideo) = remaining.removeFirst()
            performChange(videos: isVideo ? [url] : [], images: isVideo ? [] : [url]) { ok, message in
                if ok { saved += 1 } else { lastError = message }
                next()
            }
        }
        DispatchQueue.main.async { next() }
    }

    /// PhotoKit's older convenience constructors can fail on local downloads on
    /// recent iOS versions (including error 3302). Explicit resource requests
    /// preserve the source file and report which item could not be imported.
    private static func performChange(videos: [URL], images: [URL], allowVideoRepair: Bool = true,
                                      completion: @escaping (Bool, String?) -> Void) {
        let files = videos + images
        guard let missing = files.first(where: { !FileManager.default.isReadableFile(atPath: $0.path) }) else {
            PHPhotoLibrary.shared().performChanges({
                for video in videos {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = false
                    request.addResource(with: .video, fileURL: video, options: options)
                }
                for image in images {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.shouldMoveFile = false
                    request.addResource(with: .photo, fileURL: image, options: options)
                }
            }, completionHandler: { success, error in
                DispatchQueue.main.async {
                    guard !success, let error = error as NSError? else {
                        completion(success, success ? nil : "Photos a refusé l'enregistrement.")
                        return
                    }
                    if allowVideoRepair, videos.count == 1, images.isEmpty,
                       error.domain == "PHPhotosErrorDomain", error.code == 3302 {
                        Self.repairVideoForPhotos(videos[0]) { repaired, repairError in
                            guard let repaired = repaired else {
                                completion(false, repairError ?? error.localizedDescription)
                                return
                            }
                            Self.performChange(videos: [repaired], images: [], allowVideoRepair: false) { ok, message in
                                try? FileManager.default.removeItem(at: repaired)
                                completion(ok, message)
                            }
                        }
                        return
                    }
                    let itemName = files.first?.lastPathComponent ?? "fichier"
                    let details = error.code == 3302
                        ? "Photos a refusé « \(itemName) » (erreur 3302). Le fichier original reste dans la bibliothèque Cinevo. Vérifiez l’espace disponible et l’accès de Cinevo dans Réglages > Confidentialité et sécurité > Photos."
                        : "Impossible d’ajouter « \(itemName) » à Photos (\(error.code)) : \(error.localizedDescription)"
                    completion(false, details)
                }
            })
            return
        }
        DispatchQueue.main.async { completion(false, "Fichier inaccessible : \(missing.lastPathComponent).") }
    }

    /// Photos code 3302 means the resource failed validation. Re-export to a
    /// standard H.264/AAC container once, then retry the import without touching
    /// the user's original download.
    /// 1. Ré-emballage en .mov sans réencoder : quelques secondes, aucune perte de qualité.
    ///    Il suffit le plus souvent (Photos refuse surtout l'emballage, pas l'image).
    /// 2. Sinon, conversion H.264/AAC, relancée une fois si iOS l'a interrompue.
    private static func repairVideoForPhotos(_ source: URL, completion: @escaping (URL?, String?) -> Void) {
        export(source, preset: AVAssetExportPresetPassthrough, type: .mov) { url, _ in
            if let url {
                completion(url, nil)
                return
            }
            convertVideoForPhotos(source, retry: true, completion: completion)
        }
    }

    private static func export(_ source: URL, preset: String, type: AVFileType,
                               completion: @escaping (URL?, NSError?) -> Void) {
        let asset = AVURLAsset(url: source)
        guard AVAssetExportSession.exportPresets(compatibleWith: asset).contains(preset),
              let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(type) else {
            completion(nil, nil)
            return
        }
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("FaxelPhotos-\(UUID().uuidString).\(type == .mov ? "mov" : "mp4")")
        session.outputURL = target
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        session.exportAsynchronously {
            DispatchQueue.main.async {
                if session.status == .completed {
                    completion(target, nil)
                } else {
                    try? FileManager.default.removeItem(at: target)
                    completion(nil, session.error as NSError?)
                }
            }
        }
    }

    private static func convertVideoForPhotos(_ source: URL, retry: Bool, completion: @escaping (URL?, String?) -> Void) {
        let asset = AVURLAsset(url: source)
        let presets = AVAssetExportSession.exportPresets(compatibleWith: asset)
        // Retenter avec un profil H.264 moins lourd et compatible Photos avant
        // la qualité maximale, qui peut durer longtemps sur les vidéos longues.
        let preset = [AVAssetExportPreset1280x720, AVAssetExportPresetMediumQuality, AVAssetExportPresetHighestQuality]
            .first(where: { presets.contains($0) })
        guard let preset, let export = AVAssetExportSession(asset: asset, presetName: preset) else {
            completion(nil, "Photos refuse ce format vidéo et Cinevo n'a pas pu le convertir.")
            return
        }
        let type: AVFileType = export.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        guard export.supportedFileTypes.contains(type) else {
            completion(nil, "Aucun format compatible avec Photos n'est disponible pour cette vidéo.")
            return
        }
        let ext = type == .mp4 ? "mp4" : "mov"
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("FaxelPhotos-\(UUID().uuidString).\(ext)")
        export.outputURL = target
        export.outputFileType = type
        export.shouldOptimizeForNetworkUse = true
        export.exportAsynchronously {
            DispatchQueue.main.async {
                guard export.status == .completed else {
                    try? FileManager.default.removeItem(at: target)
                    // « Opération interrompue » (-11847) : iOS a coupé la conversion (app quittée,
                    // appel…). On recommence une fois au lieu d'échouer.
                    if retry, (export.error as NSError?)?.code == -11847 {
                        convertVideoForPhotos(source, retry: false, completion: completion)
                        return
                    }
                    completion(nil, export.error?.localizedDescription ?? "La conversion vidéo a échoué.")
                    return
                }
                completion(target, nil)
            }
        }
    }
}

/// Compression des vidéos (720p) et des sons (AAC) avec AVFoundation.
enum MediaCompressor {
    static func extractAudio(source: URL, target: URL, start: Double, end: Double?,
                             progress: ((Double) -> Void)? = nil,
                             exportSession: ((AVAssetExportSession) -> Void)? = nil,
                             completion: @escaping (Result<Void, Error>) -> Void) {
        let asset = AVURLAsset(url: source)
        guard asset.tracks(withMediaType: .audio).first != nil,
              AVAssetExportSession.exportPresets(compatibleWith: asset).contains(AVAssetExportPresetAppleM4A),
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
              export.supportedFileTypes.contains(.m4a) else {
            completion(.failure(NSError(domain: "FaxelAudioExtract", code: 1,
                                        userInfo: [NSLocalizedDescriptionKey: L("Cette vidéo ne contient pas de piste audio compatible.")])))
            return
        }
        let startTime = CMTime(seconds: max(0, start), preferredTimescale: 600)
        if let end = end, end > start {
            export.timeRange = CMTimeRange(start: startTime, duration: CMTime(seconds: end - start, preferredTimescale: 600))
        }
        export.outputURL = target
        export.outputFileType = .m4a
        export.shouldOptimizeForNetworkUse = true
        exportSession?(export)
        let progressTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            DispatchQueue.main.async { progress?(Double(export.progress)) }
        }
        export.exportAsynchronously {
            DispatchQueue.main.async {
                progressTimer.invalidate()
                if export.status == .completed {
                    progress?(1)
                    completion(.success(()))
                } else {
                    try? FileManager.default.removeItem(at: target)
                    let failure = export.error ?? NSError(
                        domain: "FaxelAudioExtract",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: L("La conversion vidéo vers audio a échoué.")]
                    )
                    completion(.failure(failure))
                }
            }
        }
    }

    static func compressVideo(source: URL, target: URL,
                              presetName requestedPreset: String = AVAssetExportPreset1280x720,
                              progress: ((Double) -> Void)? = nil,
                              completion: @escaping (Bool) -> Void) {
        let asset = AVURLAsset(url: source)
        var preset = requestedPreset
        if let track = asset.tracks(withMediaType: .video).first {
            let size = track.naturalSize.applying(track.preferredTransform)
            let shortEdge = min(abs(size.width), abs(size.height))
            if preset == AVAssetExportPreset1280x720 && shortEdge <= 720 {
                preset = AVAssetExportPresetMediumQuality
            } else if preset == AVAssetExportPreset960x540 && shortEdge <= 540 {
                preset = AVAssetExportPresetMediumQuality
            } else if preset == AVAssetExportPreset640x480 && shortEdge <= 480 {
                preset = AVAssetExportPresetLowQuality
            }
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else {
            completion(false)
            return
        }
        export.outputURL = target
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        let progressTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            DispatchQueue.main.async { progress?(Double(export.progress)) }
        }
        export.exportAsynchronously {
            let ok = export.status == .completed
            DispatchQueue.main.async {
                progressTimer.invalidate()
                if ok { progress?(1) }
                completion(ok)
            }
        }
    }

    static func compressAudio(source: URL, target: URL, bitrate: Int, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let finish: (Bool) -> Void = { ok in
                DispatchQueue.main.async { completion(ok) }
            }
            let asset = AVURLAsset(url: source)
            guard let track = asset.tracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset),
                  let writer = try? AVAssetWriter(outputURL: target, fileType: .m4a) else {
                finish(false)
                return
            }
            let pcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcm)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                finish(false)
                return
            }
            reader.add(output)
            let aac: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: bitrate,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else {
                finish(false)
                return
            }
            writer.add(input)
            guard reader.startReading(), writer.startWriting() else {
                finish(false)
                return
            }
            writer.startSession(atSourceTime: .zero)
            let queue = DispatchQueue(label: "faxel.compress")
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer() {
                        if !input.append(buffer) {
                            input.markAsFinished()
                            reader.cancelReading()
                            writer.cancelWriting()
                            finish(false)
                            return
                        }
                    } else {
                        input.markAsFinished()
                        let readOK = reader.status == .completed
                        writer.finishWriting {
                            finish(readOK && writer.status == .completed)
                        }
                        return
                    }
                }
            }
        }
    }
}
