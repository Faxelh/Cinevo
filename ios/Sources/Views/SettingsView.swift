import SwiftUI

/// Où l'on se trouve dans les Réglages : gardé quand la couleur ou la langue change (tout l'écran est
/// alors reconstruit), et remis au début quand on touche de nouveau l'onglet Réglages.
final class SettingsNavigator: ObservableObject {
    static let shared = SettingsNavigator()
    @Published var path: [SettingsPage] = []
}

/// Onglet Réglages : une page courte, rangée du plus utile au plus rare, qui mène aux sous-pages.
struct SettingsView: View {
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var navigator = SettingsNavigator.shared
    @State private var search = ""

    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack(path: $navigator.path) {
            List {
                if query.isEmpty { menu } else { SettingsResults(query: query) }
            }
            .dockClearance()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: L("Rechercher un réglage"))
            .navigationTitle(L("Réglages"))
            .navigationDestination(for: SettingsPage.self) { SettingsPageView(page: $0) }
        }
        .modifier(SettingsEffects())
    }

    @ViewBuilder private var menu: some View {
        Section {
            NavigationLink(value: SettingsPage.profile) { ProfileCard() }
        }
        ForEach(SettingsPage.menu) { group in
            Section {
                ForEach(group.pages) { page in
                    if page == .updates {
                        SettingsLink(page: page, value: updater.currentVersion, badge: updater.available != nil)
                    } else {
                        SettingsLink(page: page)
                    }
                }
            } header: { Text(L(group.title)) }
        }
    }
}

/// Carte du profil : photo, nom et contenu de la bibliothèque.
private struct ProfileCard: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("faxelProfileName") private var profileName = "Faxel"
    @State private var summary = " "

    var body: some View {
        HStack(spacing: 14) {
            ProfilePhoto(size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(profileName).font(.ui(size: 19, weight: .bold)).lineLimit(1)
                Text(summary).font(.ui(size: 12)).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
        // Calculé quand la bibliothèque change, pas à chaque affichage.
        .task(id: model.tracks.count) {
            let songs = model.songs
            let videos = model.videos
            let bytes = (songs + videos).compactMap(\.filesize).reduce(0, +)
            summary = "\(videos.count) \(L("vidéos")) · \(songs.count) \(L("morceaux")) · \(Fmt.size(bytes))"
        }
    }
}

/// Recherche : chaque réglage trouvé mène à sa page, avec le chemin affiché.
private struct SettingsResults: View {
    let query: String

    private var pages: [SettingsPage] {
        SettingsPage.allCases.filter { page in
            page.title.localizedStandardContains(query) || (page.detail ?? "").localizedStandardContains(query)
        }
    }

    private var entries: [SettingsEntry] {
        SettingsPage.entries.filter { L($0.title).localizedStandardContains(query) }
    }

    var body: some View {
        let foundPages = pages
        let foundEntries = entries
        Section {
            ForEach(foundEntries) { entry in row(L(entry.title), trail: entry.page.trail, page: entry.page) }
            ForEach(foundPages) { page in row(page.title, trail: page.trail, page: page) }
            if foundPages.isEmpty && foundEntries.isEmpty {
                Text(L("Aucun résultat")).foregroundColor(.secondary)
            }
        }
    }

    private func row(_ title: String, trail: String, page: SettingsPage) -> some View {
        NavigationLink(value: page) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(trail).font(.ui(size: 12)).foregroundColor(.secondary)
                }
            } icon: {
                SettingsIcon(systemName: page.icon, color: page.color)
            }
        }
    }
}

struct HelpItem: Identifiable {
    let question: String
    let answer: String
    var id: String { question }
}

