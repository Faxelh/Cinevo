import PhotosUI
import SwiftUI
import UIKit

/// Toutes les pages des Réglages, de la plus utile à la plus rare : une page principale courte,
/// puis des sous-pages (Téléchargements › Options avancées…).
enum SettingsPage: String, Hashable, CaseIterable, Identifiable {
    case space, account, profile, history, reviews, stats, discover, ideas, tv, club, card
    case downloads, downloadsWhen, budget, downloadsMore
    case playback, video, audio, playerLook
    case subtitles, subtitleStyle
    case browser, browserHome, accounts, connected
    case look, text, home, shortcuts, icon, name
    case library, sources, backup, devices, near, suitcase, trash
    case privacy, kids
    case bodyMass
    case updates
    case help, faq, checkup, changelog, rate, apps, log, about, legal

    var id: String { rawValue }

    /// La page qui mène à celle-ci (nil : page principale).
    var parent: SettingsPage? {
        switch self {
        case .account, .profile, .history, .reviews, .stats, .discover, .ideas, .tv, .club, .card: return .space
        case .legal: return .about
        case .downloadsWhen, .budget, .downloadsMore: return .downloads
        case .video, .audio, .playerLook: return .playback
        case .subtitleStyle: return .subtitles
        case .browserHome, .accounts: return .browser
        case .connected: return .accounts
        case .text, .home, .icon, .name: return .look
        case .shortcuts: return .home
        case .sources, .backup: return .library
        case .faq, .checkup, .changelog, .rate, .apps, .log, .about: return .help
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .space: return L("Mon espace")
        case .account: return "Cinevo Pro"
        case .profile: return L("Modifier le profil")
        case .history: return L("Historique de lecture")
        case .reviews: return L("Mes notes et avis")
        case .stats: return L("Mes statistiques")
        case .discover: return L("Découvertes")
        case .ideas: return L("Idées du moment")
        case .tv: return L("Ma TV")
        case .club: return L("Jeux et tops")
        case .card: return L("Ma carte à partager")
        case .legal: return L("Informations légales")
        case .downloads: return L("Téléchargements")
        case .downloadsWhen: return L("Quand télécharger")
        case .budget: return L("Budget Internet")
        case .downloadsMore: return L("Options avancées")
        case .playback: return L("Lecture")
        case .video: return L("Vidéo")
        case .audio: return L("Musique")
        case .playerLook: return L("Apparence du lecteur")
        case .subtitles: return L("Sous-titres")
        case .subtitleStyle: return L("Style des sous-titres")
        case .browser: return L("Navigateur")
        case .browserHome: return L("Page d'accueil")
        case .accounts: return L("Comptes et connexions")
        case .connected: return L("Comptes connectés")
        case .look: return L("Apparence et langue")
        case .text: return L("Police et taille du texte")
        case .home: return L("Accueil")
        case .shortcuts: return L("Raccourcis de l'accueil")
        case .icon: return L("Icône de l'application")
        case .name: return L("Nom de l'application")
        case .library: return L("Bibliothèque et stockage")
        case .sources: return L("Sources")
        case .backup: return L("Sauvegarde")
        case .devices: return L("Mes appareils")
        case .suitcase: return L("Valise de voyage")
        case .trash: return L("Corbeille")
        case .near: return L("De téléphone à téléphone")
        case .privacy: return L("Confidentialité")
        case .kids: return L("Espace enfant")
        case .bodyMass: return L("Calculer mon IMC")
        case .updates: return L("Mises à jour")
        case .help: return L("Aide et à propos")
        case .faq: return L("Centre d'aide")
        case .checkup: return L("Bilan de santé")
        case .changelog: return L("Historique des nouveautés")
        case .rate: return L("Donner mon avis")
        case .apps: return L("Nos applications")
        case .log: return L("Journal du lecteur")
        case .about: return L("À propos")
        }
    }

    /// Ce que contient la page, en quelques mots (page principale).
    var detail: String? {
        switch self {
        case .space: return L("Favoris, historique, notes, statistiques")
        case .downloads: return L("Qualité, type, Wi-Fi, horaires")
        case .playback: return L("Vidéo, musique, fond du lecteur")
        case .subtitles: return L("Taille, style, affichage automatique")
        case .browser: return L("Page d'accueil, comptes connectés")
        case .look: return L("Thème, couleur, police, icône, langue")
        case .library: return L("Importer, nettoyer, sources, sauvegarde")
        case .privacy: return L("Verrouillage et Coffre")
        case .devices: return L("Associer, reprendre la lecture partout")
        case .kids: return L("Vidéos choisies, durée limitée, sortie par code")
        case .bodyMass: return L("Indice de masse corporelle, avec votre taille et votre poids")
        case .suitcase: return L("De quoi regarder pendant le trajet")
        case .trash: return L("Récupérer un fichier supprimé, 30 jours")
        case .near: return L("Envoyer et recevoir en Wi-Fi, par QR code")
        case .help: return L("Aide, nouveautés, avis, nos applications")
        case .checkup: return L("Place, fichiers, file d'attente et moteur")
        default: return nil
        }
    }

