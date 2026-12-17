import SwiftUI

/// « Trouver une réplique » : cherche une phrase dans les sous-titres de toutes les vidéos
/// de la bibliothèque, et ouvre la vidéo au moment où elle est dite.
final class PhraseIndex {
    static let shared = PhraseIndex()

    struct Hit: Identifiable {
        let id = UUID()
        let track: Track
        let time: Double
        let text: String
    }

    /// Sous-titres déjà lus (chemin du fichier + date de modification).
    private var cache: [String: (date: Date, cues: [(time: Double, plain: String, text: String)])] = [:]
    private let lock = NSLock()

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private func cues(for url: URL) -> [(time: Double, plain: String, text: String)] {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        lock.lock()
        if let cached = cache[url.path], cached.date == date {
            lock.unlock()
            return cached.cues
        }
        lock.unlock()
        let parsed = SubtitleParser.load(url).map { cue -> (time: Double, plain: String, text: String) in
            let text = SubtitleBurner.plain(cue.text).replacingOccurrences(of: "\n", with: " ")
            return (time: cue.start, plain: " " + PhraseIndex.fold(text) + " ", text: text)
        }
        lock.lock()
        cache[url.path] = (date, parsed)
        lock.unlock()
        return parsed
    }

    /// Recherche (hors du fil principal) ; 150 résultats au plus.
    func search(_ query: String, in tracks: [Track]) -> [Hit] {
        let needle = PhraseIndex.fold(query)
        guard needle.count >= 2 else { return [] }
        var hits: [Hit] = []
        for track in tracks where track.isVideo && track.exists {
            guard let file = SubtitleParser.siblings(of: track.fileURL).first else { continue }
            for cue in cues(for: file) where cue.plain.contains(needle) {
                hits.append(Hit(track: track, time: cue.time, text: cue.text))
                if hits.count >= 150 { return hits }
            }
        }
        return hits
    }
}

struct PhraseSearchView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [PhraseIndex.Hit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var generation = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "text.magnifyingglass").foregroundColor(.secondary)
                        TextField(L("Une phrase entendue dans un film…"), text: $query)
                            .submitLabel(.search)
                            .onSubmit(run)
                        if searching { ProgressView() }
                    }
                } footer: {
                    Text(L("La recherche se fait dans les sous-titres des vidéos (fichiers à côté des vidéos ou sous-titres IA)."))
                }
                if searched && hits.isEmpty && !searching {
                    Text(L("Aucune vidéo ne contient cette phrase."))
                        .foregroundColor(.secondary)
                }
                ForEach(hits) { hit in
                    Button {
                        VideoPlayerModel.pendingStart = (hit.track.path, hit.time)
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            model.play([hit.track], start: 0)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            TrackArtwork(track: hit.track, width: 72, height: 44, radius: 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("« \(hit.text) »")
                                    .font(.ui(size: 15, weight: .medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(3)
                                Text(MediaLibrary.shared.title(hit.track) + " · " + Fmt.clock(hit.time))
                                    .font(.ui(size: 12))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Trouver une réplique"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) { dismiss() }
                }
            }
            .onChange(of: query) { _ in
                // Recherche pendant la frappe, avec un court délai.
                generation += 1
                let mine = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    if mine == generation { run() }
                }
            }
        }
    }

    private func run() {
        let text = query
        let tracks = model.tracks
        guard PhraseIndex.fold(text).count >= 2 else {
            hits = []
            searched = false
            return
        }
        searching = true
        generation += 1
        let mine = generation
        DispatchQueue.global(qos: .userInitiated).async {
            let found = PhraseIndex.shared.search(text, in: tracks)
            DispatchQueue.main.async {
                guard mine == generation else { return }
                hits = found
                searching = false
                searched = true
            }
        }
    }
}