struct HelpView: View {
    private let items: [HelpItem] = [
        HelpItem(question: "Comment ajouter ma musique avec 3uTools ?",
                 answer: "Branchez l'iPhone, ouvrez 3uTools › Apps, choisissez Cinevo puis « Documents » (partage de fichiers), et glissez vos fichiers MP3, M4A, FLAC, WAV, MP4, MOV… Rouvrez Cinevo : ils apparaissent dans la Bibliothèque. iTunes et le Finder du Mac fonctionnent de la même façon."),
        HelpItem(question: "Comment ajouter des fichiers depuis l'iPhone ?",
                 answer: "Dans l'app Fichiers, copiez-les dans « Sur mon iPhone › Cinevo », ou touchez « Importer » dans Cinevo. Depuis une autre app, utilisez « Partager › Ouvrir avec Cinevo »."),
        HelpItem(question: "Comment télécharger une vidéo ou une musique ?",
                 answer: "Dans TikTok, YouTube, Instagram, Facebook…, touchez « Partager » puis « Copier le lien ». Dans Cinevo, onglet Télécharger, touchez « Coller », choisissez Vidéo ou Audio. Vous pouvez aussi chercher un titre dans l'onglet Rechercher › YouTube."),
        HelpItem(question: "Comment afficher des sous-titres ?",
                 answer: "Placez le fichier .srt ou .vtt à côté de la vidéo avec le même nom (Film.mp4 et Film.srt) : il est chargé tout seul. Sinon, dans le lecteur, touchez la bulle de sous-titres puis « Charger un fichier ». Les sous-titres intégrés à la vidéo apparaissent aussi dans ce menu."),
        HelpItem(question: "Comment regarder en paysage ?",
                 answer: "Les vidéos horizontales passent en paysage automatiquement. Touchez « Pivoter » pour changer, et le cadenas pour bloquer la rotation. Pincez l'image pour remplir l'écran, double-touchez à droite ou à gauche pour avancer ou reculer de 10 s, glissez à gauche pour la luminosité et à droite pour le volume."),
        HelpItem(question: "Comment cacher un fichier ?",
                 answer: "Touchez ⋯ puis « Mettre au Coffre ». Il n'apparaît plus que dans le Coffre, protégé par Face ID."),
        HelpItem(question: "Pourquoi un téléchargement échoue ?",
                 answer: "Le contenu est peut-être privé, supprimé, en direct ou protégé (DRM). Pour un contenu réservé aux abonnés, connectez-vous dans le Navigateur puis réessayez."),
    ]

    var body: some View {
        List {
            ForEach(items) { item in
                DisclosureGroup {
                    Text(L(item.answer))
                        .font(.ui(size: 15))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 4)
                } label: {
                    Text(L(item.question))
                        .font(.ui(size: 16, weight: .medium))
                }
                .tint(.brand)
            }
        }
        .dockClearance()
        .navigationTitle(L("Aide"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    @EnvironmentObject var model: AppModel

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.0"
    }

    private var engineText: String {
        if model.engineReady { return "Python " + (model.engineInfo["python"] ?? "") }
        return model.engineError == nil ? L("Démarrage…") : L("Erreur")
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(AppIconOption.currentPreview)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 110, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    Text(AppName.current)
                        .font(.ui(size: 30, weight: .bold))
                    Text(L("Version {version}", ["version": version]))
                        .foregroundColor(.secondary)
                    Text(L("Votre musique et vos vidéos, partout, hors ligne."))
                        .font(.ui(size: 16))
                    Text(L("par Faxel Kwadio"))
                        .font(.ui(size: 14))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .listRowBackground(Color.clear)
            }
            Section {
                LabeledContent(L("Moteur"), value: engineText)
                LabeledContent("yt-dlp", value: model.engineInfo["ytdlp"] ?? "—")
                LabeledContent(L("JavaScript (YouTube)"), value: model.engineInfo["javascript"] == "1" ? "JavaScriptCore" : "—")
            } header: {
                Text(L("Moteur de téléchargement"))
            }
            Section {
                SettingsLink(page: .changelog)
            } footer: {
                Text(L("Toutes les nouveautés et tous les correctifs, de la plus récente à la plus ancienne."))
            }
        }
        .dockClearance()
        .navigationTitle(L("À propos"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
