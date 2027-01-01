import SwiftUI

private struct ConversionFolderGroup: Identifiable {
    let path: String
    let tracks: [Track]
    var id: String { path }
}

/// Rangées de l'accueil, triées une seule fois par changement de la bibliothèque.
private struct HomeShelves {
    let byPath: [String: Track]
    let added: [Track]
    let videos: [Track]
    let albums: [MusicGroup]
    let artists: [MusicGroup]
}

/// Onglet Accueil : écoutés récemment, ajoutés récemment, albums, vidéos,
/// playlists et artistes, comme la page d'accueil de Musique.
struct HomeView: View {
    private enum ToolSheet: Identifiable {
        case chooseVideo, convert(Track), compress, compressApp
        case watermark(Track), clip(Track), phrase, recognize, cleanup, wifi, customize
        var id: String {
            switch self {
            case .chooseVideo: return "choose-video"
            case .compress: return "compress"
            case .compressApp: return "compress-app"
            case .convert(let track): return "convert-\(track.id)"
            case .watermark(let track): return "watermark-\(track.id)"
            case .clip(let track): return "clip-\(track.id)"
            case .phrase: return "phrase"
            case .recognize: return "recognize"
            case .cleanup: return "cleanup"
            case .wifi: return "wifi"
            case .customize: return "customize"
            }
        }
    }

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: AudioPlayer
    @ObservedObject private var library = MediaLibrary.shared
    @State private var importing = false
    @State private var toolSheet: ToolSheet?
    @State private var conversionSearch = ""
    /// L'outil qui attend la vidéo choisie : conversion, filigrane ou extrait.
    @State private var toolForVideo = HomeShortcut.convert
    @State private var shelvesMemo = Memo<String, HomeShelves>()
    @State private var cachedConversionGroups: [ConversionFolderGroup] = []
    @State private var cachedConversionVideos: [Track] = []
    @State private var conversionSearchIndex: [String: String] = [:]
    @AppStorage("faxelProfileName") private var profileName = ""
    @AppStorage("homeTitleSize") private var titleSize = 30.0
    @AppStorage("homeShortcuts") private var shortcutsRaw = HomeShortcut.defaultRaw
    @AppStorage("homeCompressCard") private var compressCard = true
    @AppStorage("homeSpaceCard") private var spaceCard = true

    private var greeting: String {
        if let season = Season.current { return season.hello + "," }
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 5 || hour >= 18 { return L("Bonsoir,") }
        if hour >= 12 { return L("Bon après-midi,") }
        return L("Bonjour,")
    }

    /// Gardé tant que la langue ne change pas (l'accueil se redessine souvent).
    private static var headingFormatter: (String, DateFormatter)?

    private var dateHeading: String {
        let locale = Lang.locale
        let formatter: DateFormatter
        if let cached = Self.headingFormatter, cached.0 == locale.identifier {
            formatter = cached.1
        } else {
            formatter = DateFormatter()
            formatter.locale = locale
            formatter.dateFormat = "EEEE d MMMM"
            Self.headingFormatter = (locale.identifier, formatter)
        }
        return formatter.string(from: Date()).uppercased(with: locale)
    }