    var icon: String {
        switch self {
        case .account: return "person.2.fill"
        case .space, .profile: return "person.crop.circle.fill"
        case .history: return "clock.arrow.circlepath"
        case .reviews: return "star.bubble.fill"
        case .stats: return "chart.bar.fill"
        case .discover: return "sparkles"
        case .ideas: return "lightbulb.fill"
        case .tv: return "tv.fill"
        case .club: return "trophy.fill"
        case .card: return "person.text.rectangle.fill"
        case .legal: return "doc.text.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .downloadsWhen: return "clock.fill"
        case .budget: return "antenna.radiowaves.left.and.right"
        case .downloadsMore: return "slider.horizontal.3"
        case .playback: return "play.circle.fill"
        case .video: return "film.fill"
        case .audio: return "music.note"
        case .playerLook: return "paintpalette.fill"
        case .subtitles, .subtitleStyle: return "captions.bubble.fill"
        case .browser: return "globe"
        case .browserHome: return "safari.fill"
        case .accounts: return "person.crop.circle.badge.checkmark"
        case .connected: return "person.2.badge.key.fill"
        case .look: return "paintbrush.fill"
        case .text: return "textformat.size"
        case .home: return "house.fill"
        case .shortcuts: return "square.grid.2x2.fill"
        case .icon: return "app.dashed"
        case .name: return "app.badge"
        case .library: return "folder.fill"
        case .sources: return "externaldrive.connected.to.line.below.fill"
        case .backup: return "externaldrive.fill"
        case .devices: return "laptopcomputer.and.iphone"
        case .suitcase: return "suitcase.fill"
        case .trash: return "trash.fill"
        case .near: return "iphone.radiowaves.left.and.right"
        case .privacy: return "lock.fill"
        case .kids: return "figure.and.child.holdinghands"
        case .bodyMass: return "figure.arms.open"
        case .updates: return "arrow.triangle.2.circlepath"
        case .help: return "questionmark.circle.fill"
        case .faq: return "questionmark.circle.fill"
        case .checkup: return "stethoscope"
        case .changelog: return "clock.arrow.circlepath"
        case .rate: return "star.fill"
        case .apps: return "square.grid.2x2.fill"
        case .log: return "list.bullet.rectangle"
        case .about: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .downloads, .shortcuts, .icon, .name: return .brand
        case .playback, .video, .rate, .budget, .suitcase: return .orange
        case .audio, .text, .subtitleStyle, .kids: return .pink
        case .subtitles, .connected, .apps, .downloadsWhen: return .indigo
        case .browser, .browserHome, .home, .devices, .near: return .blue
        case .space, .account, .profile, .history, .reviews, .stats, .discover, .ideas, .tv, .club, .card: return .brand
        case .accounts, .updates, .bodyMass, .checkup: return .green
        case .look, .playerLook: return .purple
        case .library, .changelog: return .teal
        case .sources, .help, .faq: return .orange
        case .privacy, .trash: return .red
        case .backup, .log, .about, .legal, .downloadsMore: return .gray
        }
    }

    /// « Navigateur › Comptes et connexions ».
    var trail: String {
        var names = [title]
        var page = parent
        while let current = page {
            names.insert(current.title, at: 0)
            page = current.parent
        }
        return names.joined(separator: " › ")
    }

    /// Page principale : les groupes, du plus utilisé au plus rare.
    static let menu: [SettingsGroup] = [
        SettingsGroup(title: "Au quotidien", pages: [.downloads, .playback, .subtitles, .browser]),
        SettingsGroup(title: "Personnaliser", pages: [.look]),
        SettingsGroup(title: "Vos fichiers", pages: [.library, .trash, .near, .suitcase, .devices, .privacy, .kids]),
        SettingsGroup(title: "Extras", pages: [.bodyMass]),
        SettingsGroup(title: "L'application", pages: [.updates, .help]),
    ]

    /// Chaque réglage et la page où il se trouve (recherche).
    static let entries: [SettingsEntry] = {
        let groups: [[SettingsEntry]] = [
            SettingsEntry.on(.profile, ["Nom du profil", "Nom d'utilisateur", "Bio", "Modifier la photo de profil"]),
            SettingsEntry.on(.space, ["Garder l'historique de lecture", "Favoris", "Mes playlists"]),
            SettingsEntry.on(.downloads, ["Type par défaut", "Qualité par défaut", "Simultanés", "Ajouter à l'app Photos"]),
            SettingsEntry.on(.downloadsWhen, ["Télécharger seulement en Wi-Fi", "Seulement en charge", "Seulement la nuit (22 h – 7 h)"]),
            SettingsEntry.on(.budget, ["Plafond mensuel", "Utilisé ce mois-ci", "Remettre le compteur à zéro"]),
            SettingsEntry.on(.downloadsMore, ["Langue du son", "Ignorer les doublons", "Noms de fichiers propres", "Nouvelles tentatives", "Écran toujours allumé", "Vidéos 2K / 4K (AV1)"]),
            SettingsEntry.on(.playback, ["Écouter l'écran éteint", "Assombrir le fond"]),
            SettingsEntry.on(.video, ["Vidéos horizontales en paysage", "Enchaîner les vidéos", "Où en étais-je ?", "Séance à deux", "Voix claire", "Alerte flashs", "Mains libres"]),
            SettingsEntry.on(.audio, ["Ouvrir le lecteur en plein écran", "Fenêtre flottante hors de l'app", "Pochettes trouvées en ligne"]),
            SettingsEntry.on(.playerLook, ["Fond du lecteur", "Pochette"]),
            SettingsEntry.on(.subtitles, ["Sous-titres automatiques", "Taille des sous-titres", "Sous-titres soignés"]),
            SettingsEntry.on(.browser, ["Proposer de télécharger les vidéos lues", "Ouvrir le navigateur"]),
            SettingsEntry.on(.accounts, ["Utiliser mes connexions", "Oublier les connexions"]),
            SettingsEntry.on(.look, ["Thème", "Couleur de l'application", "Animations", "Langue"]),
            SettingsEntry.on(.text, ["Police", "Taille du texte"]),
            SettingsEntry.on(.home, ["Taille du titre"]),
            SettingsEntry.on(.library, ["Importer depuis Fichiers", "Transfert Wi-Fi depuis l'ordinateur", "Actualiser la bibliothèque", "Nettoyer la bibliothèque", "Ouvrir dans Fichiers"]),
            SettingsEntry.on(.backup, ["Sauvegarder", "Restaurer"]),
            SettingsEntry.on(.near, ["Envoyer des fichiers…", "Recevoir"]),
            SettingsEntry.on(.trash, ["Garder 30 jours les fichiers supprimés", "Vider la corbeille"]),
            SettingsEntry.on(.kids, ["Vidéos autorisées", "Code des parents (4 à 8 chiffres)"]),
            SettingsEntry.on(.devices, ["Reprise partout", "Associer un appareil", "Synchroniser maintenant"]),
            SettingsEntry.on(.privacy, ["Verrouiller Cinevo à l'ouverture", "Coffre"]),
            SettingsEntry.on(.updates, ["Gardien d'expiration", "Me prévenir 48 h et 24 h avant"]),
            SettingsEntry.on(.help, ["Partager Cinevo"]),
            SettingsEntry.on(.checkup, ["Copie de secours de la bibliothèque prête"]),
            SettingsEntry.on(.about, ["Moteur de téléchargement"]),
        ]
        return groups.flatMap { $0 }
    }()
}

