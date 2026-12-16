import SwiftUI
import UIKit

/// Pochettes trouvées en ligne pour les morceaux qui n'en ont pas (catalogue public d'iTunes,
/// sans compte). Seuls le titre et l'artiste sont envoyés. La pochette trouvée est gardée sur
/// le téléphone comme une pochette choisie à la main ; on peut la retirer ou la changer.
enum OnlineArtwork {
    /// Envoyée quand une pochette a été trouvée (objet : chemin du morceau).
    static let found = Notification.Name("CinevoOnlineArtworkFound")
    private static var tried: Set<String> = []
    private static var waits: [String: Int] = [:]

    static var enabled: Bool { UserDefaults.standard.object(forKey: "onlineArtwork") as? Bool ?? true }

    /// Cherche la pochette d'un morceau s'il n'en a aucune (fichier ou choisie).
    static func fetchIfNeeded(_ track: Track) {
        let library = MediaLibrary.shared
        // On attend que les balises du fichier soient lues : une pochette intégrée passe toujours avant.
        guard enabled, track.isAudio, !tried.contains(track.path), !library.hasCustomCover(track),
              let meta = library.metas[track.path], !meta.hasArtwork,
              (track.thumbnail ?? "").isEmpty else {
            if enabled, track.isAudio, library.metas[track.path] == nil, waits[track.path, default: 0] < 3 {
                // Balises pas encore lues : on réessaie un peu plus tard (trois fois au plus).
                waits[track.path, default: 0] += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { fetchIfNeeded(track) }
            }
            return
        }
        tried.insert(track.path)
        let (artist, title) = MediaLibrary.splitArtistTitle(library.title(track), artist: library.knownArtist(track))
        let term = [artist, title].compactMap { $0 }.joined(separator: " ")
        guard term.count >= 3,
              let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?media=music&entity=song&limit=1&term=\(encoded)") else { return }
        Task.detached(priority: .utility) {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let first = (json["results"] as? [[String: Any]])?.first,
                  let small = first["artworkUrl100"] as? String,
                  let big = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")),
                  let (imageData, _) = try? await URLSession.shared.data(from: big),
                  let image = UIImage(data: imageData) else { return }
            await MainActor.run {
                guard !library.hasCustomCover(track) else { return }
                library.setCustomCover(image, for: track)
                NotificationCenter.default.post(name: OnlineArtwork.found, object: track.path)
            }
        }
    }
}

extension MediaLibrary {
    /// « Fally Ipupa - Centième-Dossier » → artiste « Fally Ipupa », titre « Centième-Dossier ».
    /// L'artiste connu (balises du fichier) passe toujours avant.
    static func splitArtistTitle(_ raw: String, artist known: String?) -> (artist: String?, title: String) {
        if let known, !known.isEmpty { return (known, raw) }
        for separator in [" - ", " – ", " — "] {
            if let range = raw.range(of: separator) {
                let left = raw[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = raw[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !left.isEmpty, !right.isEmpty, left.count <= 60 { return (left, right) }
            }
        }
        return (nil, raw)
    }
}
