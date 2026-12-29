import Foundation

/// « Où en étais-je ? » : un rappel de 30 secondes au plus, fait de courts passages déjà vus.
/// Les passages viennent des sous-titres et des chapitres qui existent déjà, et finissent toujours avant l'endroit
/// de l'arrêt : rien de la suite n'est montré. Même calcul que recall.py et Recall.kt (essais : tests/fixtures/recall.txt).
enum Recall {
    struct Clip: Equatable {
        let start: Double
        let end: Double
    }

    struct Line {
        let start: Double
        let end: Double
        /// Lettres dites pendant la réplique.
        let letters: Int
    }

    /// Proposé après trois jours d'arrêt.
    static let after: Double = 3 * 86_400
    static let clip = 6.0
    private static let windows = [0.0, 0.35, 0.60, 0.80, 0.93, 1.0]

    /// Date inconnue : rien n'est proposé.
    static func due(lastSeen: Double?, now: Double) -> Bool {
        guard let lastSeen, lastSeen > 0 else { return false }
        return now - lastSeen >= after
    }

    /// Lettres dites : ni les sons ([rires], (musique)), ni les chansons.
    static func spoken(_ text: String) -> Int {
        if text.contains("♪") || text.contains("♫") { return 0 }
        var count = 0, depth = 0
        for char in text.unicodeScalars {
            if char == "[" || char == "(" {
                depth += 1
            } else if char == "]" || char == ")" {
                depth = max(0, depth - 1)
            } else if depth == 0, char.properties.isAlphabetic {
                count += 1
            }
        }
        return count
    }

    /// `lines` et `chapters` (débuts) sont triés.
    static func plan(stop: Double, lines: [Line], chapters: [Double]) -> [Clip] {
        guard stop >= 120 else { return [] }
        var clips: [Clip] = []
        for k in 0..<(windows.count - 1) {
            let low = stop * windows[k], high = stop * windows[k + 1]
            var best: Double?
            var bestScore = 0
            for i in lines.indices {
                if lines[i].start < low { continue }
                let start = max(low, lines[i].start - 0.3)
                if start + clip > high { break }
                var score = 0
                var j = i
                while j < lines.count, lines[j].end <= start + clip {
                    score += lines[j].letters
                    j += 1
                }
                if score > 0, chapters.contains(where: { start - $0 + 0.5 >= 0 && start - $0 + 0.5 <= 25 }) {
                    score += 20                      // le début d'une scène situe mieux l'histoire
                }
                if score > bestScore {
                    best = start
                    bestScore = score
                }
            }
            if best == nil {                         // personne ne parle : le début d'une scène
                best = chapters.first { $0 > 0 && $0 >= low && $0 + 1 + clip <= high }.map { $0 + 1 }
            }
            if let best { clips.append(Clip(start: best, end: best + clip)) }
        }
        return clips.count >= 2 ? clips : []
    }
}