/// Un groupe de la page principale.
struct SettingsGroup: Identifiable {
    let title: String
    let pages: [SettingsPage]
    var id: String { title }
}

/// Un réglage que la recherche peut trouver.
struct SettingsEntry: Identifiable {
    let title: String
    let page: SettingsPage
    var id: String { page.rawValue + title }

    static func on(_ page: SettingsPage, _ titles: [String]) -> [SettingsEntry] {
        titles.map { SettingsEntry(title: $0, page: page) }
    }
}

/// Contenu d'une page des Réglages.
struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        switch page {
        case .space: MySpaceView()
        case .account: AccountView()
        case .profile: ProfileSettings()
        case .history: PlayHistoryView()
        case .reviews: ReviewsView()
        case .stats: MyStatsView()
        case .discover: DiscoveriesView()
        case .ideas: DiscoveriesView(ideas: true)
        case .tv: DiscoveriesView(tv: true)
        case .club: DiscoveriesView(club: true)
        case .card: ShareCardView()
        case .legal: LegalView()
        case .downloads: DownloadSettings()
        case .downloadsWhen: DownloadTimeSettings()
        case .budget: BudgetSettings()
        case .downloadsMore: DownloadMoreSettings()
        case .playback: PlaybackSettings()
        case .video: VideoSettings()
        case .audio: MusicSettings()
        case .playerLook: PlayerLookPage().dockClearance()
        case .subtitles: SubtitleSettings()
        case .subtitleStyle: SettingsForm(page: page) { SubtitleLookSettings() }
        case .browser: BrowserSettings()
        case .browserHome: BrowserHomePage()
        case .accounts: AccountSettings()
        case .connected: ConnectedAccountsView().dockClearance()
        case .look: LookSettings()
        case .text: TextSettings()
        case .home: HomeSettings()
        case .shortcuts: HomeShortcutsEditor().dockClearance()
        case .icon: AppIconView().dockClearance()
        case .name: AppNameView().dockClearance()
        case .library: LibrarySettings()
        case .sources: SourcesView().dockClearance()
        case .backup: BackupSettings()
        case .devices: DevicesSettings()
        case .suitcase: SuitcaseView()
        case .trash: TrashView()
        case .near: NearSettings()
        case .privacy: PrivacySettings()
        case .kids: KidsSettings()
        case .bodyMass: BodyMassView()
        case .checkup: CheckupView()
        case .updates: UpdatesView().dockClearance()
        case .help: HelpSettings()
        case .faq: HelpView()
        case .changelog: ChangelogView()
        case .rate: RateAppView().dockClearance()
        case .apps: OtherAppView().dockClearance()
        case .log: AudioLogView().dockClearance()
        case .about: AboutView()
        }
    }
}

/// Une page : formulaire, titre et place laissée à la barre du bas.
struct SettingsForm<Content: View>: View {
    let page: SettingsPage
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form { content() }
            .dockClearance()
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Ligne qui mène à une sous-page.
struct SettingsLink: View {
    let page: SettingsPage
    var value: String?
    var badge = false

    var body: some View {
        NavigationLink(value: page) {
            HStack(spacing: 8) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title)
                        if let detail = page.detail {
                            Text(detail).font(.ui(size: 12)).foregroundColor(.secondary)
                        }
                    }
                } icon: {
                    SettingsIcon(systemName: page.icon, color: page.color)
                }
                Spacer(minLength: 4)
                if let value { Text(value).font(.ui(size: 15)).foregroundColor(.secondary).lineLimit(1) }
                if badge { Circle().fill(Color.red).frame(width: 9, height: 9) }
            }
        }
    }
}

/// Bouton d'action, avec la même présentation que les autres lignes.
private struct SettingsAction: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) { SettingsLabel(title: title, icon: icon, color: color) }
            .foregroundColor(.primary)
    }
}

/// Enregistre une photo choisie (réduite à `side` pixels) et garde son adresse sous `key`.
func savePhoto(_ item: PhotosPickerItem?, key: String, side: CGFloat, done: @escaping () -> Void = {}) {
    guard let item else { return }
    Task {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let full = UIImage(data: data) else { return }
        // Une photo de 12 à 48 Mpx relue en entier ralentissait l'app : on garde la taille utile.
        let image = full.preparingThumbnail(of: fitting(full.size, side)) ?? full
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return }
        // Un nom différent à chaque photo : la nouvelle s'affiche tout de suite partout, l'ancienne est effacée.
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = documents.appendingPathComponent("\(key)-\(Int(Date().timeIntervalSince1970)).jpg")
        guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return }
        await MainActor.run {
            let previous = ((UserDefaults.standard.string(forKey: key) ?? "") as NSString).lastPathComponent
            UserDefaults.standard.set(url.path, forKey: key)
            if previous.hasPrefix(key), previous != url.lastPathComponent {
                try? FileManager.default.removeItem(at: documents.appendingPathComponent(previous))
            }
            done()
        }
    }
}

