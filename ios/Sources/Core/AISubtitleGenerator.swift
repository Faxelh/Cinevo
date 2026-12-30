import AVFoundation
import Speech
import UIKit

/// Transcription locale du système, exécutée sur l'appareil quand iOS la prend en charge.
enum AISubtitleGenerator {
    private struct CuePart: Codable {
        let start: Double
        let duration: Double
        let text: String
        /// Confiance du moteur (0 à 1), quand il la donne.
        var sure: Float? = nil
    }

    /// Travail déjà fait sur une vidéo : on peut reprendre là où on s'était arrêté.
    private struct Saved: Codable {
        var nextIndex: Int
        var parts: [CuePart]
    }

    private static func storeURL(for url: URL) -> URL {
        var hash: UInt64 = 1469598103934665603
        // La langue compte : reprendre en anglais un travail commencé en français mélangeait les deux.
        for byte in Array((url.path + "|" + currentLanguage).utf8) { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Faxel/subtitles", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(hash).json")
    }

    private static func loadSaved(_ url: URL) -> Saved {
        guard let data = try? Data(contentsOf: storeURL(for: url)),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            return Saved(nextIndex: 0, parts: [])
        }
        return saved
    }

    private static func save(_ saved: Saved, for url: URL) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: storeURL(for: url), options: .atomic)
    }

    /// Oublie le travail en cours sur cette vidéo (pour tout refaire depuis le début).
    static func forget(_ url: URL) {
        try? FileManager.default.removeItem(at: storeURL(for: url))
    }

    /// Arrête la génération en cours ; ce qui est déjà transcrit est gardé.
    static func stop() {
        cancelled = true
    }

    private static var cancelled = false
    /// Langue de la transcription en cours (pour la typographie).
    private static var currentLanguage = "fr"
    /// Mots déjà reconnus juste avant : donnés en contexte pour la suite.
    private static var recent: [String] = []
    /// Mots du nom du fichier (titre, noms propres) : la reconnaissance les retrouve mieux.
    private static var titleWords: [String] = []
    /// Niveaux sonores du film (une valeur toutes les 250 ms) et seuil de silence.
    private static var levels: [Float] = []
    private static var silenceThreshold: Float = 0.01
    /// Débuts de segment, calés sur les silences quand c'est possible.
    private static var starts: [Double] = []

    /// Reconnaissance en ligne : bien plus précise et ponctuée, mais le son est envoyé à Apple.
    static var onlineRecognition: Bool {
        UserDefaults.standard.bool(forKey: "subtitlesOnline")
    }
    /// Vrai pendant une génération (pour ne pas en lancer deux).
    static var isRunning: Bool { running }
    enum Failure: LocalizedError {
        case unsupportedLanguage
        case permissionDenied
        case audioExtraction
        case noSpeech
        case tooQuiet
        case busy
        case stopped

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage: return L("Le modèle de reconnaissance hors ligne n'est pas disponible pour cette langue sur cet iPhone.")
            case .permissionDenied: return L("Autorisez la reconnaissance vocale de Cinevo dans Réglages pour générer les sous-titres.")
            case .audioExtraction: return L("Cinevo n'a pas pu lire le son de cette vidéo. Essayez une autre piste audio dans le lecteur.")
            case .busy: return L("Des sous-titres sont déjà en cours de création. Attendez la fin, ou arrêtez-les.")
            case .stopped: return L("Arrêté avant la première phrase : il n'y a rien à garder.")
            case .noSpeech: return L("Aucune parole n'a été reconnue. Vérifiez la langue choisie, et essayez « Transcription plus précise (Internet) » dans les réglages.")
            case .tooQuiet: return L("Le son de cette vidéo a été pris pour de la musique ou du silence. Essayez « Transcription plus précise (Internet) » dans les réglages.")
            }
        }
    }

    /// Segments écartés parce qu'ils semblaient sans parole : sert à expliquer un résultat vide.
    private static var skippedSilent = 0

    /// Une seule génération à la fois (un second appui ne doit pas écraser la première).
    private static var running = false
    private static let queue = DispatchQueue(label: "faxel.ai-subtitles", qos: .userInitiated)

    /// `progress` reçoit (segment traité, nombre de segments). Le résultat arrive toujours sur le fil principal.
    static func generate(from videoURL: URL, localeIdentifier: String,
                         progress: ((Int, Int) -> Void)? = nil,
                         completion: @escaping (Result<URL, Error>) -> Void) {
        // Avant tout le reste : une deuxième demande changeait la langue de la première, puis ne répondait jamais.
        guard !running else {
            DispatchQueue.main.async { completion(.failure(Failure.busy)) }
            return
        }
        running = true
        cancelled = false
        currentLanguage = localeIdentifier
        AudioPrep.language = localeIdentifier
        skippedSilent = 0
        recent = []
        titleWords = videoURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count > 2 && Int($0) == nil }
        // L'écran peut rester allumé et l'app continue un moment en arrière-plan :
        // une transcription de film dure longtemps, elle ne doit pas s'arrêter toute seule.
        DispatchQueue.main.async {
            ScreenAwake.set("subtitles", true)
        }
        var task = UIBackgroundTaskIdentifier.invalid
        DispatchQueue.main.async {
            task = UIApplication.shared.beginBackgroundTask(withName: "faxel-subtitles") {
                AISubtitleGenerator.stop()
            }
        }
        let finish: (Result<URL, Error>) -> Void = { result in
            // Sons de la scène ([Acclamations], [Rires]…) ajoutés avant de rendre le fichier.
            let deliver = {
                DispatchQueue.main.async {
                    running = false
                    ScreenAwake.set("subtitles", false)
                    if task != .invalid {
                        UIApplication.shared.endBackgroundTask(task)
                        task = .invalid
                    }
                    completion(result)
                }
            }
            if case .success(let srt) = result, !cancelled, SoundTagger.enabled || SubtitleReviewer.enabled {
                DispatchQueue.global(qos: .userInitiated).async {
                    DispatchQueue.main.async { progress?(-1, 0) }
                    // Relecture IA du texte (orthographe, mots mal entendus), minutage inchangé.
                    if SubtitleReviewer.enabled {
                        SubtitleReviewer.review(srt, language: localeIdentifier, title: titleWords.joined(separator: " "))
                    }
                    if SoundTagger.enabled {
                        SoundTagger.annotate(srt, video: videoURL, language: localeIdentifier)
                    }
                    deliver()
                }
            } else {
                deliver()
            }
        }
        func onDevice() {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                finish(.failure(Failure.permissionDenied))
                return
            }
            queue.async {
                guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
                      recognizer.isAvailable else {
                    finish(.failure(Failure.unsupportedLanguage))
                    return
                }
                // Hors ligne par défaut ; en ligne seulement si l'utilisateur l'a demandé,
                // car le son part alors chez Apple pour être reconnu.
                if !onlineRecognition && !recognizer.supportsOnDeviceRecognition {
                    finish(.failure(Failure.unsupportedLanguage))
                    return
                }
                let asset = AVURLAsset(url: videoURL)
                let duration = CMTimeGetSeconds(asset.duration)
                guard duration.isFinite, duration > 0, !asset.tracks(withMediaType: .audio).isEmpty else {
                    finish(.failure(Failure.audioExtraction))
                    return
                }
                // Carte du son : on coupe les segments dans les silences, jamais au milieu
                // d'un mot, et on saute les passages sans parole.
                // Au-delà de 45 minutes, relever la carte du son coûterait une longue attente
                // avant la première ligne : on garde alors le découpage régulier.
                levels = duration <= 2_700 ? AudioSilence.levels(of: asset) : []
                silenceThreshold = AudioSilence.threshold(levels)
                starts = boundaries(duration: duration)
                let count = starts.count
                // Reprise : on repart du segment où la dernière tentative s'était arrêtée.
                let saved = loadSaved(videoURL)
                let start = saved.nextIndex < count ? saved.nextIndex : 0
                process(asset: asset, source: videoURL, recognizer: recognizer, total: duration, count: count,
                        index: start, parts: start > 0 ? saved.parts : [], lastError: nil, retried: false,
                        progress: progress, finish: finish)
            }
        }
        }
        func onPhone() {
        // Nouveau moteur d'Apple (iOS 26 et plus) : gratuit, sur l'iPhone, fait pour les films, d'un seul tenant.
        // En cas d'échec (langue non prise en charge, modèle indisponible), l'ancien moteur prend le relais.
        guard ModernTranscriber.available, UserDefaults.standard.object(forKey: "subtitleModern") as? Bool ?? true else { return onDevice() }
        queue.async {
            modern(videoURL, language: localeIdentifier, progress: progress) { parts in
                if let parts, !parts.isEmpty {
                    writeSubtitles(parts, completion: finish)
                } else if cancelled {
                    finish(.failure(Failure.stopped))
                } else {
                    onDevice()
                }
            }
        }
        }
        // Transcription studio (Whisper, en ligne) quand elle est choisie et qu'une clé existe :
        // bien plus précise que la reconnaissance de l'iPhone (ponctuation, mots rapides, accents,
        // musique de fond). En cas d'échec, on repasse automatiquement par l'iPhone.
        if WhisperSubtitles.enabled {
            queue.async {
                whisper(videoURL, language: localeIdentifier, progress: progress) { result in
                    // Arrêté en route : ce qui est transcrit est gardé.
                    if case .success(let parts) = result, !parts.isEmpty {
                        writeSubtitles(parts, completion: finish)
                    } else if cancelled {
                        finish(.failure(Failure.stopped))
                    } else {
                        onPhone()
                    }
                }
            }
            return
        }
        onPhone()
    }

    // MARK: - Nouveau moteur d'Apple (iOS 26+)

    /// Le son est extrait une fois, puis transcrit d'un seul tenant : plus de phrases coupées aux jointures,
    /// et chaque mot garde l'instant exact donné par le moteur.
    private static func modern(_ videoURL: URL, language: String, progress: ((Int, Int) -> Void)?,
                               done: @escaping ([CuePart]?) -> Void) {
        let asset = AVURLAsset(url: videoURL)
        let total = CMTimeGetSeconds(asset.duration)
        guard total.isFinite, total > 0 else { done(nil); return }
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-modern-\(UUID().uuidString).wav")
        guard AudioPrep.fullTrack(from: asset, to: audio, stop: { cancelled }) else {
            try? FileManager.default.removeItem(at: audio)
            done(nil)
            return
        }
        Task {
            let heard = try? await ModernTranscriber.transcribe(audio, language: language, total: total, stop: { cancelled }) { fraction in
                DispatchQueue.main.async { progress?(min(99, Int(fraction * 100)), 100) }
            }
            try? FileManager.default.removeItem(at: audio)
            done(heard?.map { CuePart(start: $0.start, duration: $0.end - $0.start, text: $0.text) })
        }
    }

    // MARK: - Transcription studio (Whisper)

    /// Le son est découpé en passages de 8 minutes (16 kHz mono, nettoyé), chacun envoyé à
    /// Whisper avec la fin du passage précédent comme contexte. Les phrases reviennent avec leur
    /// ponctuation et leur minutage ; chaque mot reçoit sa place dans la phrase.
    private static func whisper(_ videoURL: URL, language: String, progress: ((Int, Int) -> Void)?,
                                done: @escaping (Result<[CuePart], Error>) -> Void) {
        let asset = AVURLAsset(url: videoURL)
        let total = CMTimeGetSeconds(asset.duration)
        guard total.isFinite, total > 0 else { done(.failure(Failure.audioExtraction)); return }
        // Passages de 8 minutes au plus, coupés dans un silence : une phrase n'est plus tranchée en deux.
        let sound = total <= 10_800 ? AudioSilence.levels(of: asset) : []
        var cuts = [0.0]
        while total - (cuts.last ?? 0) > 480 { cuts.append(AudioSilence.quietest(near: (cuts.last ?? 0) + 465, window: 14, levels: sound)) }
        let count = cuts.count
        var parts: [CuePart] = []
        var lastFailure: Error?
        var context = titleWords.joined(separator: " ")
        let code = String(language.prefix(2)).lowercased()
        func step(_ index: Int) {
            if cancelled { done(.success(parts)); return }
            guard index < count else {
                if parts.isEmpty, let lastFailure { done(.failure(lastFailure)) } else { done(.success(parts)) }
                return
            }
            DispatchQueue.main.async { progress?(index, count) }
            let start = cuts[index]
            let length = (index + 1 < count ? cuts[index + 1] : total) - start
            let clip = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-whisper-\(UUID().uuidString).wav")
            guard length > 0.5, AudioPrep.speechClip(from: asset, start: start, length: length, to: clip) else {
                try? FileManager.default.removeItem(at: clip)
                queue.async { step(index + 1) }
                return
            }
            WhisperSubtitles.transcribe(clip, language: code, prompt: context) { result in
                try? FileManager.default.removeItem(at: clip)
                switch result {
                case .success(let segments):
                    for segment in segments {
                        parts += segment.words(language: language).map { CuePart(start: start + $0.start, duration: $0.end - $0.start, text: $0.text) }
                    }
                    context = String(segments.map(\.text).joined(separator: " ").suffix(220))
                    queue.async { step(index + 1) }
                case .failure(let error):
                    // Un passage raté au tout début : on rend la main à l'iPhone.
                    lastFailure = error
                    if index == 0 { done(.failure(error)) } else { queue.async { step(index + 1) } }
                }
            }
        }
        step(0)
    }

    /// Segments d'au plus 45 s (limite des requêtes Speech), traités un par un : on extrait le son
    /// du segment, on le transcrit, on le supprime, puis on passe au suivant. Rien ne s'accumule sur le disque.
    /// 30 s : la reconnaissance du téléphone s'arrête parfois au premier long silence d'un segment ;
    /// des segments plus courts, coupés sur les silences, perdent beaucoup moins de phrases.
    private static let segmentLength = 30.0
    /// Les segments se chevauchent : un mot coupé en deux à la jointure est quand même reconnu.
    private static let overlap = 3.0

    /// Débuts de segment : la grille habituelle, recalée sur le silence le plus proche
    /// (à 4 secondes près) quand la carte du son est disponible.
    private static func boundaries(duration: Double) -> [Double] {
        let step = segmentLength - overlap
        var out: [Double] = [0]
        var time = step
        while time < duration - 1 {
            let placed = levels.isEmpty ? time : AudioSilence.quietest(near: time, window: 4.0, levels: levels)
            // On garde l'ordre et une taille de segment raisonnable.
            let safe = min(max(placed, (out.last ?? 0) + 10), (out.last ?? 0) + segmentLength - 1)
            out.append(safe)
            time = safe + step
        }
        return out
    }

    private static func process(asset: AVAsset, source: URL, recognizer: SFSpeechRecognizer, total: Double,
                                count: Int, index: Int, parts: [CuePart], lastError: Error?, retried: Bool,
                                progress: ((Int, Int) -> Void)?,
                                finish: @escaping (Result<URL, Error>) -> Void) {
        // Arrêt demandé : on garde ce qui est déjà transcrit et on écrit les sous-titres.
        if cancelled, parts.isEmpty { return finish(.failure(Failure.stopped)) }
        if cancelled {
            save(Saved(nextIndex: index, parts: parts), for: source)
            writeSubtitles(parts, completion: finish)
            return
        }
        guard index < count else {
            if parts.isEmpty {
                // « Aucune parole détectée » (code 1110 de Speech) : message clair plutôt que l'erreur système.
                let code = (lastError as NSError?)?.code
                if skippedSilent >= max(2, count / 2) {
                    finish(.failure(Failure.tooQuiet))
                } else {
                    finish(.failure(lastError == nil || code == 1110 ? Failure.noSpeech : lastError!))
                }
            } else {
                // Terminé : seconde passe sur les trous (passages avec du son où rien n'a été
                // reconnu), puis on efface la reprise : le fichier de sous-titres suffit.
                fillGaps(asset: asset, recognizer: recognizer, total: total, parts: parts) { all in
                    forget(source)
                    writeSubtitles(all, completion: finish)
                }
            }
            return
        }
        DispatchQueue.main.async { progress?(index, count) }
        let start = starts.indices.contains(index) ? starts[index] : Double(index) * (segmentLength - overlap)
        let nextStart = starts.indices.contains(index + 1) ? starts[index + 1] : total
        let length = min(segmentLength, max(0, min(total, nextStart + overlap) - start))
        /// On ignore ce qui a déjà été entendu dans le segment précédent (moitié du recouvrement).
        let keepFrom = index == 0 ? 0 : start + overlap / 2
        /// … et ce que le segment suivant entendra (l'autre moitié) : plus de mots en double à la jointure.
        let keepUntil = index + 1 < count ? nextStart + overlap / 2 : .greatestFiniteMagnitude
        func next(_ more: [CuePart], _ error: Error?) {
            let kept = more.filter {
                $0.start >= keepFrom && $0.start < keepUntil && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty
            }
            let all = parts + kept
            // On note l'avancement après chaque segment : rien n'est perdu si on coupe.
            save(Saved(nextIndex: index + 1, parts: all), for: source)
            queue.async {
                process(asset: asset, source: source, recognizer: recognizer, total: total, count: count,
                        index: index + 1, parts: all, lastError: error ?? lastError, retried: false,
                        progress: progress, finish: finish)
            }
        }
        /// Un segment qui échoue (sauf s'il est muet) est retenté une fois avant d'être abandonné.
        func retryOrSkip(_ error: Error?) {
            let code = (error as NSError?)?.code
            if !retried, error != nil, code != 1110 {
                queue.asyncAfter(deadline: .now() + 0.6) {
                    process(asset: asset, source: source, recognizer: recognizer, total: total, count: count,
                            index: index, parts: parts, lastError: lastError, retried: true,
                            progress: progress, finish: finish)
                }
            } else {
                next([], error)
            }
        }
        guard length > 0.5 else {
            next([], nil)
            return
        }
        // Passage sans parole (musique seule, silence) : inutile de l'extraire et de le transcrire.
        if AudioSilence.isSilent(from: start, length: length, levels: levels, threshold: silenceThreshold) {
            skippedSilent += 1
            next([], nil)
            return
        }
        // Le son est ramené en 16 kHz mono, débarrassé des graves de la musique et du souffle,
        // puis remonté au bon niveau : la reconnaissance comprend bien mieux.
        var output = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-audio-\(UUID().uuidString).wav")
        if !AudioPrep.speechClip(from: asset, start: start, length: length, to: output) {
            // Ce fichier résiste à la lecture directe : on repasse par l'extraction classique.
            try? FileManager.default.removeItem(at: output)
            let backup = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-audio-\(UUID().uuidString).m4a")
            guard AudioPrep.fallbackClip(from: asset, start: start, length: length, to: backup) else {
                try? FileManager.default.removeItem(at: backup)
                retryOrSkip(Failure.audioExtraction)
                return
            }
            output = backup
        }
        transcribe(output, offset: start, recognizer: recognizer) { segmentParts, error in
            try? FileManager.default.removeItem(at: output)
            if segmentParts.isEmpty, error != nil {
                retryOrSkip(error)
            } else {
                // Les derniers mots servent de contexte au segment suivant.
                recent = (recent + segmentParts.map(\.text)).suffix(18).map { $0 }
                next(segmentParts, error)
            }
        }
    }

    /// Seconde passe : la reconnaissance du téléphone abandonne souvent une phrase entière
    /// (musique, accent, voix lointaine). On repère les trous de plus de 3 s où il y a pourtant
    /// du son, et on les réécoute seuls, en petits passages de 12 s : beaucoup de phrases
    /// manquantes reviennent. Au plus 80 trous, pour ne pas rallonger sans fin.
    private static func fillGaps(asset: AVAsset, recognizer: SFSpeechRecognizer, total: Double,
                                 parts: [CuePart], done: @escaping ([CuePart]) -> Void) {
        let sorted = parts.sorted { $0.start < $1.start }
        var gaps: [(Double, Double)] = []
        var cursor = 0.0
        for part in sorted {
            if part.start - cursor > 3 { gaps.append((cursor, part.start)) }
            cursor = max(cursor, part.start + part.duration)
        }
        if total - cursor > 3 { gaps.append((cursor, total)) }
        // Découpe en fenêtres de 12 s et ne garde que celles où il y a du son.
        var windows: [(start: Double, length: Double, from: Double, to: Double)] = []
        for (from, to) in gaps {
            var start = max(0, from - 0.3)
            while start < to - 1, windows.count < 80 {
                let length = min(12, to - start + 0.3)
                if !AudioSilence.isSilent(from: start, length: length, levels: levels, threshold: silenceThreshold) {
                    windows.append((start, length, from, to))
                }
                start += 12
            }
        }
        guard !windows.isEmpty, !cancelled else { done(parts); return }
        var found: [CuePart] = []
        func step(_ index: Int) {
            guard index < windows.count, !cancelled else {
                done(parts + found)
                return
            }
            let (start, length, from, to) = windows[index]
            let clip = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-gap-\(UUID().uuidString).wav")
            guard AudioPrep.speechClip(from: asset, start: start, length: length, to: clip) else {
                try? FileManager.default.removeItem(at: clip)
                queue.async { step(index + 1) }
                return
            }
            transcribe(clip, offset: start, recognizer: recognizer) { more, _ in
                try? FileManager.default.removeItem(at: clip)
                // Seulement ce qui tombe vraiment dans le trou (pas de doublon avec les voisins).
                found += more.filter { $0.start + $0.duration / 2 >= from && $0.start + $0.duration / 2 < to }
                queue.async { step(index + 1) }
            }
        }
        step(0)
    }

    /// Transcrit un segment. Un segment muet (erreur « aucune parole ») est simplement ignoré, et la
    /// reconnaissance qui ne répond pas au bout de 90 s est abandonnée pour ne pas bloquer la suite.
    private static func transcribe(_ url: URL, offset: Double, recognizer: SFSpeechRecognizer,
                                   done: @escaping ([CuePart], Error?) -> Void) {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = !onlineRecognition
        // Ponctuation : des phrases qui se terminent vraiment, donc des sous-titres mieux coupés.
        request.addsPunctuation = true
        request.taskHint = .dictation
        // Contexte : le titre du film et les mots qui viennent d'être dits. La reconnaissance
        // s'en sert pour les noms propres et pour ne pas repartir de zéro à chaque segment.
        let context = (titleWords + recent).filter { !$0.isEmpty }
        if !context.isEmpty { request.contextualStrings = Array(context.suffix(60)) }
        let lock = NSLock()
        var finished = false
        var task: SFSpeechRecognitionTask?
        func complete(_ parts: [CuePart], _ error: Error?) {
            lock.lock()
            if finished { lock.unlock(); return }
            finished = true
            lock.unlock()
            task?.cancel()
            done(parts, error)
        }
        task = recognizer.recognitionTask(with: request) { result, error in
            if let result = result, result.isFinal {
                // Plusieurs transcriptions sont proposées : on garde celle dont les mots
                // sont les plus sûrs, pas simplement la première.
                let best = result.transcriptions.max { left, right in
                    func score(_ t: SFTranscription) -> Float {
                        let known = t.segments.filter { $0.confidence > 0 }
                        guard !known.isEmpty else { return 0 }
                        return known.reduce(0) { $0 + $1.confidence } / Float(known.count)
                    }
                    return score(left) < score(right)
                } ?? result.bestTranscription
                // Tous les mots sont gardés : écarter ceux dont la confiance était basse faisait
                // sauter des mots au milieu des phrases. Seuls les très douteux (< 5 %) sont retirés.
                let parts = best.segments
                    .filter { $0.confidence == 0 || $0.confidence >= 0.05 }
                    .map { CuePart(start: offset + $0.timestamp, duration: $0.duration, text: $0.substring, sure: $0.confidence > 0 ? $0.confidence : nil) }
                complete(parts, nil)
            } else if let error = error {
                complete([], error)
            }
        }
        queue.asyncAfter(deadline: .now() + 90) {
            complete([], Failure.noSpeech)
        }
    }

    private static func writeSubtitles(_ parts: [CuePart], completion: @escaping (Result<URL, Error>) -> Void) {
        // Un morceau rendu par le moteur peut contenir plusieurs mots, ou aucun espace (chinois).
        let heard = parts.flatMap { SubtitleBuilder.words(of: $0.text, from: $0.start, to: $0.start + max(0.05, $0.duration), language: currentLanguage) }
        let french = currentLanguage.hasPrefix("fr")
        let blocks = SubtitleBuilder.build(heard, language: currentLanguage).enumerated().map { index, cue in
            "\(index + 1)\n\(time(cue.start)) --> \(time(cue.end))\n\(SubtitleStyle.wrap(SubtitleStyle.typography(cue.text, french: french)))"
        }
        guard !blocks.isEmpty else { return completion(.failure(cancelled ? Failure.stopped : Failure.noSpeech)) }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("faxel-\(UUID().uuidString).srt")
        do {
            try Data((blocks.joined(separator: "\n\n") + "\n").utf8).write(to: output, options: .atomic)
            DispatchQueue.main.async { completion(.success(output)) }
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
        }
    }

    // MARK: - Langue parlée

    /// Écoute un court extrait et dit laquelle des langues proposées correspond le mieux.
    /// Renvoie nil quand aucune ne ressort (silence, musique seule…).
    static func detectLanguage(in videoURL: URL, candidates: [String],
                               completion: @escaping (String?) -> Void) {
        // Le contexte d'une autre vidéo influençait le choix.
        if !running { (titleWords, recent) = ([], []); AudioPrep.language = nil }
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            queue.async {
                let asset = AVURLAsset(url: videoURL)
                let duration = CMTimeGetSeconds(asset.duration)
                guard duration.isFinite, duration > 5, !asset.tracks(withMediaType: .audio).isEmpty else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                // Un extrait pris au tiers de la vidéo : le générique du début est souvent muet.
                let start = min(max(0, duration / 3), max(0, duration - 25))
                let length = min(25, duration - start)
                var output = FileManager.default.temporaryDirectory
                    .appendingPathComponent("faxel-lang-\(UUID().uuidString).wav")
                if !AudioPrep.speechClip(from: asset, start: start, length: length, to: output) {
                    try? FileManager.default.removeItem(at: output)
                    let backup = FileManager.default.temporaryDirectory
                        .appendingPathComponent("faxel-lang-\(UUID().uuidString).m4a")
                    guard AudioPrep.fallbackClip(from: asset, start: start, length: length, to: backup) else {
                        try? FileManager.default.removeItem(at: backup)
                        DispatchQueue.main.async { completion(nil) }
                        return
                    }
                    output = backup
                }
                let clip = output
                score(clip, candidates: candidates, index: 0, best: nil, bestScore: 0) { winner in
                    try? FileManager.default.removeItem(at: clip)
                    DispatchQueue.main.async { completion(winner) }
                }
            }
        }
    }

    /// Essaie chaque langue à tour de rôle et garde celle qui comprend le mieux l'extrait.
    private static func score(_ url: URL, candidates: [String], index: Int, best: String?, bestScore: Double,
                              done: @escaping (String?) -> Void) {
        guard index < candidates.count else {
            // Trop peu de mots reconnus : on préfère ne rien affirmer.
            done(bestScore >= 4 ? best : nil)
            return
        }
        let language = candidates[index]
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            score(url, candidates: candidates, index: index + 1, best: best, bestScore: bestScore, done: done)
            return
        }
        transcribe(url, offset: 0, recognizer: recognizer) { parts, _ in
            // Des mots, mais surtout des mots sûrs : dans la mauvaise langue, le moteur en invente avec peu de confiance.
            let value = parts.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.reduce(0.0) { $0 + Double($1.sure ?? 0.5) } * 2
            if value > bestScore {
                score(url, candidates: candidates, index: index + 1, best: language, bestScore: value, done: done)
            } else {
                score(url, candidates: candidates, index: index + 1, best: best, bestScore: bestScore, done: done)
            }
        }
    }

    private static func time(_ seconds: Double) -> String {
        let milliseconds = max(0, Int((seconds * 1000).rounded()))
        let hours = milliseconds / 3_600_000
        let minutes = (milliseconds / 60_000) % 60
        let secs = (milliseconds / 1_000) % 60
        let millis = milliseconds % 1_000
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, secs, millis)
    }
}
