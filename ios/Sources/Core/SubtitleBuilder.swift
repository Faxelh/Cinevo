import Foundation

/// Une réplique affichée (secondes).
struct SubtitleCue: Equatable {
    let start: Double
    let end: Double
    let text: String
}

/// Un mot entendu, à sa place exacte dans la vidéo (secondes).
struct SpokenWord: Codable, Equatable {
    var start: Double
    var end: Double
    var text: String
}

/// Des mots entendus aux répliques affichées. Même calcul que SubtitleBuilder.kt (essais communs : tests/fixtures/builder.txt).
/// Une réplique commence toujours quand sa voix commence : dans un dialogue rapide, elle raccourcit, elle ne prend pas de retard.
enum SubtitleBuilder {
    static let longest = 84
    private static let endings: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    private static let closing: Set<Character> = ["»", "\"", "”", "’", "'", ")", "]"]
    private static let titles: Set<String> = ["m.", "mr.", "mrs.", "ms.", "mme.", "mlle.", "dr.", "st.", "ste.", "sr.", "sra.", "prof.", "hr.", "fr.", "vs.", "no."]
    /// Hésitations de chaque langue. « um » veut dire « autour » en allemand et « un » en portugais : jamais de liste commune.
    private static let fillers: [String: Set<String>] = ["fr": ["euh", "heu", "hum", "hmm"], "en": ["uh", "um", "uhm", "hmm"], "es": ["eh", "mmm"], "de": ["äh", "ähm", "hmm"], "ru": ["эм", "ммм"]]
    private static let attached: Set<String> = [
        "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses",
        "ce", "cet", "cette", "je", "tu", "il", "elle", "on", "nous", "vous", "ils", "elles", "ne", "se", "the", "a", "an", "of", "to", "and", "i", "you", "he", "she", "we",
        "they", "el", "los", "las", "y", "der", "die", "das", "und", "ein", "eine", "ich", "du", "er", "sie", "wir",
    ]
    /// Débuts de phrase qui sont à coup sûr des questions (« comment » ou « quand » ne le sont pas toujours).
    private static let questions: [String: [String]] = [
        "fr": ["est-ce que", "est-ce qu'", "est ce que", "qu'est-ce", "pourquoi", "où est", "où sont", "qui est-ce"],
        "en": ["why", "are you", "do you", "did you", "can you", "will you", "is it", "is he", "is she", "what's", "what is", "what are", "where is", "where are", "who is", "who are", "how are"],
        "es": ["por qué", "qué", "dónde", "cuándo", "quién", "cuál", "cómo"],
        "de": ["warum", "bist du", "hast du", "kannst du", "wo ist", "wer ist", "was ist"],
        "it": ["dov'è", "chi è", "cos'è"], "pt": ["por que", "onde está", "quem é"], "ru": ["почему", "зачем"],
    ]

    static func code(_ language: String) -> String { String(language.prefix(2)).lowercased() }

    /// Langues écrites sans espaces entre les mots.
    static func compact(_ language: String) -> Bool { ["zh", "ja", "th"].contains(code(language)) }

    private static func simple(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?…;:"))
    }

    /// Le mot termine-t-il une phrase ? « M. Dupont », « J. » et « 3.5 » ne la terminent pas.
    static func endsSentence(_ word: String) -> Bool {
        var text = Substring(word)
        while let last = text.last, closing.contains(last) { text.removeLast() }
        guard let last = text.last, endings.contains(last) else { return false }
        if last != "." { return true }
        let lower = text.lowercased()
        if titles.contains(lower) { return false }
        return !(text.count == 2 && text.first?.isLetter == true)
    }

    /// Texte dont les morceaux ont chacun leur minutage (`nil` : celui du morceau d'avant) → mots minutés.
    static func words(_ pieces: [(text: String, start: Double, end: Double)], language: String) -> [SpokenWord] {
        let single = compact(language)
        var out: [SpokenWord] = []
        var word = "", from = 0.0, to = 0.0
        func flush() {
            guard !word.isEmpty else { return }
            // Une ponctuation seule (« Quoi ? ») rejoint le mot d'avant.
            if let previous = out.last, word.allSatisfy({ ".,;:!?…»。，！？、".contains($0) }) {
                out[out.count - 1] = SpokenWord(start: previous.start, end: previous.end, text: previous.text + word)
            } else {
                out.append(SpokenWord(start: from, end: max(to, from + 0.05), text: word))
            }
            word = ""
        }
        for piece in pieces {
            let letters = Array(piece.text)
            for (index, letter) in letters.enumerated() {
                let a = piece.start + (piece.end - piece.start) * Double(index) / Double(letters.count)
                let b = piece.start + (piece.end - piece.start) * Double(index + 1) / Double(letters.count)
                if letter.isWhitespace { flush(); continue }
                if single { flush() }
                if word.isEmpty { from = a }
                word.append(letter)
                to = b
            }
        }
        flush()
        return out
    }

    /// Phrase dont on ne connaît que le début et la fin.
    static func words(of text: String, from start: Double, to end: Double, language: String) -> [SpokenWord] {
        end > start ? words([(text, start, end)], language: language) : []
    }