// MARK: - Profil

private struct ProfileSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("faxelProfileName") private var profileName = ""
    @AppStorage("profilePseudo") private var pseudo = ""
    @AppStorage("profileBio") private var bio = ""
    @ObservedObject private var account = AccountStore.shared
    @FocusState private var nameFocused: Bool
    @State private var sending = false
    @State private var notice: String?

    var body: some View {
        SettingsForm(page: .profile) {
            Section {
                HStack {
                    Spacer()
                    EditablePhoto(size: 112)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            } footer: {
                Text(L("Touchez votre photo pour l'agrandir ou la changer.")).frame(maxWidth: .infinity)
            }
            Section {
                TextField(L("Nom du profil"), text: $profileName)
                    .font(.ui(size: 18, weight: .semibold))
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .focused($nameFocused)
                    .onSubmit { nameFocused = false }
                    // Les onglets restent en mémoire : on quitte le champ quand on change d'onglet.
                    .onChange(of: model.tab) { tab in
                        if tab != .settings { nameFocused = false }
                    }
                    .onChange(of: nameFocused) { focused in
                        if !focused { keepName() }
                    }
                    .onChange(of: profileName) { value in
                        if value.count > 24 { profileName = String(value.prefix(24)) }
                    }
            } header: { Text(L("Nom du profil")) }
            Section {
                HStack(spacing: 2) {
                    Text("@").foregroundColor(.secondary)
                    TextField(L("pseudo"), text: $pseudo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onChange(of: pseudo) { value in
                            let clean = String(value.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }.prefix(24))
                            if clean != value { pseudo = clean }
                        }
                }
            } header: { Text(L("Nom d'utilisateur")) }
            Section {
                TextField(L("Quelques mots sur vous"), text: $bio, axis: .vertical)
                    .lineLimit(2...5)
                    .onChange(of: bio) { value in if value.count > 150 { bio = String(value.prefix(150)) } }
            } header: { Text(L("Bio")) } footer: { Text("\(bio.count)/150") }
            if let mine = account.profile {
                Section {
                    Button(L("Mettre à jour mon profil Cinevo Pro")) { publish(mine) }.disabled(sending)
                    if let notice { Text(notice).font(.ui(size: 14)).foregroundColor(.secondary) }
                } footer: { Text(L("Votre photo, votre nom et votre bio seront visibles par les autres membres.")) }
            }
        }
        .onDisappear(perform: keepName)
    }

    /// Le nom d'utilisateur public ne change que dans Cinevo Pro › Compte.
    private func publish(_ mine: Member) {
        keepName()
        sending = true
        account.call("save_profile", ["handle": mine.handle, "name": profileName.isEmpty ? mine.name : profileName, "bio": bio, "avatar": AccountStore.avatar()]) { _, message in
            sending = false
            notice = message ?? L("Profil mis à jour.")
        }
    }

    private func keepName() {
        profileName = profileName.trimmingCharacters(in: .whitespaces)
    }
}

/// Photo de profil ronde : lue une seule fois par changement, pas à chaque affichage.
struct ProfilePhoto: View {
    let size: CGFloat
    /// Image de l'app affichée tant qu'il n'y a pas de photo (nil : silhouette).
    var placeholder: String?
    @AppStorage("faxelProfilePhotoPath") private var path = ""
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let placeholder {
                Image(placeholder).resizable().scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: path) {
            let wanted = path
            let pixels = size * 3
            image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let full = storedPhoto(wanted) else { return nil }
                return full.preparingThumbnail(of: fitting(full.size, pixels)) ?? full
            }.value
        }
    }
}

/// Taille réduite dont le petit côté fait `side` (jamais agrandie).
private func fitting(_ size: CGSize, _ side: CGFloat) -> CGSize {
    let scale = min(1, side / max(1, min(size.width, size.height)))
    return CGSize(width: size.width * scale, height: size.height * scale)
}

// MARK: - Téléchargements

private struct DownloadSettings: View {
    @AppStorage("maxParallel") private var maxParallel = 2
    @AppStorage("defaultMedia") private var defaultMedia = "video"
    @AppStorage("defaultQuality") private var defaultQuality = "Meilleure"
    @AppStorage("saveToPhotos") private var saveToPhotos = true

    var body: some View {
        SettingsForm(page: .downloads) {
            Section {
                Picker(selection: $defaultMedia) {
                    Text(L("Vidéo (MP4)")).tag("video")
                    Text(L("Audio (M4A)")).tag("audio")
                } label: {
                    SettingsLabel(title: L("Type par défaut"), icon: "film.fill", color: .brand)
                }
                .pickerStyle(.navigationLink)
                Picker(selection: $defaultQuality) {
                    ForEach(standardQualities, id: \.self) { item in
                        Text(qualityLabel(item)).tag(item)
                    }
                } label: {
                    SettingsLabel(title: L("Qualité par défaut"), icon: "sparkles.tv.fill", color: .teal)
                }
                .pickerStyle(.navigationLink)
                Picker(selection: $maxParallel) {
                    ForEach(1...4, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                } label: {
                    SettingsLabel(title: L("Simultanés"), icon: "square.stack.3d.down.right.fill", color: .brand)
                }
                Toggle(isOn: $saveToPhotos) {
                    SettingsLabel(title: L("Ajouter à l'app Photos"), icon: "photo.fill", color: .pink)
                }
            }
            Section {
                SettingsLink(page: .downloadsWhen)
                SettingsLink(page: .budget)
                SettingsLink(page: .downloadsMore)
            }
        }
    }
}

private struct DownloadTimeSettings: View {
    @AppStorage("downloadWifiOnly") private var wifiOnly = false
    @AppStorage("downloadChargeOnly") private var chargeOnly = false
    @AppStorage("downloadNightOnly") private var nightOnly = false