    private var conversionVideos: [Track] {
        let query = conversionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return cachedConversionVideos }
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Lang.locale)
        return cachedConversionVideos.filter { conversionSearchIndex[$0.id]?.contains(foldedQuery) == true }
    }

    private var conversionVideoGroups: [ConversionFolderGroup] {
        let query = conversionSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return cachedConversionGroups }
        let foldedQuery = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Lang.locale)
        return cachedConversionGroups.compactMap { group in
            let tracks = group.tracks.filter { conversionSearchIndex[$0.id]?.contains(foldedQuery) == true }
            return tracks.isEmpty ? nil : ConversionFolderGroup(path: group.path, tracks: tracks)
        }
    }

    private func rebuildConversionIndex() {
        let videos = model.videos
        let grouped = Dictionary(grouping: videos) { $0.fileURL.deletingLastPathComponent().path }
        let groups = grouped.keys.sorted().map { path in
            let tracks = (grouped[path] ?? []).sorted {
                $0.fileURL.lastPathComponent.localizedStandardCompare($1.fileURL.lastPathComponent) == .orderedAscending
            }
            return ConversionFolderGroup(path: path, tracks: tracks)
        }
        cachedConversionGroups = groups
        cachedConversionVideos = groups.flatMap(\.tracks)
        conversionSearchIndex = Dictionary(cachedConversionVideos.map { track in
            let searchable = "\(track.title) \(track.fileURL.lastPathComponent) \(track.fileURL.deletingLastPathComponent().path)"
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Lang.locale)
            return (track.id, searchable)
        }, uniquingKeysWith: { _, newest in newest })
    }

    /// Le nom choisi par la personne, sans espaces superflus (vide : on salue sans nom).
    private var displayName: String {
        profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var welcomeHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(dateHeading)
                    .font(.ui(size: 17, weight: .bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(displayName.isEmpty ? greeting.trimmingCharacters(in: CharacterSet(charactersIn: ", ")) : greeting)
                        .font(.system(size: CGFloat(titleSize) * (displayName.isEmpty ? 1 : 0.62), weight: displayName.isEmpty ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(displayName.isEmpty ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if !displayName.isEmpty {
                        Text(displayName)
                            .font(.system(size: CGFloat(titleSize), weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.55)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            Button { model.showSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.ui(size: 23, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 64, height: 64)
                    .background(Color(.secondarySystemBackground), in: Circle())
            }
            .buttonStyle(.plain)
            Button {
                SettingsNavigator.shared.come(from: .home, to: .space)
                model.tab = .settings
            } label: {
                ProfilePhoto(size: 72, placeholder: AppIconOption.currentPreview)
                    .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .padding(.bottom, 6)
    }

    var body: some View {
        NavigationStack(path: $model.homePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    welcomeHeader
                    SeasonBanner()
                    if let error = model.engineError {
                        EngineErrorCard(message: error)
                            .padding(.horizontal, 16)
                    }
                    quickActions
                    if compressCard { compressionCard }
                    if spaceCard { spaceSuggestion }
                    content
                }
                .padding(.vertical, 8)
                .padding(.bottom, 20)
            }
            .dockClearance()
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Button {
                            run(.convert)
                        } label: {
                            Label(L("Convertir une vidéo en audio"), systemImage: "waveform")
                        }
                        Button {
                            toolSheet = .compress
                        } label: {
                            Label(L("Compresser une vidéo"), systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                    } label: {
                        CircleIcon(systemName: "wrench.and.screwdriver")
                    }
                    .accessibilityLabel(L("Outils vidéo et audio"))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        importing = true
                    } label: {
                        CircleIcon(systemName: "square.and.arrow.down")
                    }
                }
            }
            .refreshable {
                await MainActor.run { model.rescan(force: true) }
            }
            .libraryDestinations()
            .importer(isPresented: $importing)
            .sheet(item: $toolSheet) { sheet in
                switch sheet {
                case .chooseVideo:
                    // La liste n'est préparée qu'à l'ouverture de cet écran (avant : à chaque changement
                    // de la bibliothèque, même sans jamais s'en servir).
                    NavigationStack {
                        List {
                            if !conversionSearch.isEmpty {
                                Section(L("Résultats de recherche")) {
                                    ForEach(conversionVideos) { track in conversionVideoRow(track) }
                                }
                            } else if conversionVideoGroups.isEmpty {
                                Text(L("Aucune vidéo disponible dans la bibliothèque."))
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(conversionVideoGroups) { group in
                                    let folderURL = URL(fileURLWithPath: group.path, isDirectory: true)
                                    let parentName = folderURL.deletingLastPathComponent().lastPathComponent
                                    DisclosureGroup {
                                        ForEach(group.tracks) { track in conversionVideoRow(track) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Label(folderURL.lastPathComponent, systemImage: "folder.fill")
                                                .font(.ui(size: 15, weight: .semibold))
                                            if !parentName.isEmpty, parentName != "/" {
                                                Text("…/\(parentName)/\(folderURL.lastPathComponent)")
                                                    .font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Text(L("{count} vidéos", ["count": "\(group.tracks.count)"]))
                                                .font(.ui(.caption2)).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .topSearch($conversionSearch, L("Rechercher une vidéo ou un dossier"))
                        .navigationTitle(L("Choisir une vidéo"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) {
                            Button(L("Fermer")) { conversionSearch = ""; toolSheet = nil }
                        } }
                    }
                    .onAppear { rebuildConversionIndex() }
                    .onChange(of: model.tracks) { _ in rebuildConversionIndex() }
                case .convert(let track):
                    VideoAudioConversionView(track: track).environmentObject(model)
                case .compress:
                    CompressionView().environmentObject(model)
                case .compressApp:
                    CompressionView(startOnApp: true).environmentObject(model)
                default:
                    toolView(sheet)
                }
            }
        }
    }

    private var compressionCard: some View {
        Button { toolSheet = .compress } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.ui(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(Color.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Compresser une vidéo"))
                        .font(.ui(size: 16, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(L("Créer une version plus légère sans remplacer l'original"))
                        .font(.ui(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.ui(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { removeCard { compressCard = false } }
        .padding(.horizontal, 16)
    }

    /// Les outils ajoutés à l'accueil.
    @ViewBuilder
    private func toolView(_ sheet: ToolSheet) -> some View {
        switch sheet {
        case .watermark(let track):
            WatermarkView(track: track).environmentObject(model)
        case .clip(let track):
            ClipView(track: track, start: 0).environmentObject(model)
        case .phrase:
            PhraseSearchView().environmentObject(model)
        case .recognize:
            SongRecognitionView().environmentObject(model)
        case .cleanup:
            CleanupView().environmentObject(model)
        case .wifi:
            WifiTransferView().environmentObject(model)
        case .customize:
            NavigationStack {
                HomeShortcutsEditor()
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button(L("Terminé")) { toolSheet = nil }
                    } }
            }
        default: EmptyView()
        }
    }

    /// Vidéos de l'app qui prennent le plus de place et qu'on peut alléger.
    private var heavyVideos: [Track] {
        model.videos.filter { ($0.filesize ?? 0) > 150_000_000 }
    }

    @ViewBuilder
    private var spaceSuggestion: some View {
        let heavy = heavyVideos
        if !heavy.isEmpty {
            let total = heavy.reduce(0) { $0 + ($1.filesize ?? 0) }
            Button { toolSheet = .compressApp } label: {
                HStack(spacing: 12) {
                    Image(systemName: "externaldrive.badge.minus")
                        .font(.ui(size: 19, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 42, height: 42)
                        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Libérer de l'espace"))
                            .font(.ui(size: 15, weight: .bold))
                            .foregroundStyle(.primary)
                        Text(L("{count} vidéo(s) de plus de 150 Mo · {size}", ["count": "\(heavy.count)", "size": Fmt.size(total)]))
                            .font(.ui(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.ui(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .contextMenu { removeCard { spaceCard = false } }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private func removeCard(_ remove: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: remove) { Label(L("Retirer de l'accueil"), systemImage: "minus.circle") }
        Button { toolSheet = .customize } label: { Label(L("Modifier l'accueil"), systemImage: "slider.horizontal.3") }
    }

    /// Vidéos commencées, la dernière regardée d'abord.
    private struct ResumeItem: Identifiable {
        let track: Track
        let progress: Double
        var id: String { track.id }
    }

    private var continueWatching: [ResumeItem] {
        let positions = VideoPlayerModel.allSavedPositions
        guard !positions.isEmpty else { return [] }
        let last = UserDefaults.standard.string(forKey: "lastVideoPath")
        var list: [ResumeItem] = []
        for track in model.videos {
            guard let position = positions[track.path], position > 5,
                  let duration = library.duration(track), duration > 0 else { continue }
            list.append(ResumeItem(track: track, progress: min(position / duration, 1)))
        }
        list.sort { ($0.track.path == last ? 1 : 0) > ($1.track.path == last ? 1 : 0) }
        return Array(list.prefix(10))
    }

    private var quickActions: some View {
        let list = HomeShortcut.parse(shortcutsRaw)
        return VStack(spacing: 10) { LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                Button {
                    run(item)
                } label: {
                    Label(item.title, systemImage: item.icon)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(PrimaryButtonStyle(filled: index == 0))
                .disabled(!enabled(item))
                .contextMenu { removeCard { shortcutsRaw = HomeShortcut.encode(list.filter { $0 != item }) } }
            }
        }
            Button { toolSheet = .customize } label: {
                Label(L("Ajouter ou retirer un outil"), systemImage: "slider.horizontal.3")
                    .font(.ui(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private func enabled(_ item: HomeShortcut) -> Bool {
        switch item {
        case .shuffle: return !model.songs.isEmpty
        case .favorites: return model.favoriteTracks.contains { $0.isAudio }
        case .resume: return lastVideo != nil
        case .randomVideo: return !model.videos.isEmpty
        case .newest: return !model.recentlyAdded.isEmpty
        case .convert, .watermark, .clip, .phrase: return !model.videos.isEmpty
        default: return true
        }
    }

    private var lastVideo: Track? {
        guard let path = UserDefaults.standard.string(forKey: "lastVideoPath") else { return nil }
        return model.videos.first { $0.path == path }
    }

    private func run(_ item: HomeShortcut) {
        switch item {
        case .shuffle:
            model.shuffle(model.songs)
        case .favorites:
            model.shuffle(model.favoriteTracks.filter { $0.isAudio })
        case .resume:
            if let track = lastVideo { model.play([track], start: 0) }
        case .randomVideo:
            if let track = model.videos.randomElement() { model.play([track], start: 0) }
        case .newest:
            if let track = model.recentlyAdded.first { model.play([track], start: 0) }
        case .series:
            model.homePath.append(.series)
        case .compress:
            toolSheet = .compress
        case .download:
            model.tab = .download
        case .vault:
            model.openVault()
        case .convert, .watermark, .clip:
            toolForVideo = item
            toolSheet = .chooseVideo
        case .phrase: toolSheet = .phrase
        case .recognize: toolSheet = .recognize
        case .cleanup: toolSheet = .cleanup
        case .wifi: toolSheet = .wifi
        default:
            guard let page = item.page else { return }
            SettingsNavigator.shared.come(from: .home, to: page)
            model.tab = .settings
        }
    }

    private func conversionVideoRow(_ track: Track) -> some View {
        Button {
            conversionSearch = ""
            switch toolForVideo {
            case .watermark: toolSheet = .watermark(track)
            case .clip: toolSheet = .clip(track)
            default: toolSheet = .convert(track)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "video.fill").foregroundStyle(Color.brand).frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).foregroundStyle(.primary).lineLimit(2)
                    Text(track.fileURL.lastPathComponent).font(.ui(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.ui(.caption).weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var content: some View {
        let songs = model.songs
        let videos = model.videos
        if songs.isEmpty && videos.isEmpty {
            if model.libraryLoaded || model.engineError != nil {
                AddMusicCard(importing: $importing)
                    .padding(.horizontal, 16)
            } else {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .padding(.vertical, 40)
            }
        } else {
            let resume = continueWatching
            if !resume.isEmpty {
                shelf(L("Continuer à regarder"), route: nil) {
                    ForEach(resume) { item in
                        Button {
                            model.play([item.track], start: 0)
                        } label: {
                            VideoTile(track: item.track, width: 230, progress: item.progress)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let shelves = shelvesMemo.value(for: "\(model.tracksRevision)|\(library.revision)|\(Lang.code)") {
                HomeShelves(byPath: Dictionary(songs.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first }),
                            added: songs.sorted { $0.addedDate > $1.addedDate },
                            videos: videos.sorted { $0.addedDate > $1.addedDate },
                            albums: library.albums(songs), artists: library.artists(songs))
            }
            let recentPlayed = player.recent.prefix(30).compactMap { shelves.byPath[$0] }
            if !recentPlayed.isEmpty {
                shelf(L("Écoutés récemment"), route: nil) {
                    ForEach(Array(recentPlayed.prefix(15).enumerated()), id: \.element.id) { index, track in
                        Button {
                            model.play(Array(recentPlayed.prefix(15)), start: index)
                        } label: {
                            CoverTile(title: library.title(track), subtitle: library.artist(track),
                                      artwork: library.artwork(track), seed: track.id, size: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let added = shelves.added
            if !added.isEmpty {
                shelf(L("Musique ajoutée récemment"), route: .songs) {
                    ForEach(Array(added.prefix(15).enumerated()), id: \.element.id) { index, track in
                        Button {
                            model.play(Array(added.prefix(15)), start: index)
                        } label: {
                            CoverTile(title: library.title(track), subtitle: library.artist(track),
                                      artwork: library.artwork(track), seed: track.id, size: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let recentVideos = shelves.videos
            if !recentVideos.isEmpty {
                shelf(L("Vidéos"), route: .videos) {
                    ForEach(Array(recentVideos.prefix(12).enumerated()), id: \.element.id) { index, track in
                        Button {
                            model.play(recentVideos, start: index)
                        } label: {
                            VideoTile(track: track, width: 230)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let albums = shelves.albums
            if !albums.isEmpty {
                shelf(L("Albums"), route: .albums) {
                    ForEach(albums.prefix(15)) { album in
                        NavigationLink(value: LibraryRoute.album(album.id)) {
                            CoverTile(title: album.name, subtitle: album.subtitle, artwork: album.artwork,
                                      seed: album.id, icon: "square.stack.fill", size: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !model.playlists.isEmpty {
                shelf(L("Mes playlists"), route: .playlists) {
                    ForEach(model.playlists) { playlist in
                        NavigationLink(value: LibraryRoute.playlist(playlist.id)) {
                            CoverTile(title: playlist.name,
                                      subtitle: L("{count} élément(s)", ["count": "\(playlist.items.count)"]),
                                      artwork: playlist.items.lazy.compactMap { library.artwork($0) }.first,
                                      seed: playlist.id, icon: "music.note.list", size: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            let artists = shelves.artists
            if artists.count > 1 {
                shelf(L("Artistes"), route: .artists) {
                    ForEach(artists.prefix(15)) { artist in
                        NavigationLink(value: LibraryRoute.artist(artist.id)) {
                            CoverTile(title: artist.name, subtitle: "", artwork: artist.artwork, seed: artist.id,
                                      icon: "music.mic", size: 110, round: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func shelf<Items: View>(_ title: String, route: LibraryRoute?,
                                    @ViewBuilder items: () -> Items) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let route = route {
                NavigationLink(value: route) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.ui(size: 22, weight: .bold))
                            .foregroundColor(.primary)
                        Image(systemName: "chevron.right")
                            .font(.ui(size: 15, weight: .bold))
                            .foregroundColor(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            } else {
                Text(title)
                    .font(.ui(size: 22, weight: .bold))
                    .padding(.horizontal, 16)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    items()
                }
                .padding(.horizontal, 16)
            }
        }
    }
}
