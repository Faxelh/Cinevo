import SwiftUI

/// Où l'on se trouve dans les Réglages : gardé quand la couleur ou la langue change (tout l'écran est
/// alors reconstruit), et remis au début quand on touche de nouveau l'onglet Réglages.
final class SettingsNavigator: ObservableObject {
    static let shared = SettingsNavigator()
    /// Pages des Réglages, et listes de la Bibliothèque ouvertes depuis « Mon espace » (favoris, playlists).
    @Published var path = NavigationPath()
    /// L'onglet d'où l'on est venu : revenir en arrière jusqu'au bout y ramène.
    var origin: AppTab?

    func open(_ page: SettingsPage) { path.append(page) }

    func home() {
        origin = nil
        path = NavigationPath()
    }

    func come(from tab: AppTab, to page: SettingsPage) {
        origin = tab
        path = NavigationPath([page])
    }
}

/// Onglet Réglages : une page courte, rangée du plus utile au plus rare, qui mène aux sous-pages.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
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
            .libraryDestinations()
        }
        .onChange(of: navigator.path.count) { count in
            guard count == 0, let origin = navigator.origin else { return }
            navigator.origin = nil
            model.tab = origin
        }
        .modifier(SettingsEffects())
    }

    @ViewBuilder private var menu: some View {
        Section {
            NavigationLink(value: SettingsPage.space) { ProfileCard() }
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

/// Carte du profil, qui mène à « Mon espace ».
private struct ProfileCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var summary = " "

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpaceHeader(size: 62)
            Text(summary).font(.ui(size: 12)).foregroundColor(.secondary)
            Text(L("Favoris, historique, notes, statistiques")).font(.ui(size: 13, weight: .medium)).foregroundColor(.brand)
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
        HelpItem(question: "Comment enlever un filigrane ?",
                 answer: "Touchez ⋯ sur la vidéo puis « Retirer un filigrane… ». Cinevo cherche le logo tout seul, même s'il change de coin. Comparez avec Avant et Après, puis créez la copie. S'il ne trouve rien, touchez le logo sur l'image. L'original n'est jamais modifié."),
        HelpItem(question: "Comment rendre une vidéo plus légère ?",
                 answer: "Sur l'accueil, touchez « Compresser une vidéo ». Choisissez une ou plusieurs vidéos, puis une qualité, ou une taille à ne pas dépasser (utile pour un e-mail). La taille obtenue est annoncée avant de commencer."),
        HelpItem(question: "Qui voit mon historique et mes notes ?",
                 answer: "Personne d'autre que vous : ils restent sur cet appareil, et le Coffre n'y apparaît jamais. Vous pouvez arrêter l'historique ou tout effacer dans Mon espace."),
    ]
    @State private var search = ""

    private var found: [HelpItem] {
        search.isEmpty ? items : items.filter { L($0.question).localizedStandardContains(search) || L($0.answer).localizedStandardContains(search) }
    }

    var body: some View {
        List {
            ForEach(found) { item in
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
            Section {
                NavigationLink(value: SettingsPage.rate) {
                    SpaceRow(icon: "bubble.left.and.bubble.right.fill", title: L("Donner mon avis"), detail: L("Pas trouvé ? Écrivez-nous"))
                }
            }
        }
        .topSearch($search, L("Rechercher"))
        .dockClearance()
        .navigationTitle(L("Centre d'aide"))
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
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    feature("arrow.down.circle.fill", L("Télécharger"), L("Vidéos et musiques, à la meilleure qualité"))
                    feature("play.circle.fill", L("Regarder"), L("Sous-titres, traduction, reprise"))
                    feature("wand.and.stars", L("Retoucher"), L("Filigrane, compression, extraits"))
                    feature("lock.fill", L("Garder pour soi"), L("Aucune publicité, compte facultatif"))
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                Link(destination: URL(string: "https://github.com/\(FaxelApps.meRepo)")!) {
                    SpaceRow(icon: "chevron.left.forwardslash.chevron.right", title: "GitHub", detail: "github.com/\(FaxelApps.meRepo)")
                }
                Link(destination: URL(string: "https://faxelh.github.io")!) {
                    SpaceRow(icon: "globe", title: L("Site de Faxel Kwadio"), detail: "faxelh.github.io")
                }
                NavigationLink(value: SettingsPage.apps) {
                    SpaceRow(icon: "square.grid.2x2.fill", title: L("Nos applications"), detail: "Cinevo, Fremote, Music, Nyx Downloader")
                }
            } header: { Text(L("Suivre le projet")) }
            Section {
                NavigationLink(value: SettingsPage.legal) {
                    SpaceRow(icon: "doc.text.fill", title: L("Informations légales"), detail: L("Conditions d'utilisation et confidentialité"))
                }
                NavigationLink(value: SettingsPage.changelog) {
                    SpaceRow(icon: "clock.arrow.circlepath", title: L("Historique des nouveautés"), detail: L("Toutes les nouveautés, de la plus récente à la plus ancienne"))
                }
            }
            Section {
                LabeledContent(L("Moteur"), value: engineText)
                LabeledContent("yt-dlp", value: model.engineInfo["ytdlp"] ?? "—")
                LabeledContent(L("JavaScript (YouTube)"), value: model.engineInfo["javascript"] == "1" ? "JavaScriptCore" : "—")
            } header: {
                Text(L("Moteur de téléchargement"))
            } footer: {
                Text("© 2026 Faxel Kwadio\n" + L("Fait avec passion à Abidjan"))
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 14)
            }
        }
        .dockClearance()
        .navigationTitle(L("À propos"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func feature(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.ui(size: 20, weight: .semibold)).foregroundColor(.brand)
            Text(title).font(.ui(size: 15, weight: .semibold))
            Text(detail).font(.ui(size: 12)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Conditions d'utilisation et confidentialité, en mots simples.
struct LegalView: View {
    private let parts: [(String, String)] = [
        ("Ce que Cinevo garde", "Sans compte, votre profil, vos favoris, votre historique, vos notes et vos réglages restent sur cet appareil. Cinevo n'a pas de publicité et ne mesure pas ce que vous faites."),
        ("Compte Cinevo Pro", "Facultatif. Si vous créez un compte, votre e-mail, votre profil public, vos amis, vos avis, réactions, réponses, humeurs et votes sont gardés sur un serveur Supabase, en Allemagne. Vos fichiers, vos liens, vos favoris et le Coffre n'y vont jamais. Le partage de vos titres et de vos tops (titres et temps passé) est désactivé au départ. « Supprimer mon compte » efface tout cela."),
        ("Ce qui sort de l'appareil", "Les sites que vous ouvrez ou dont vous téléchargez un lien voient votre visite, comme avec un navigateur. Les paroles, pochettes, sous-titres et traductions sont demandés aux services qui les fournissent, avec le titre ou le texte à traduire. Les mises à jour sont cherchées sur GitHub."),
        ("Vos connexions", "Quand vous vous connectez à un site dans le Navigateur, votre mot de passe va directement à ce site. Cinevo garde seulement la session, sur l'appareil, pour télécharger ce à quoi vous avez accès. Vous pouvez l'oublier dans Réglages › Navigateur › Comptes et connexions."),
        ("Ce que vous téléchargez", "Téléchargez, modifiez et partagez seulement ce que vous avez le droit d'utiliser : vos propres vidéos, des œuvres libres, ou avec l'accord de leur auteur. Vous êtes responsable de l'usage que vous en faites."),
        ("Filigranes", "Retirer un filigrane ne vous donne aucun droit sur une vidéo. Citez toujours l'auteur quand elle n'est pas de vous."),
        ("Sans garantie", "Cinevo est un projet personnel, fourni tel quel. Gardez une copie de ce qui compte pour vous."),
    ]

    var body: some View {
        List {
            ForEach(parts, id: \.0) { part in
                Section {
                    Text(L(part.1)).font(.ui(size: 15)).foregroundColor(.secondary)
                } header: { Text(L(part.0)) }
            }
        }
        .dockClearance()
        .navigationTitle(L("Informations légales"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