    var body: some View {
        SettingsForm(page: .downloadsWhen) {
            Section {
                Toggle(isOn: $wifiOnly) {
                    SettingsLabel(title: L("Télécharger seulement en Wi-Fi"), icon: "wifi.circle.fill", color: .blue)
                }
                Toggle(isOn: $chargeOnly) {
                    SettingsLabel(title: L("Seulement en charge"), icon: "battery.100.bolt", color: .green)
                }
                Toggle(isOn: $nightOnly) {
                    SettingsLabel(title: L("Seulement la nuit (22 h – 7 h)"), icon: "moon.stars.fill", color: .indigo)
                }
            } footer: {
                Text(L("Les téléchargements attendent dans la file, puis partent tout seuls dès que c'est possible."))
            }
        }
    }
}

private struct DownloadMoreSettings: View {
    @AppStorage("allowAV1") private var allowAV1 = true
    @AppStorage("audioLanguage") private var audioLanguage = "original"
    @AppStorage("skipDuplicates") private var skipDuplicates = true
    @AppStorage("cleanTitles") private var cleanTitles = true
    @AppStorage("autoRetry") private var autoRetry = true
    @AppStorage("keepAwake") private var keepAwake = true

    var body: some View {
        SettingsForm(page: .downloadsMore) {
            Section {
                Picker(selection: $audioLanguage) {
                    Text(L("Voix d'origine")).tag("original")
                    ForEach(["fr", "en", "es", "pt", "de", "it", "ar"], id: \.self) { code in
                        Text(Lang.locale.localizedString(forLanguageCode: code)?.capitalized ?? code).tag(code)
                    }
                } label: {
                    SettingsLabel(title: L("Langue du son"), icon: "waveform.badge.mic", color: .teal)
                }
                if DeviceCodecs.av1Supported {
                    Toggle(isOn: $allowAV1) {
                        SettingsLabel(title: L("Vidéos 2K / 4K (AV1)"), icon: "sparkles.tv.fill", color: .orange)
                    }
                }
            }
            Section {
                Toggle(isOn: $skipDuplicates) {
                    SettingsLabel(title: L("Ignorer les doublons"), icon: "doc.on.doc.fill", color: .gray)
                }
                Toggle(isOn: $cleanTitles) {
                    SettingsLabel(title: L("Noms de fichiers propres"), icon: "textformat", color: .blue)
                }
                Toggle(isOn: $autoRetry) {
                    SettingsLabel(title: L("Nouvelles tentatives"), icon: "arrow.clockwise", color: .green)
                }
                Toggle(isOn: $keepAwake) {
                    SettingsLabel(title: L("Écran toujours allumé"), icon: "sun.max.fill", color: .orange)
                }
            }
        }
    }
}

// MARK: - Lecture

private struct PlaybackSettings: View {
    @AppStorage("backgroundAudio") private var backgroundAudio = true
    @AppStorage("faxelDimPlayerBackground") private var dimPlayerBackground = true
    @AppStorage("faxelBackground") private var playerBackground = "artwork"

    var body: some View {
        SettingsForm(page: .playback) {
            Section {
                SettingsLink(page: .video)
                SettingsLink(page: .audio)
            }
            Section {
                Toggle(isOn: $backgroundAudio) {
                    SettingsLabel(title: L("Écouter l'écran éteint"), icon: "moon.circle.fill", color: .purple)
                }
            }
            Section {
                SettingsLink(page: .playerLook, value: PlayerStyles.backgrounds.first { $0.id == playerBackground }?.name)
                Toggle(isOn: $dimPlayerBackground) {
                    SettingsLabel(title: L("Assombrir le fond"), icon: "circle.lefthalf.filled", color: .gray)
                }
            }
        }
    }
}

private struct VideoSettings: View {
    @AppStorage("autoLandscape") private var autoLandscape = true
    @AppStorage("autoNextVideo") private var autoNextVideo = true
    @AppStorage(SystemSurface.settingKey) private var playerChoice = "cinevo"
    @AppStorage("recallOffer") private var recallOffer = true
    @AppStorage(WatchParty.settingKey) private var watchParty = true
    @AppStorage(VoiceTap.settingKey) private var clearVoice = false
    @AppStorage(FlashGuard.settingKey) private var flashAlert = false
    @AppStorage(HandsFree.settingKey) private var handsFree = false
    @State private var handsProblem: String?

