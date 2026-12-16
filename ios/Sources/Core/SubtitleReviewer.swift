import Foundation

/// « Relecture IA » des sous-titres générés : un modèle de langue relit le texte comme un
/// sous-titreur professionnel (mots mal entendus, orthographe, accords, ponctuation, noms
/// propres) SANS toucher au minutage ni au nombre de sous-titres. Utilise la clé OpenAI du
/// doublage ; seul le texte des sous-titres est envoyé. En cas de doute ou d'erreur,
/// le texte d'origine est gardé.
enum SubtitleReviewer {
    static var enabled: Bool {
        UserDefaults.standard.bool(forKey: "subtitleReview") && CloudVoice.apiKey != nil
    }

    /// Relit un fichier .srt sur place. À appeler hors du fil principal (attend les réponses).
    static func review(_ srt: URL, language: String, title: String) {
        guard let key = CloudVoice.apiKey, let raw = try? String(contentsOf: srt, encoding: .utf8) else { return }
        var blocks = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
            .filter { $0.count >= 3 }
        guard !blocks.isEmpty else { return }
        let french = language.hasPrefix("fr")
        var previous: [String] = []
        var index = 0
        while index < blocks.count {
            let end = min(blocks.count, index + 60)
            let texts = blocks[index..<end].map { $0[2...].joined(separator: " ") }
            if let fixed = correct(texts, context: previous, language: language, title: title, key: key),
               fixed.count == texts.count {
                for (offset, text) in fixed.enumerated() {
                    let original = texts[offset]
                    // Garde-fou : une réécriture trop différente est refusée (sens changé).
                    guard !text.isEmpty, Double(text.count) < Double(original.count) * 1.6 + 12 else { continue }
                    let wrapped = SubtitleStyle.wrap(SubtitleStyle.typography(text, french: french))
                    var block = blocks[index + offset]
                    block.replaceSubrange(2..., with: wrapped.components(separatedBy: "\n"))
                    blocks[index + offset] = block
                }
                previous = Array(fixed.suffix(6))
            } else {
                previous = Array(texts.suffix(6))
            }
            index = end
        }
        let output = blocks.enumerated().map { number, block -> String in
            var lines = block
            lines[0] = "\(number + 1)"
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
        try? output.write(to: srt, atomically: true, encoding: .utf8)
    }

    private static func correct(_ lines: [String], context: [String], language: String, title: String, key: String) -> [String]? {
        let instructions = """
        You are a professional subtitle editor. The lines below come from automatic speech recognition \
        of a video (language: \(language), title: "\(title)"). Fix misheard words, spelling, grammar, \
        agreement, punctuation and capitalisation, and proper names, so each line reads like professional \
        subtitles. Keep the same language, meaning and register; never translate, summarise, merge or split \
        lines, never add content. Keep sound tags in brackets and leading dashes as they are. \
        Return JSON: {"lines": [...]} with exactly \(lines.count) strings, in the same order.
        """
        var payload: [String: Any] = ["lines": lines]
        if !context.isEmpty { payload["previous_lines_for_context_only"] = context }
        guard let input = try? JSONSerialization.data(withJSONObject: payload),
              let inputText = String(data: input, encoding: .utf8) else { return nil }
        let body: [String: Any] = [
            "model": "gpt-4o-mini",
            "temperature": 0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": inputText],
            ],
        ]
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let semaphore = DispatchSemaphore(value: 0)
        var result: [String]?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { semaphore.signal() }
            guard let data, ((response as? HTTPURLResponse)?.statusCode ?? 0) == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let content = ((json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String,
                  let inner = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any],
                  let fixed = inner["lines"] as? [String] else { return }
            result = fixed.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }.resume()
        _ = semaphore.wait(timeout: .now() + 130)
        return result
    }
}
