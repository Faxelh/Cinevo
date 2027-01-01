import SwiftUI

/// Les raccourcis de l'écran d'accueil : l'utilisateur choisit lesquels afficher et dans quel ordre.
enum HomeShortcut: String, CaseIterable, Identifiable {
    case shuffle, favorites, resume, randomVideo, newest, series, compress, download, vault
    // Outils intégrés
    case convert, watermark, clip, phrase, recognize, cleanup, wifi, near, suitcase, devices, tv, club, ideas, discover, kids, bodyMass, trash, checkup

    var id: String { rawValue }

    static let defaultRaw = "shuffle,favorites,resume,randomVideo"

    var title: String {
        switch self {
        case .shuffle: return L("Aléatoire")
        case .favorites: return L("Mes favoris")
        case .resume: return L("Reprendre")
        case .randomVideo: return L("Vidéo surprise")
        case .newest: return L("Dernier ajout")
        case .series: return L("Séries")
        case .compress: return L("Compresser")
        case .download: return L("Télécharger")
        case .vault: return L("Coffre")
        case .convert: return L("Vidéo en audio")
        case .watermark: return L("Retirer un filigrane")
        case .clip: return L("Couper un extrait")
        case .phrase: return L("Trouver une réplique")
        case .recognize: return L("Reconnaître un morceau")
        case .cleanup: return L("Nettoyer la bibliothèque")
        case .wifi: return L("Transfert Wi-Fi")
        default: return page?.title ?? rawValue
        }
    }

    var detail: String {
        switch self {
        case .shuffle: return L("Mélange tous tes morceaux")
        case .favorites: return L("Mélange tes morceaux favoris")
        case .resume: return L("Reprend la dernière vidéo là où tu t'es arrêté")
        case .randomVideo: return L("Lance une vidéo au hasard")
        case .newest: return L("Lance le contenu ajouté en dernier")
        case .series: return L("Ouvre tes séries")
        case .compress: return L("Alléger une vidéo")
        case .download: return L("Ouvre l'écran de téléchargement")
        case .vault: return L("Ouvre le Coffre (Face ID)")
        default: return page?.detail ?? ""
        }
    }

    /// Outil qui a sa page dans les Réglages : l'ouvrir, puis « retour » ramène à l'accueil.
    var page: SettingsPage? {
        switch self {
        case .near: return .near
        case .suitcase: return .suitcase
        case .devices: return .devices
        case .tv: return .tv
        case .club: return .club
        case .ideas: return .ideas
        case .discover: return .discover
        case .kids: return .kids
        case .bodyMass: return .bodyMass
        case .trash: return .trash
        case .checkup: return .checkup
        default: return nil
        }
    }

    static let media: [HomeShortcut] = [.shuffle, .favorites, .resume, .randomVideo, .newest, .series, .download, .vault]
    static let tools: [HomeShortcut] = allCases.filter { !media.contains($0) }

    var icon: String {
        switch self {
        case .shuffle: return "shuffle"
        case .favorites: return "heart.fill"
        case .resume: return "play.circle.fill"
        case .randomVideo: return "dice.fill"
        case .newest: return "sparkles"
        case .series: return "rectangle.stack.badge.play.fill"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .download: return "arrow.down.circle.fill"
        case .vault: return "lock.fill"
        case .convert: return "waveform"
        case .watermark: return "wand.and.stars"
        case .clip: return "scissors"
        case .phrase: return "text.magnifyingglass"
        case .recognize: return "waveform.circle.fill"
        case .cleanup: return "trash.slash.fill"
        case .wifi: return "wifi"
        default: return page?.icon ?? "square.grid.2x2.fill"
        }
    }

    static func parse(_ raw: String) -> [HomeShortcut] {
        var seen = Set<HomeShortcut>()
        return raw.split(separator: ",").compactMap { HomeShortcut(rawValue: String($0)) }.filter { seen.insert($0).inserted }
    }

    static func encode(_ list: [HomeShortcut]) -> String {
        list.map { $0.rawValue }.joined(separator: ",")
    }
}

/// Réglages › Accueil › Raccourcis, et bouton « Modifier » de l'accueil : afficher, masquer et réordonner.
struct HomeShortcutsEditor: View {
    @AppStorage("homeShortcuts") private var raw = HomeShortcut.defaultRaw
    @AppStorage("homeCompressCard") private var compressCard = true
    @AppStorage("homeSpaceCard") private var spaceCard = true

    private var shown: [HomeShortcut] { HomeShortcut.parse(raw) }

    var body: some View {
        List {
            Section {
                ForEach(shown) { item in
                    Label(item.title, systemImage: item.icon)
                }
                .onMove { source, destination in
                    var list = shown
                    list.move(fromOffsets: source, toOffset: destination)
                    raw = HomeShortcut.encode(list)
                }
                .onDelete { offsets in
                    var list = shown
                    list.remove(atOffsets: offsets)
                    raw = HomeShortcut.encode(list)
                }
                if shown.isEmpty {
                    Text(L("Aucun raccourci affiché."))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Affichés"))
            }
            available(L("Mes outils"), HomeShortcut.tools)
            available(L("Musique et vidéos"), HomeShortcut.media)
            Section(L("Grandes cartes")) {
                Toggle(L("Compresser une vidéo"), isOn: $compressCard)
                Toggle(L("Libérer de l'espace"), isOn: $spaceCard)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(L("Raccourcis"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func available(_ title: String, _ all: [HomeShortcut]) -> some View {
        let hidden = all.filter { !shown.contains($0) }
        if !hidden.isEmpty {
            Section(title) {
                ForEach(hidden) { item in
                    Button {
                        raw = HomeShortcut.encode(shown + [item])
                    } label: {
                        HStack {
                            Label(item.title, systemImage: item.icon)
                            Spacer()
                            Image(systemName: "plus.circle.fill").foregroundStyle(Color.brand)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Ajouter") + " " + item.title)
                }
            }
        }
    }
}