    var body: some View {
        SettingsForm(page: .video) {
            Section {
                Picker(selection: $playerChoice) {
                    Text("Cinevo").tag("cinevo")
                    Text(L("Lecteur système")).tag("system")
                } label: {
                    SettingsLabel(title: L("Lecteur par défaut"), icon: "play.rectangle.fill", color: .blue)
                }
            } footer: {
                Text(L("Le lecteur système a les commandes d'Apple. VLC ne peut pas être ouvert automatiquement par une autre app sur iPhone : dans le lecteur, menu « … », « Ouvrir dans VLC ou une autre app »."))
            }
            Section {
                Toggle(isOn: $autoLandscape) {
                    SettingsLabel(title: L("Vidéos horizontales en paysage"), icon: "rectangle.landscape.rotate", color: .orange)
                }
                Toggle(isOn: $autoNextVideo) {
                    SettingsLabel(title: L("Enchaîner les vidéos"), icon: "forward.end.fill", color: .green)
                }
            }
            Section {
                Toggle(isOn: $recallOffer) {
                    SettingsLabel(title: L("Où en étais-je ?"), icon: "arrow.counterclockwise.circle.fill", color: .indigo)
                }
            } footer: {
                Text(L("Après 3 jours sans regarder une vidéo commencée, un rappel de 30 secondes est proposé. Il n'utilise que des passages déjà vus, trouvés avec les sous-titres ou les chapitres : sans eux, rien n'est proposé."))
            }
            Section {
                Toggle(isOn: $clearVoice) {
                    SettingsLabel(title: L("Voix claire"), icon: "waveform.and.person.filled", color: .teal)
                }
            } footer: {
                Text(L("Dialogues renforcés, sons forts adoucis. Le fichier n'est pas modifié."))
            }
            Section {
                Toggle(isOn: $flashAlert) {
                    SettingsLabel(title: L("Alerte flashs"), icon: "bolt.trianglebadge.exclamationmark.fill", color: .orange)
                }
            } footer: {
                Text(L("Cinevo examine la vidéo pendant la lecture, prévient et assombrit les passages qui clignotent vite. Ce n'est pas une garantie médicale : des passages peuvent être manqués, surtout au début ou après un saut. En cas d'épilepsie photosensible, demandez l'avis d'un médecin."))
            }
            Section {
                Toggle(isOn: $handsFree) {
                    SettingsLabel(title: L("Mains libres"), icon: "mic.fill", color: .red)
                }
                .onChange(of: handsFree) { on in
                    handsProblem = nil
                    guard on else { return HandsFree.shared.stop() }
                    HandsFree.prepare { problem in
                        handsProblem = problem
                        if problem != nil { handsFree = false }
                    }
                }
                if let handsProblem { Label(handsProblem, systemImage: "exclamationmark.triangle").foregroundColor(.orange) }
            } footer: {
                Text(L("Dans le lecteur, dites par exemple : {examples}. Reconnu sur l'appareil, sans Internet, rien n'est enregistré. Le micro n'écoute que pendant une vidéo affichée, et un repère rouge le montre.",
                       ["examples": VoiceOrders.phrases(HandsFree.language).filter { !$0.isEmpty }.prefix(8).map { "« \($0) »" }.joined(separator: ", ")]))
            }
            Section {
                Toggle(isOn: $watchParty) {
                    SettingsLabel(title: L("Séance à deux"), icon: "person.2.fill", color: .pink)
                }
            } footer: {
                Text(L("Dans le lecteur, menu ⋯ : la même vidéo au même instant sur deux appareils du même Wi-Fi."))
            }
            Section { SettingsLink(page: .subtitles) }
        }
    }
}

private struct MusicSettings: View {
    @AppStorage("openPlayer") private var openPlayer = false
    @AppStorage("floatingWindow") private var floatingWindow = true
    @AppStorage("onlineArtwork") private var onlineArtwork = true

    var body: some View {
        SettingsForm(page: .audio) {
            Section {
                Toggle(isOn: $openPlayer) {
                    SettingsLabel(title: L("Ouvrir le lecteur en plein écran"), icon: "music.note", color: .pink)
                }
                Toggle(isOn: $floatingWindow) {
                    SettingsLabel(title: L("Fenêtre flottante hors de l'app"), icon: "pip", color: .pink)
                }
            }
            Section {
                Toggle(isOn: $onlineArtwork) {
                    SettingsLabel(title: L("Pochettes trouvées en ligne"), icon: "photo.on.rectangle.angled", color: .orange)
                }
            } footer: {
                Text(L("Pour les morceaux sans pochette, Cinevo cherche la pochette dans le catalogue public d'iTunes (seuls le titre et l'artiste sont envoyés)."))
            }
        }
    }
}

/// Fonds, « Ma photo », pochettes, visualiseurs et changement automatique.
private struct PlayerLookPage: View {
    @State private var picker: PhotosPickerItem?

    var body: some View {
        PlayerLookSettings(photoItem: $picker)
            .onChange(of: picker) { item in
                savePhoto(item, key: "faxelPlayerPhotoPath", side: 1600) { UserDefaults.standard.set("photo", forKey: "faxelBackground") }
            }
    }
}

// MARK: - Sous-titres

private struct SubtitleSettings: View {
    @AppStorage("autoSubtitles") private var autoSubtitles = true
    @AppStorage("subtitlePoints") private var subtitlePoints = 15.0
    @AppStorage("subtitlePolish") private var subtitlePolish = true

    var body: some View {
        SettingsForm(page: .subtitles) {
            Section {
                Toggle(isOn: $autoSubtitles) {
                    SettingsLabel(title: L("Sous-titres automatiques"), icon: "captions.bubble.fill", color: .blue)
                }
                Toggle(isOn: $subtitlePolish) {
                    SettingsLabel(title: L("Sous-titres soignés"), icon: "text.alignleft", color: .indigo)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SettingsLabel(title: L("Taille des sous-titres"), icon: "textformat.size", color: .indigo)
                        Spacer()
                        Text("\(Int(subtitlePoints))").foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: $subtitlePoints, in: 10...36, step: 1)
                }
                SettingsLink(page: .subtitleStyle)
            }
        }
    }
}

// MARK: - Navigateur

private struct BrowserSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("homePage") private var homePage = "https://www.tiktok.com/"
    @AppStorage("askDownload") private var askDownload = true

    var body: some View {
        SettingsForm(page: .browser) {
            Section {
                SettingsLink(page: .browserHome, value: browserSites.first { $0.link == homePage }?.name)
                Toggle(isOn: $askDownload) {
                    SettingsLabel(title: L("Proposer de télécharger les vidéos lues"), icon: "arrow.down.app.fill", color: .brand)
                }
            }
            Section { SettingsLink(page: .accounts) }
            Section {
                SettingsAction(title: L("Ouvrir le navigateur"), icon: "safari", color: .blue) { model.showBrowser = true }
            }
        }
    }
}

