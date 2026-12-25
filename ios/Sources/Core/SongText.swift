import Foundation

/// Titre et artiste lus dans la réponse de l'app Raccourcis. Sa forme varie selon la version d'iOS : titre seul,
/// titre puis artiste sur deux lignes, « Titre - Artiste », ou lien Apple Music ou Shazam.
struct SongText: Equatable {
    var title: String
    var artist: String
    /// Identifiant Apple Music, s'il y a un lien.
    var appleID: String?

    init?(_ raw: String) {
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let links = lines.filter { $0.lowercased().hasPrefix("http") }.compactMap { URLComponents(string: $0) }
        var words = lines.filter { !$0.lowercased().hasPrefix("http") }
        for link in links {
            let parts = link.path.split(separator: "/").map(String.init)
            if link.host?.hasSuffix("apple.com") == true {
                appleID = link.queryItems?.first { $0.name == "i" }?.value
                    ?? (parts.contains("song") ? parts.last { $0.allSatisfy(\.isNumber) } : nil)
            }
            // Sans texte, le titre se lit dans l'adresse : …/track/123456/le-titre.
            let after = parts.firstIndex { $0.allSatisfy(\.isNumber) }.map { parts[($0 + 1)...].first } ?? nil
            if words.isEmpty, let slug = after ?? parts.last(where: { $0.contains("-") }) ?? (appleID != nil ? "" : nil) {
                words = [(slug.removingPercentEncoding ?? slug).replacingOccurrences(of: "-", with: " ")]
            }
        }
        guard let first = words.first, !first.isEmpty || appleID != nil else { return nil }
        if words.count >= 2 {
            title = first
            artist = words[1]
            for prefix in ["by ", "de ", "par ", "von ", "от "] where artist.hasPrefix(prefix) {
                artist = String(artist.dropFirst(prefix.count))
                break
            }
        } else if let cut = [" — ", " – ", " - "].compactMap({ first.range(of: $0) }).first {
            title = String(first[..<cut.lowerBound])
            artist = String(first[cut.upperBound...])
        } else {
            title = first
            artist = ""
        }
    }

    /// Texte à chercher en ligne.
    var query: String { [title, artist].filter { !$0.isEmpty }.joined(separator: " ") }
}
