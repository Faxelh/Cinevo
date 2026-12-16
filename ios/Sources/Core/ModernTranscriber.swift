import AVFoundation
import Foundation
import Speech

/// Nouveau moteur de transcription d'Apple (iOS 26 et plus) : SpeechAnalyzer.
/// Gratuit, sans compte, entièrement sur l'iPhone, et conçu pour les longs enregistrements
/// (films, réunions) : il ne s'arrête plus au premier silence comme l'ancienne dictée et
/// ponctue lui-même. Le modèle de la langue est téléchargé une fois par iOS si besoin.
enum ModernTranscriber {
    /// Une phrase reconnue, avec sa place dans la vidéo (secondes).
    struct Phrase {
        let start: Double
        let end: Double
        let text: String
    }

    struct Failure: Error {}

    /// Vrai si l'iPhone et l'app peuvent utiliser le nouveau moteur.
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Transcrit le son d'un fichier (m4a, wav…). `progress` reçoit 0…1.
    static func transcribe(_ audio: URL, language: String, total: Double,
                           progress: @escaping (Double) -> Void) async throws -> [Phrase] {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return try await run(audio, language: language, total: total, progress: progress)
        }
        #endif
        throw Failure()
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func run(_ audio: URL, language: String, total: Double,
                            progress: @escaping (Double) -> Void) async throws -> [Phrase] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw Failure()
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [])
        // Modèle de la langue : téléchargé par iOS la première fois.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: audio)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: nil)
        // Les résultats sont lus pendant l'analyse.
        let collector = Task { () -> [Phrase] in
            var phrases: [Phrase] = []
            for try await result in transcriber.results where result.isFinal {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let start = result.range.start.seconds
                let end = CMTimeRangeGetEnd(result.range).seconds
                guard start.isFinite, end.isFinite else { continue }
                phrases.append(Phrase(start: start, end: max(end, start + 0.3), text: text))
                if total > 0 { progress(min(1, end / total)) }
            }
            return phrases
        }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }
    #endif
}