    static func build(_ heard: [SpokenWord], language: String) -> [SubtitleCue] {
        let key = code(language), glue = compact(language) ? "" : " "
        let limit = compact(language) ? 26 : longest
        let words = punctuated(cleaned(heard, key), key, compact(language))
        var groups: [[SpokenWord]] = []
        var current: [SpokenWord] = []
        func length(_ list: [SpokenWord]) -> Int { list.reduce(0) { $0 + $1.text.count } + max(0, list.count - 1) * glue.count }
        for word in words {
            if let first = current.first, let last = current.last {
                let gap = word.start - last.end, size = length(current)
                if endsSentence(last.text) || gap > 0.7 || (",;:".contains(last.text.last ?? " ") && size > 50) {
                    groups.append(current)
                    current = []
                } else if size + glue.count + word.text.count > limit || word.end - first.start > 6 {
                    // Trop long : on coupe au meilleur endroit déjà passé, pas forcément ici.
                    let cut = bestCut(current + [word])
                    groups.append(Array(current[..<cut]))
                    current = Array(current[cut...])
                }
            }
            current.append(word)
        }
        if !current.isEmpty { groups.append(current) }

        // Un mot seul qui clignote est illisible : il rejoint la réplique d'à côté si la voix ne s'est pas arrêtée.
        var joined: [[SpokenWord]] = []
        for group in groups {
            if let previous = joined.last, let first = group.first, let last = group.last, let head = previous.first, let tail = previous.last,
               min(length(group), length(previous)) < 16, first.start - tail.end < 0.5,
               length(previous) + glue.count + length(group) <= limit, last.end - head.start <= 6.5 {
                joined[joined.count - 1] = previous + group
            } else {
                joined.append(group)
            }
        }
        let speed = compact(language) ? 8.0 : 17.0
        return joined.enumerated().map { index, group in
            let text = group.map(\.text).joined(separator: glue), start = group[0].start
            let readable = min(7, max(1.2, 0.5 + Double(text.count) / speed))
            var end = max(group[group.count - 1].end, start + readable)
            if index + 1 < joined.count { end = min(end, joined[index + 1][0].start - 0.04) }
            return SubtitleCue(start: start, end: max(end, start + 0.1), text: text)
        }
    }

    /// Place de la coupure (1 au moins) : une virgule ou une respiration, jamais après un petit mot qui annonce la suite.
    private static func bestCut(_ words: [SpokenWord]) -> Int {
        let total = Double(words.reduce(0) { $0 + $1.text.count + 1 })
        var best = words.count - 1, score = -Double.infinity, left = 0.0
        for cut in 1..<words.count {
            let before = words[cut - 1]
            left += Double(before.text.count + 1)
            var value = left / total * 14 + min(0.6, max(0, words[cut].start - before.end)) * 30
            if left / total < 0.35 { value -= 25 }
            if let end = before.text.last, ",;:".contains(end) { value += 14 }
            if attached.contains(simple(before.text)) { value -= 12 }
            if value > score { score = value; best = cut }
        }
        return best
    }

    private static func cleaned(_ heard: [SpokenWord], _ key: String) -> [SpokenWord] {
        let hesitations = fillers[key] ?? []
        var out: [SpokenWord] = []
        for word in heard.sorted(by: { $0.start < $1.start }) {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines), plain = simple(text)
            if text.isEmpty || hesitations.contains(plain) { continue }
            // Le même mot entendu deux fois au même instant (jointure) ; « non, non, non » reste entier.
            if let last = out.last, word.start - last.start < 0.12, simple(last.text) == plain { continue }
            out.append(SpokenWord(start: word.start, end: max(word.end, word.start + 0.05), text: text))
        }
        return out
    }

    private static func punctuated(_ words: [SpokenWord], _ key: String, _ compact: Bool) -> [SpokenWord] {
        if compact { return words }
        var out = words
        let marked = words.filter { ".!?,…".contains($0.text.last ?? " ") }.count
        // Le moteur ne ponctue pas (ou presque) : on s'appuie sur les silences.
        if marked * 25 < words.count {
            var opening = 0
            for index in out.indices {
                let gap = index + 1 < out.count ? out[index + 1].start - out[index].end : .infinity
                if ".!?,…;:".contains(out[index].text.last ?? " ") {
                    if endsSentence(out[index].text) { opening = index + 1 }
                } else if gap > 0.7 {
                    let sentence = out[opening...index].map { $0.text.lowercased().replacingOccurrences(of: "’", with: "'") }.joined(separator: " ")
                    let asks = (questions[key] ?? []).contains { sentence == $0 || sentence.hasPrefix($0 + " ") || ($0.hasSuffix("'") && sentence.hasPrefix($0)) }
                    out[index].text += asks ? "?" : "."
                    if asks, key == "es", !out[opening].text.hasPrefix("¿") { out[opening].text = "¿" + out[opening].text }
                    opening = index + 1
                } else if gap > 0.4 {
                    out[index].text += ","
                }
            }
        }
        var fresh = true
        for index in out.indices {
            if key == "en", ["i", "i'm", "i'll", "i've", "i'd"].contains(simple(out[index].text)) { out[index].text = "I" + out[index].text.dropFirst() }
            if fresh {
                let text = out[index].text
                if let place = text.firstIndex(where: { $0.isLetter || $0.isNumber }), text[place].isLowercase {
                    out[index].text = String(text[..<place]) + text[place].uppercased() + String(text[text.index(after: place)...])
                }
            }
            fresh = endsSentence(out[index].text)
        }
        return out
    }

    /// Génériques que la transcription en ligne « imagine » sur la musique ou le silence.
    static func isPhantom(_ text: String, silence: Double) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let credits = ["amara.org", "sous-titrage st'", "sous-titres réalisés", "sous-titrage société radio-canada", "subtitles by the", "untertitel im auftrag",
                       "untertitelung des zdf", "untertitel der", "субтитры сделал", "субтитры создавал", "legendas pela comunidade", "sottotitoli creati dalla"]
        if credits.contains(where: lower.contains) { return true }
        return silence > 0.3 && ["merci d'avoir regardé", "thanks for watching", "thank you for watching", "gracias por ver", "abonnez-vous"].contains(where: lower.contains)
    }
}
