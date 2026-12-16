import Foundation

/// Transcription « studio » des sous-titres avec Whisper (OpenAI), en ligne.
/// Beaucoup plus précise que la reconnaissance de l'iPhone : ponctuation, mots rapides,
/// accents, voix sur fond de musique. Elle utilise la même clé OpenAI que les voix IA du
/// doublage ; le son de la vidéo (pas l'image) est envoyé au service.
enum WhisperSubtitles {
    struct Segment {
        let start: Double
        let end: Double
        let text: String
    }

    struct Failure: Error {
        let message: String
    }

    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: "subtitleWhisper") && CloudVoice.apiKey != nil
    }

    /// Transcrit un fichier son (16 kHz mono, moins de 25 Mo). `prompt` : fin du passage
    /// précédent et mots du titre, pour garder les noms propres et le fil des phrases.
    static func transcribe(_ audio: URL, language: String, prompt: String,
                           done: @escaping (Result<[Segment], Error>) -> Void) {
        guard let key = CloudVoice.apiKey else {
            done(.failure(Failure(message: L("Ajoutez votre clé dans les réglages du doublage."))))
            return
        }
        let boundary = "Cinevo-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", "whisper-1")
        field("response_format", "verbose_json")
        field("timestamp_granularities[]", "segment")
        field("temperature", "0")
        if language.count == 2 { field("language", language) }
        if !prompt.isEmpty { field("prompt", String(prompt.suffix(220))) }
        guard let audioData = try? Data(contentsOf: audio) else {
            done(.failure(Failure(message: L("Le son de la vidéo n'a pas pu être lu."))))
            return
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        attempt(request, body: body, retries: 1, done: done)
    }

    private static func attempt(_ request: URLRequest, body: Data, retries: Int,
                                done: @escaping (Result<[Segment], Error>) -> Void) {
        URLSession.shared.uploadTask(with: request, from: body) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Coupure réseau ou service surchargé : une nouvelle tentative avant d'abandonner.
            if (error != nil || code == 429 || code >= 500), retries > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                    attempt(request, body: body, retries: retries - 1, done: done)
                }
                return
            }
            guard let data, (200..<300).contains(code),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let message: String
                switch code {
                case 401: message = L("Clé refusée par le service. Vérifiez-la.")
                case 429: message = L("Quota du service atteint. Réessayez plus tard.")
                default: message = error?.localizedDescription ?? L("Le service de voix a répondu {code}.", ["code": "\(code)"])
                }
                done(.failure(Failure(message: message)))
                return
            }
            let segments = (json["segments"] as? [[String: Any]] ?? []).compactMap { item -> Segment? in
                guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                      let start = (item["start"] as? NSNumber)?.doubleValue,
                      let end = (item["end"] as? NSNumber)?.doubleValue else { return nil }
                // Passages où Whisper « imagine » du texte sur un silence : on les écarte.
                let silent = (item["no_speech_prob"] as? NSNumber)?.doubleValue ?? 0
                let unsure = (item["avg_logprob"] as? NSNumber)?.doubleValue ?? 0
                if silent > 0.6 && unsure < -1 { return nil }
                return Segment(start: start, end: max(end, start + 0.3), text: text)
            }
            done(.success(segments))
        }.resume()
    }
}
