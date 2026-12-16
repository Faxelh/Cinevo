import Foundation

/// Une question du quiz vidéo : une réplique, et quatre (ou trois) réponses possibles.
struct VideoQuizQuestion: Identifiable {
    enum Kind { case blank, next, moment }
    let id = UUID()
    let kind: Kind
    let context: String
    let options: [String]
    let answer: Int
    /// Moment de la réplique dans la vidéo (pour la revoir après la réponse).
    let time: Double
}

/// Quiz construit à partir des sous-titres de la vidéo : compléter une réplique,
/// trouver la réplique suivante, ou situer une réplique dans la vidéo.
enum VideoQuiz {
    /// Mots trop courants pour faire une bonne question.
    private static let common: Set<String> = [
        "avec", "dans", "pour", "mais", "plus", "tout", "tous", "toute", "cette", "comme", "être", "avoir", "fait",
        "faire", "bien", "très", "elle", "elles", "nous", "vous", "leur", "leurs", "sont", "était", "suis", "quoi",
        "alors", "aussi", "encore", "rien", "juste", "parce", "quand", "même", "veux", "peux", "dois", "allez",
        "that", "this", "with", "have", "what", "your", "from", "they", "there", "were", "been", "just", "about",
        "would", "could", "should", "know", "like", "want", "going", "gonna", "right", "think", "yeah", "come",
        "porque", "para", "pero", "esta", "este", "como", "nicht", "eine", "dass", "sich", "auch", "noch",
    ]

    static func clean(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\n", with: " ")
        s = s.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|<[^>]*>|\{[^}]*\}|♪"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^\s*-\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+-\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 4 }
    }

    private static func short(_ text: String) -> String {
        text.count > 90 ? String(text.prefix(88)) + "…" : text
    }

    /// `count` questions au plus ; vide si la vidéo n'a pas assez de répliques.
    static func make(from cues: [SubtitleCue], count: Int = 10) -> [VideoQuizQuestion] {
        let lines: [(text: String, start: Double)] = cues.compactMap { cue in
            let text = clean(cue.text)
            return text.split(separator: " ").count >= 4 ? (text, cue.start) : nil
        }
        guard lines.count >= 12 else { return [] }
        let total = max(lines.last?.start ?? 1, 1)
        // Réserve de mots pour les mauvaises réponses.
        var pool: [String: Int] = [:]
        for line in lines { for word in words(line.text) { pool[word.lowercased(), default: 0] += 1 } }
        let poolWords = Array(pool.keys)

        var questions: [VideoQuizQuestion] = []
        var used = Set<Int>()
        let order = Array(lines.indices).shuffled()
        var cursor = 0
        func nextIndex(_ ok: (Int) -> Bool) -> Int? {
            while cursor < order.count {
                let i = order[cursor]
                cursor += 1
                if !used.contains(i), ok(i) { used.insert(i); return i }
            }
            return nil
        }

        let kinds: [VideoQuizQuestion.Kind] = (0..<count).map { n in n % 5 == 4 ? .moment : (n % 3 == 2 ? .next : .blank) }
        for kind in kinds {
            switch kind {
            case .blank:
                guard let i = nextIndex({ index in
                    words(lines[index].text).contains { !common.contains($0.lowercased()) }
                }) else { continue }
                let line = lines[i]
                let candidates = words(line.text).filter { !common.contains($0.lowercased()) }
                // Le mot le plus rare de la réplique : la question est plus intéressante.
                guard let word = candidates.min(by: { (pool[$0.lowercased()] ?? 0, -$0.count) < (pool[$1.lowercased()] ?? 0, -$1.count) })
                else { continue }
                let lower = word.lowercased()
                var wrong = poolWords.filter { $0 != lower && abs($0.count - word.count) <= 3 && !common.contains($0) }.shuffled()
                if wrong.count < 3 { wrong = poolWords.filter { $0 != lower }.shuffled() }
                guard wrong.count >= 3 else { continue }
                let capital = word.first?.isUppercase == true
                func style(_ w: String) -> String { capital ? w.prefix(1).uppercased() + w.dropFirst() : w }
                var options = wrong.prefix(3).map(style) + [word]
                options.shuffle()
                guard let range = line.text.range(of: word) else { continue }
                let blanked = line.text.replacingCharacters(in: range, with: "_____")
                questions.append(VideoQuizQuestion(kind: .blank, context: short(blanked), options: options,
                                                   answer: options.firstIndex(of: word) ?? 0, time: line.start))
            case .next:
                guard let i = nextIndex({ $0 + 1 < lines.count }) else { continue }
                let right = short(lines[i + 1].text)
                let wrong = lines.indices.filter { abs($0 - i) > 2 }.shuffled().prefix(3).map { short(lines[$0].text) }
                guard wrong.count == 3 else { continue }
                var options = wrong + [right]
                options.shuffle()
                questions.append(VideoQuizQuestion(kind: .next, context: short(lines[i].text), options: options,
                                                   answer: options.firstIndex(of: right) ?? 0, time: lines[i].start))
            case .moment:
                guard let i = nextIndex({ _ in true }) else { continue }
                let part = min(2, Int(lines[i].start / total * 3))
                questions.append(VideoQuizQuestion(kind: .moment, context: short(lines[i].text),
                                                   options: [L("Au début"), L("Au milieu"), L("Vers la fin")],
                                                   answer: part, time: lines[i].start))
            }
        }
        return questions
    }
}
