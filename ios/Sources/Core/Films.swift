import SwiftUI

/// Films : les longues vidéos qui ne sont pas des épisodes de série, rangées à part,
/// avec « Reprendre », « À voir » et « Vus ». On peut aussi ranger ou retirer un film à la main.
final class FilmStore: ObservableObject {
    static let shared = FilmStore()

    /// Durée à partir de laquelle une vidéo est considérée comme un film (40 min).
    static let minimumLength: Double = 40 * 60

    @Published private(set) var added: Set<String>
    @Published private(set) var removed: Set<String>

    private init() {
        added = Set(UserDefaults.standard.stringArray(forKey: "filmsAdded") ?? [])
        removed = Set(UserDefaults.standard.stringArray(forKey: "filmsRemoved") ?? [])
    }

    /// Les films parmi les vidéos (hors épisodes de séries).
    func films(from videos: [Track]) -> [Track] {
        let library = MediaLibrary.shared
        let episodes = Set(SeriesStore.shared.groups(from: videos).flatMap { $0.episodes.map { $0.track.path } })
        return videos.filter { track in
            guard !episodes.contains(track.path), !removed.contains(track.path) else { return false }
            if added.contains(track.path) { return true }
            return (library.duration(track) ?? 0) >= FilmStore.minimumLength
        }
    }

    /// Vidéos « simples » : ni épisodes, ni films.
    func plainVideos(from videos: [Track]) -> [Track] {
        let episodes = Set(SeriesStore.shared.groups(from: videos).flatMap { $0.episodes.map { $0.track.path } })
        let films = Set(films(from: videos).map { $0.path })
        return videos.filter { !episodes.contains($0.path) && !films.contains($0.path) }
    }

    func isFilm(_ track: Track) -> Bool {
        if removed.contains(track.path) { return false }
        if added.contains(track.path) { return true }
        return (MediaLibrary.shared.duration(track) ?? 0) >= FilmStore.minimumLength
    }

    func setFilm(_ track: Track, _ value: Bool) {
        if value {
            added.insert(track.path)
            removed.remove(track.path)
        } else {
            added.remove(track.path)
            removed.insert(track.path)
        }
        UserDefaults.standard.set(Array(added), forKey: "filmsAdded")
        UserDefaults.standard.set(Array(removed), forKey: "filmsRemoved")
    }
}

/// Bibliothèque › Films.
struct FilmsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = FilmStore.shared
    @ObservedObject private var series = SeriesStore.shared
    @ObservedObject private var library = MediaLibrary.shared
    @State private var query = ""
    @State private var picking: Track?
    @State private var deleting: Track?

    private func progress(_ track: Track) -> Double? {
        guard let position = VideoPlayerModel.savedPosition(forPath: track.path),
              let total = library.duration(track), total > 0 else { return nil }
        return min(1, position / total)
    }

    var body: some View {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = store.films(from: model.videos)
            .filter { text.isEmpty || library.title($0).lowercased().contains(text) }
            .sorted { $0.addedDate > $1.addedDate }
        let watching = all.filter { !series.isWatched($0) && (progress($0) ?? 0) > 0.02 }
        let toWatch = all.filter { !series.isWatched($0) && (progress($0) ?? 0) <= 0.02 }
        let seen = all.filter { series.isWatched($0) }
        ScrollView {
            if all.isEmpty {
                EmptyState(icon: "theatermasks.fill", title: query.isEmpty ? L("Aucun film") : L("Aucun résultat"),
                           subtitle: query.isEmpty ? L("Les vidéos de plus de 40 minutes qui ne sont pas des épisodes arrivent ici. Tu peux aussi ranger une vidéo dans Films depuis son menu.") : "")
                    .padding(.top, 40)
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    shelf(L("Reprendre"), watching)
                    shelf(L("À voir"), toWatch)
                    shelf(L("Vus"), seen)
                }
                .padding(.vertical, 16)
            }
        }
        .searchable(text: $query, prompt: L("Rechercher un film"))
        .navigationTitle(L("Films"))
        .trackSheets(picking: $picking, deleting: $deleting)
    }

    @ViewBuilder
    private func shelf(_ title: String, _ items: [Track]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(title) · \(items.count)")
                    .font(.ui(size: 19, weight: .bold))
                    .padding(.horizontal, 16)
                LazyVStack(spacing: 12) {
                    ForEach(items) { track in
                        FilmRow(track: track, progress: progress(track), watched: series.isWatched(track)) {
                            model.play([track], start: 0)
                        }
                        .contextMenu {
                            Button {
                                if series.isWatched(track) { series.unmarkWatched(track.path) } else { series.markWatched(track.path) }
                            } label: {
                                Label(series.isWatched(track) ? L("Marquer comme non vu") : L("Marquer comme vu"),
                                      systemImage: series.isWatched(track) ? "eye.slash" : "checkmark.circle")
                            }
                            Button {
                                store.setFilm(track, false)
                            } label: {
                                Label(L("Retirer des films"), systemImage: "minus.circle")
                            }
                            TrackActions(track: track, picking: $picking, deleting: $deleting)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// Une ligne de film : grande image, titre, durée, avancement.
struct FilmRow: View {
    @ObservedObject private var library = MediaLibrary.shared
    let track: Track
    let progress: Double?
    let watched: Bool
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(spacing: 12) {
                VideoTile(track: track, width: 150, progress: progress)
                    .frame(width: 150)
                VStack(alignment: .leading, spacing: 6) {
                    Text(library.title(track))
                        .font(.ui(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let total = library.duration(track) {
                        if let progress, progress > 0.02, !watched {
                            Text(L("Reste {t}", ["t": Fmt.duration(total * (1 - progress))]))
                                .font(.ui(size: 12, weight: .semibold))
                                .foregroundColor(.brand)
                        } else {
                            Text(Fmt.duration(total))
                                .font(.ui(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    if watched {
                        Label(L("Vu"), systemImage: "checkmark.circle.fill")
                            .font(.ui(size: 12, weight: .semibold))
                            .foregroundColor(.green)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill")
                    .font(.ui(size: 30))
                    .foregroundColor(.brand)
            }
        }
        .buttonStyle(.plain)
    }
}
