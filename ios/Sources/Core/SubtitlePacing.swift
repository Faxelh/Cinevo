import Foundation

/// Minutage confortable des sous-titres d'un fichier. Même calcul que pacing.py et SubtitlePacing.kt.
/// Une réplique n'apparaît jamais avant ni après sa voix : seuls sa fin, son texte et ses lignes changent.
enum SubtitlePacing {
    private static let line = 42
    private static let speed = 17.0
    private static let gap = 0.04
    private static let attached: Set<String> = [
        "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "mon", "ma", "mes", "ton", "ta",
        "tes", "son", "sa", "ses", "ce", "cet", "cette", "the", "a", "an", "of", "to", "and", "el", "los", "las", "y", "der", "die", "das", "und",
    ]

    private static func isDash(_ text: String) -> Bool {
        text.range(of: "^\\s*[-–—‐]\\s*\\S", options: .regularExpression) != nil
    }

    private static func typography(_ text: String, french: Bool) -> String {
        var out = text.replacingOccurrences(of: " +([,.])", with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: " +", with: " ", options: .regularExpression).replacingOccurrences(of: "'", with: "\u{2019}")
        if french {
            out = out.replacingOccurrences(of: "\\s*([;:?!]+)", with: "\u{202F}$1", options: .regularExpression)
            out = out.replacingOccurrences(of: "(\\d)\u{202F}:(\\d)", with: "$1:$2", options: .regularExpression)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func bestCut(_ words: [String], limit: Int) -> Int {
        guard words.count > 1 else { return 0 }
        // Longueurs calculées une fois : un long film a des milliers de répliques.
        let lengths = words.map(\.count)
        let total = lengths.reduce(0, +) + words.count - 1
        var best = 0
        var score = Int.max
        var left = -1
        for cut in 1..<words.count {
            left += lengths[cut - 1] + 1
            let right = total - left - 1
            if limit > 0 && (left > limit || right > limit) { continue }
            var value = abs(left - right)
            if let end = words[cut - 1].last {
                if ".!?…".contains(end) { value -= 16 } else if ",;:".contains(end) { value -= 12 }
            }
            if attached.contains(words[cut - 1].lowercased()) { value += 20 }
            if value < score { best = cut; score = value }
        }
        return best
    }

    private static func wrap(_ text: String) -> String {
        guard text.count > line else { return text }
        let words = text.components(separatedBy: " ")
        guard words.count > 1 else { return text }
        var cut = bestCut(words, limit: line)
        if cut == 0 { cut = bestCut(words, limit: 0) }
        return words[..<cut].joined(separator: " ") + "\n" + words[cut...].joined(separator: " ")
    }

    private static func split(_ start: Double, _ end: Double, _ text: String) -> [SubtitleCue] {
        let words = text.components(separatedBy: " ")
        if text.count <= line || end - start < 2.4 || words.count < 4 || bestCut(words, limit: line) > 0 {
            return [SubtitleCue(start: start, end: end, text: text)]
        }
        let cut = bestCut(words, limit: 0)
        let left = words[..<cut].joined(separator: " "), right = words[cut...].joined(separator: " ")
        let share = Double(left.count) / Double(left.count + right.count)
        let middle = min(max(start + (end - start) * share, start + 1), end - 1)
        return split(start, middle - gap, left) + split(middle, end, right)
    }

    static func comfort(_ cues: [SubtitleCue], french: Bool) -> [SubtitleCue] {
        var parts: [SubtitleCue] = []
        for cue in cues.sorted(by: { $0.start < $1.start }) {
            let lines = cue.text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if lines.isEmpty { continue }
            let end = max(cue.end, cue.start + 0.2)
            let pieces: [SubtitleCue]
            if lines.filter(isDash).count >= 2 {
                let clean = lines.map { typography($0, french: french) }.joined(separator: "\n")
                pieces = [SubtitleCue(start: cue.start, end: end, text: clean)]
            } else {
                pieces = split(cue.start, end, typography(lines.joined(separator: " "), french: french))
            }
            for piece in pieces {
                if let last = parts.last, last.text == piece.text, piece.start - last.end >= -0.05, piece.start - last.end <= 0.5 {
                    parts[parts.count - 1] = SubtitleCue(start: last.start, end: max(last.end, piece.end), text: last.text)
                } else {
                    parts.append(piece)
                }
            }
        }
        parts.sort { $0.start < $1.start }
        var out: [SubtitleCue] = []
        out.reserveCapacity(parts.count)
        for (index, part) in parts.enumerated() {
            let readable = min(7.0, max(1.2, 0.5 + Double(part.text.count) / speed))
            var wanted = max(part.end, part.start + readable)
            let following = parts[(index + 1)..<min(parts.count, index + 6)].first { $0.start > part.start + 0.05 }?.start
            if let following {
                if part.end > following + 0.25 { wanted = part.end } else if following - wanted < 0.25 { wanted = following - gap }
            }
            let text = part.text.contains("\n") ? part.text : wrap(part.text)
            out.append(SubtitleCue(start: part.start, end: max(wanted, part.start + 0.1), text: text))
        }
        return out
    }

    /// Mot dit à cet instant (place dans `text`, en caractères), estimé d'après la longueur des mots ; nil après la voix.
    static func spoken(_ cue: SubtitleCue, at: Double) -> Range<Int>? {
        guard at >= cue.start else { return nil }
        var words: [(range: Range<Int>, weight: Int)] = []
        var from = -1, count = 0
        var last: Character = " "
        func close(_ end: Int) {
            guard from >= 0 else { return }
            let pause = ".!?…".contains(last) ? 7 : ",;:".contains(last) ? 4 : 0
            words.append((from..<end, end - from + 1 + pause))
            from = -1
        }
        for letter in cue.text {
            if letter == " " || letter == "\n" { close(count) } else { if from < 0 { from = count }; last = letter }
            count += 1
        }
        close(count)
        guard !words.isEmpty else { return nil }
        let speech = min(cue.end - cue.start, 0.3 + Double(count) / 13)
        var left = (at - cue.start) / max(0.1, speech) * Double(words.reduce(0) { $0 + $1.weight })
        for word in words {
            left -= Double(word.weight)
            if left < 0 { return word.range }
        }
        return nil
    }
}