private struct BrowserHomePage: View {
    @AppStorage("homePage") private var homePage = "https://www.tiktok.com/"

    var body: some View { HomePagePicker(selection: $homePage) }
}

private struct AccountSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("useCookies") private var useCookies = true
    @State private var confirming = false

    var body: some View {
        SettingsForm(page: .accounts) {
            Section {
                Toggle(isOn: $useCookies) {
                    SettingsLabel(title: L("Utiliser mes connexions"), icon: "person.crop.circle.badge.checkmark", color: .green)
                }
                SettingsLink(page: .connected)
            } footer: {
                Text(L("Aucun compte n'est obligatoire. Une connexion sert seulement aux vidéos réservées aux personnes connectées."))
            }
            Section {
                SettingsAction(title: L("Oublier les connexions"), icon: "person.crop.circle.badge.xmark", color: .red) { confirming = true }
            }
        }
        .confirmationDialog(L("Se déconnecter de tous les sites ? Il faudra vous reconnecter à chacun."), isPresented: $confirming, titleVisibility: .visible) {
            Button(L("Oublier les connexions"), role: .destructive) { model.forgetCookies() }
            Button(L("Annuler"), role: .cancel) {}
        }
    }
}

// MARK: - Apparence et langue

private struct LookSettings: View {
    @AppStorage("theme") private var theme = "system"
    @AppStorage("language") private var language = "system"
    @AppStorage("faxelAccentHex") private var accentHex = Color.defaultAccentHex
    @AppStorage("faxelAnimations") private var playerAnimations = true

    private struct Accent: Identifiable {
        let id: String
        let name: String
    }

    private static let accents: [Accent] = [
        Accent(id: "0EA5E9", name: "Bleu ciel"), Accent(id: "2563EB", name: "Bleu"),
        Accent(id: "FF2D60", name: "Rose"), Accent(id: "FF9500", name: "Orange"),
        Accent(id: "FFCC00", name: "Jaune"), Accent(id: "34C759", name: "Vert"),
        Accent(id: "00C7BE", name: "Turquoise"), Accent(id: "A855F7", name: "Violet"),
    ]

    var body: some View {
        SettingsForm(page: .look) {
            Section {
                Picker(L("Thème"), selection: $theme) {
                    Text(L("Automatique")).tag("system")
                    Text(L("Clair")).tag("light")
                    Text(L("Sombre")).tag("dark")
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            } header: { Text(L("Thème")) }
            Section {
                HStack(spacing: 0) {
                    ForEach(Self.accents) { accent in
                        Button { accentHex = accent.id } label: {
                            Circle().fill(Color.hex(accent.id)).frame(width: 28, height: 28)
                                .overlay(Circle().stroke(.white, lineWidth: accentHex == accent.id ? 2 : 0).padding(2))
                                .overlay(Circle().stroke(Color.hex(accent.id), lineWidth: accentHex == accent.id ? 2 : 0).padding(-3))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L(accent.name))
                        .accessibilityAddTraits(accentHex == accent.id ? .isSelected : [])
                    }
                }
                Toggle(isOn: $playerAnimations) {
                    SettingsLabel(title: L("Animations"), icon: "sparkles", color: .purple)
                }
            } header: { Text(L("Couleur de l'application")) }
            Section {
                SettingsLink(page: .text)
                SettingsLink(page: .home)
                SettingsLink(page: .icon)
                SettingsLink(page: .name)
            }
            Section {
                Picker(selection: $language) {
                    Text(L("Langue du téléphone")).tag("system")
                    ForEach(Lang.supported, id: \.self) { code in
                        Text(Lang.name(code)).tag(code)
                    }
                } label: {
                    SettingsLabel(title: L("Langue"), icon: "globe", color: .blue)
                }
                .pickerStyle(.navigationLink)
            }
        }
    }
}

private struct TextSettings: View {
    @AppStorage("appFont") private var appFont = AppFont.standard.rawValue

    var body: some View {
        SettingsForm(page: .text) {
            Section {
                Picker(selection: $appFont) {
                    ForEach(AppFont.allCases) { font in
                        Text(font.name).font(font.sample()).tag(font.rawValue)
                    }
                } label: {
                    SettingsLabel(title: L("Police"), icon: "textformat", color: .pink)
                }
                .pickerStyle(.navigationLink)
                FontScaleSlider()
            }
        }
    }
}

private struct HomeSettings: View {
    @AppStorage(Season.switchKey) private var seasonWishes = true
    @AppStorage("homeTitleSize") private var homeTitleSize = 30.0

    var body: some View {
        SettingsForm(page: .home) {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("Taille du titre"))
                        Spacer()
                        Text("\(Int(homeTitleSize))").foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: $homeTitleSize, in: 10...42, step: 1)
                    Text(L("Bonjour,") + " Cinevo")
                        .font(.system(size: CGFloat(homeTitleSize), weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                if homeTitleSize != 30 {
                    Button(L("Rétablir la taille par défaut")) { homeTitleSize = 30 }
                }
            }
            Section { SettingsLink(page: .shortcuts) }
            Section {
                Toggle(L("Vœux des fêtes"), isOn: $seasonWishes)
                    .onChange(of: seasonWishes) { on in if on { SeasonCenter.shared.turnedOn() } }
            } footer: {
                Text(L("Du 24 décembre au 10 janvier : un nouveau message toutes les 5 minutes."))
            }
        }
    }
}

// MARK: - Bibliothèque et stockage

