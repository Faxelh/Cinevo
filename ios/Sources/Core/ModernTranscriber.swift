import AVFoundation
import Foundation
import Speech

/// Nouveau moteur de transcription d'Apple (iOS 26 et plus) : SpeechAnalyzer.
/// Gratuit, sans compte, entièrement sur l'iPhone, et conçu pour les longs enregistrements
/// (films, réunions) : il ne s'arrête plus au premier silence comme l'ancienne dictée et
/// ponctue lui-même. Le modèle de la langue est téléchargé une fois par iOS si besoin.
enum ModernTranscriber {
    struct Failure: Error {}

    /// Vrai si l'iPhone et l'app peuvent utiliser le nouveau moteur.
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Transcrit le son d'un fichier (m4a, wav…). `progress` reçoit 0…1.
    /// `stop` : arrêt demandé ; les mots déjà reconnus sont rendus.
    static func transcribe(_ audio: URL, language: String, total: Double, stop: @escaping () -> Bool,
                           progress: @escaping (Double) -> Void) async throws -> [SpokenWord] {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return try await run(audio, language: language, total: total, stop: stop, progress: progress)
        }
        #endif
        throw Failure()
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func run(_ audio: URL, language: String, total: Double, stop: @escaping () -> Bool,
                            progress: @escaping (Double) -> Void) async throws -> [SpokenWord] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw Failure()
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])
        // Modèle de la langue : téléchargé par iOS la première fois.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: audio)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: nil)
        // Les résultats sont lus pendant l'analyse.
        let collector = Task { () -> [SpokenWord] in
            var words: [SpokenWord] = []
            do {
                for try await result in transcriber.results where result.isFinal {
                    let start = result.range.start.seconds, end = CMTimeRangeGetEnd(result.range).seconds
                    guard start.isFinite, end.isFinite else { continue }
                    // Chaque morceau de la phrase porte son propre minutage ; un espace ou un signe reprend celui d'avant.
                    var pieces: [(text: String, start: Double, end: Double)] = []
                    var timed = false
                    for run in result.text.runs {
                        let text = String(result.text[run.range].characters)
                        if let place = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self], place.start.seconds.isFinite, place.duration.seconds.isFinite {
                            pieces.append((text, place.start.seconds, CMTimeRangeGetEnd(place).seconds))
                            timed = true
                        } else {
                            let at = pieces.last?.end ?? start
                            pieces.append((text, at, at))
                        }
                    }
                    if !timed { pieces = [(String(result.text.characters), start, max(end, start + 0.3))] }
                    words += SubtitleBuilder.words(pieces, language: language)
                    if total > 0 { progress(min(1, end / total)) }
                }
            } catch {
                // Une erreur en cours de film ne jette pas ce qui est déjà reconnu.
                if words.isEmpty { throw error }
            }
            return words
        }
        let guardian = Task {
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 300_000_000)
                if stop() { await analyzer.cancelAndFinishNow(); return }
            }
        }
        defer { guardian.cancel() }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }
    #endif
}
