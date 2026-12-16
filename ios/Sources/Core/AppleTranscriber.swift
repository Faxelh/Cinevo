import AVFoundation
import Foundation
import Speech

/// Transcription gratuite et hors ligne avec le nouveau moteur d'Apple (SpeechAnalyzer,
/// iOS 26 et plus). Fait pour les longs enregistrements (films, réunions) : ponctuation,
/// phrases complètes, minutage, sans compte, sans clé et sans rien envoyer sur Internet.
/// La langue est téléchargée une fois par iOS. Sur un iPhone plus ancien, ou si l'app est
/// compilée avec un Xcode trop ancien, Cinevo garde la reconnaissance habituelle.
enum AppleTranscriber {
    struct Segment {
        let start: Double
        let end: Double
        let text: String
    }

    /// Vrai si ce moteur peut servir sur cet iPhone.
    static var available: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable }
        #endif
        return false
    }

    /// Transcrit un fichier son (un passage) et renvoie ses phrases, minutées depuis son début.
    static func transcribe(_ audio: URL, language: String, done: @escaping (Result<[Segment], Error>) -> Void) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Task {
                do {
                    done(.success(try await run(audio, language: language)))
                } catch {
                    done(.failure(error))
                }
            }
            return
        }
        #endif
        done(.failure(NSError(domain: "AppleTranscriber", code: 1)))
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func run(_ audio: URL, language: String) async throws -> [Segment] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw NSError(domain: "AppleTranscriber", code: 2)
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        // La langue est téléchargée par iOS la première fois (une seule fois).
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let file = try AVAudioFile(forReading: audio)
        async let collected: [Segment] = try transcriber.results.reduce(into: [Segment]()) { list, result in
            guard result.isFinal else { return }
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let start = result.range.start.seconds
            let end = start + result.range.duration.seconds
            list.append(Segment(start: start.isFinite ? start : 0, end: end.isFinite ? end : start + 2, text: text))
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collected
    }
    #endif
}