private struct LibrarySettings: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var linked = LinkedFolders.shared
    @State private var importing = false
    @State private var showWifi = false
    @State private var showCleanup = false

    var body: some View {
        SettingsForm(page: .library) {
            Section {
                SettingsAction(title: L("Importer depuis Fichiers"), icon: "square.and.arrow.down.fill", color: .brand) { importing = true }
                SettingsAction(title: L("Transfert Wi-Fi depuis l'ordinateur"), icon: "wifi", color: .blue) { showWifi = true }
                SettingsLink(page: .sources, value: "\(linked.folders.count + 1)")
            } header: { Text(L("Ajouter")) }
            Section {
                SettingsAction(title: L("Actualiser la bibliothèque"), icon: "arrow.clockwise", color: .green) { model.rescan(force: true) }
                SettingsAction(title: L("Nettoyer la bibliothèque"), icon: "sparkles.rectangle.stack.fill", color: .orange) { showCleanup = true }
                SettingsAction(title: L("Ouvrir dans Fichiers"), icon: "folder.fill", color: .blue) { model.openInFiles() }
            } header: { Text(L("Ranger")) }
            Section { SettingsLink(page: .backup) }
        }
        .importer(isPresented: $importing)
        .sheet(isPresented: $showWifi) { WifiTransferView().environmentObject(model) }
        .sheet(isPresented: $showCleanup) { CleanupView().environmentObject(model) }
    }
}

private struct BackupSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmRestore = false

    var body: some View {
        SettingsForm(page: .backup) {
            Section {
                SettingsAction(title: L("Sauvegarder"), icon: "externaldrive.fill", color: .green) { model.backup() }
                SettingsAction(title: L("Restaurer"), icon: "arrow.counterclockwise", color: .orange) { confirmRestore = true }
            } footer: {
                Text(L("La sauvegarde garde la liste de la bibliothèque, les playlists et les réglages de téléchargement. Vos fichiers ne sont pas copiés."))
            }
        }
        .confirmationDialog(L("Restaurer la sauvegarde ?"), isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(L("Restaurer")) { model.restore() }
            Button(L("Annuler"), role: .cancel) {}
        } message: {
            Text(L("La bibliothèque et les playlists actuelles seront remplacées par celles de la sauvegarde."))
        }
    }
}

// MARK: - Confidentialité

private struct PrivacySettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("appLock") private var appLock = false

    var body: some View {
        SettingsForm(page: .privacy) {
            Section {
                Toggle(isOn: $appLock) {
                    SettingsLabel(title: L("Verrouiller Cinevo à l'ouverture"), icon: "faceid", color: .green)
                }
                SettingsAction(title: L("Coffre"), icon: "lock.fill", color: .red) { model.openVault() }
            }
            Section { SettingsLink(page: .accounts) }
        }
    }
}

// MARK: - Aide et à propos

private struct HelpSettings: View {
    var body: some View {
        SettingsForm(page: .help) {
            Section {
                SettingsLink(page: .faq)
                SettingsLink(page: .checkup)
                SettingsLink(page: .changelog)
            }
            Section {
                SettingsLink(page: .rate)
                ShareLink(item: L("J'utilise Cinevo pour garder mes vidéos et musiques hors ligne. Essayez-la !")) {
                    SettingsLabel(title: L("Partager Cinevo"), icon: "square.and.arrow.up", color: .brand)
                }
                .foregroundColor(.primary)
                SettingsLink(page: .apps)
            }
            Section {
                SettingsLink(page: .log)
                SettingsLink(page: .about)
            }
        }
    }
}

// MARK: - Effets des réglages

/// Applique les réglages au moteur et au navigateur dès qu'ils changent, quelle que soit la page ouverte.
struct SettingsEffects: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var browser: BrowserModel
    @AppStorage("maxParallel") private var maxParallel = 2
    @AppStorage("skipDuplicates") private var skipDuplicates = true
    @AppStorage("audioLanguage") private var audioLanguage = "original"
    @AppStorage("cleanTitles") private var cleanTitles = true
    @AppStorage("autoRetry") private var autoRetry = true
    @AppStorage("allowAV1") private var allowAV1 = true
    @AppStorage("useCookies") private var useCookies = true
    @AppStorage("defaultMedia") private var defaultMedia = "video"
    @AppStorage("defaultQuality") private var defaultQuality = "Meilleure"
    @AppStorage("homePage") private var homePage = "https://www.tiktok.com/"
    @AppStorage("floatingWindow") private var floatingWindow = true
    @AppStorage("downloadChargeOnly") private var chargeOnly = false
    @AppStorage("downloadNightOnly") private var nightOnly = false
    @AppStorage("downloadWifiOnly") private var wifiOnly = false

    /// Les réglages du moteur réunis : un seul envoi, quel que soit celui qui change.
    private var engine: String { "\(maxParallel)|\(skipDuplicates)|\(audioLanguage)|\(cleanTitles)|\(autoRetry)|\(allowAV1)" }

    func body(content: Content) -> some View {
        content
            .onChange(of: engine) { _ in model.applyEngineSettings() }
            .onChange(of: useCookies) { enabled in
                model.applyEngineSettings()
                if enabled { browser.exportCookies() }
            }
            .onChange(of: defaultMedia) { value in model.media = value }
            .onChange(of: defaultQuality) { value in
                if model.analysis == nil { model.quality = value }
            }
            .onChange(of: homePage) { link in
                browser.load(link)
                model.showBrowser = true
                model.show(L("Connectez-vous à votre compte si besoin : Cinevo réutilisera cette connexion pour télécharger."), .info)
            }
            .onChange(of: floatingWindow) { _ in FloatingPlayer.shared.applySetting() }
            .onChange(of: "\(wifiOnly)|\(chargeOnly)|\(nightOnly)") { _ in model.applySchedule() }
    }
}
