import Foundation

/// Mains libres : quelques ordres, précédés d'un mot d'appel (« cinéma, pause ») pour ne pas obéir aux dialogues du film.
/// Même calcul que orders.py et VoiceOrders.kt (essais communs : tests/fixtures/orders.txt).
enum VoiceOrders {
    static let wake = ["fr": "cinéma", "en": "cinema", "es": "cine", "de": "kino", "ru": "кино"]
    static let words: [String: [(order: String, phrases: [String])]] = [
        "fr": [("pause", ["pause", "stop"]), ("play", ["lecture", "continue", "reprends"]), ("forward", ["avance"]), ("back", ["recule", "arrière"]), ("next", ["suivant", "suivante"]), ("louder", ["plus fort"]), ("quieter", ["moins fort"])],
        "en": [("pause", ["pause", "stop"]), ("play", ["play", "continue", "resume"]), ("forward", ["forward"]), ("back", ["back", "rewind"]), ("next", ["next"]), ("louder", ["louder"]), ("quieter", ["quieter"])],
        "es": [("pause", ["pausa", "para"]), ("play", ["sigue", "continúa"]), ("forward", ["avanza", "adelante"]), ("back", ["atrás", "retrocede"]), ("next", ["siguiente"]), ("louder", ["más alto"]), ("quieter", ["más bajo"])],
        "de": [("pause", ["pause", "stopp"]), ("play", ["weiter", "abspielen"]), ("forward", ["vor", "vorwärts"]), ("back", ["zurück"]), ("next", ["nächstes", "nächste"]), ("louder", ["lauter"]), ("quieter", ["leiser"])],
        "ru": [("pause", ["пауза", "стоп"]), ("play", ["продолжить", "играй"]), ("forward", ["вперёд"]), ("back", ["назад"]), ("next", ["следующее", "дальше"]), ("louder", ["громче"]), ("quieter", ["тише"])],
    ]

    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            $0.properties.canonicalCombiningClass == .notReordered
        }))
    }

    /// Le dernier ordre dit, et le rang de son mot d'appel : il évite d'obéir deux fois à la même phrase.
    static func parse(_ text: String, _ language: String) -> (order: String, rank: Int)? {
        guard let list = words[language], let call = wake[language].map(plain) else { return nil }
        let tokens = plain(text).split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
        var rank = 0
        var found: (order: String, rank: Int)?
        for (i, token) in tokens.enumerated() where token == call {
            rank += 1
            let after = tokens[(i + 1)..<max(i + 1, min(i + 3, tokens.count))].joined(separator: " ")
            for entry in list where entry.phrases.map(plain).contains(where: { after == $0 || after.hasPrefix($0 + " ") }) {
                found = (entry.order, rank)
            }
        }
        return found
    }

    /// Toutes les phrases à reconnaître.
    static func phrases(_ language: String) -> [String] {
        (words[language] ?? []).flatMap(\.phrases).map { (wake[language] ?? "") + " " + $0 }
    }
}
