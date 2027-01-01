import SwiftUI
import UIKit

/// Ligne de « Mon espace » : icône dans un carré teinté, titre, explication en gris.
struct SpaceRow: View {
    let icon: String
    let title: String
    var detail = ""
    var value: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.ui(size: 17, weight: .semibold))
                .foregroundColor(.brand)
                .frame(width: 40, height: 40)
                .background(Color.brand.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(size: 16, weight: .semibold)).foregroundColor(.primary)
                if !detail.isEmpty { Text(detail).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 4)
            if let value { Text(value).font(.ui(size: 14)).foregroundColor(.secondary).lineLimit(1) }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Le profil, en grand : photo, nom, pseudo et bio.
struct SpaceHeader: View {
    @AppStorage("faxelProfileName") private var name = ""
    @AppStorage("profilePseudo") private var pseudo = ""
    @AppStorage("profileBio") private var bio = ""
    var size: CGFloat = 78

    var body: some View {
        HStack(spacing: 16) {
            ProfilePhoto(size: size)
                .overlay(Circle().stroke(Color.brand, lineWidth: 2.5))
            VStack(alignment: .leading, spacing: 3) {
                Text(name.isEmpty ? L("Votre nom") : name).font(.ui(size: 21, weight: .bold)).lineLimit(1)
                if !pseudo.isEmpty { Text("@" + pseudo).font(.ui(size: 14, weight: .medium)).foregroundColor(.brand).lineLimit(1) }
                if !bio.isEmpty { Text(bio).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(3) }
            }
            Spacer(minLength: 0)
        }
    }
}

/// « Mon espace » : tout ce qui est à soi dans Cinevo, sans compte.
struct MySpaceView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var space = MySpace.shared
    @ObservedObject private var account = AccountStore.shared
    @AppStorage("keepHistory") private var keepHistory = true

    var body: some View {
        List {
            Section {
                LiveProfileHeader()
                NavigationLink(value: SettingsPage.profile) {
                    SpaceRow(icon: "pencil", title: L("Modifier le profil"), detail: L("Photo, nom, pseudo, bio"))
                }
            }
            Section {
                NavigationLink(value: SettingsPage.account) {
                    SpaceRow(icon: "person.2.fill", title: L("Compte et amis"),
                             detail: account.profile.map { "@" + $0.handle } ?? L("Les avis de vos amis, avec un compte facultatif"), value: count(account.requests))
                }
            } header: { Text("Cinevo Pro") }
            Section {
                NavigationLink(value: LibraryRoute.favorites) {
                    SpaceRow(icon: "heart.fill", title: L("Favoris"), detail: L("Ce que vous avez aimé"), value: count(model.favorites.count))
                }
                NavigationLink(value: LibraryRoute.playlists) {
                    SpaceRow(icon: "music.note.list", title: L("Mes playlists"), detail: L("Vos listes, dans l'ordre que vous voulez"), value: count(model.playlists.count))
                }
                NavigationLink(value: SettingsPage.history) {
                    SpaceRow(icon: "clock.arrow.circlepath", title: L("Historique de lecture"), detail: L("Ce que vous avez regardé et écouté"))
                }
                NavigationLink(value: SettingsPage.reviews) {
                    SpaceRow(icon: "star.bubble.fill", title: L("Mes notes et avis"), detail: L("Vos étoiles et vos commentaires"), value: count(space.reviews.count))
                }
            } header: { Text(L("Mes contenus")) }
            Section {
                NavigationLink(value: SettingsPage.tv) {
                    SpaceRow(icon: "tv.fill", title: L("Ma TV"), detail: L("Vos chaînes, faites avec votre bibliothèque"))
                }
                NavigationLink(value: SettingsPage.club) {
                    SpaceRow(icon: "trophy.fill", title: L("Jeux et tops"), detail: L("Hit-parade, quiz, bingo du mois, cassette"))
                }
                NavigationLink(value: SettingsPage.ideas) {
                    SpaceRow(icon: "lightbulb.fill", title: L("Idées du moment"), detail: L("Quoi lancer, selon votre temps libre"))
                }
                NavigationLink(value: SettingsPage.discover) {
                    SpaceRow(icon: "sparkles", title: L("Découvertes"), detail: L("Bilan, niveau, succès, défi du jour"))
                }
                NavigationLink(value: SettingsPage.stats) {
                    SpaceRow(icon: "chart.bar.fill", title: L("Mes statistiques"), detail: L("Temps de lecture, série, titres préférés"))
                }
                NavigationLink(value: SettingsPage.card) {
                    SpaceRow(icon: "person.text.rectangle.fill", title: L("Ma carte à partager"), detail: L("Votre profil et vos chiffres en une image"))
                }
            } header: { Text(L("Mes chiffres")) }
            Section {
                Toggle(isOn: $keepHistory) {
                    SpaceRow(icon: "eye.fill", title: L("Garder l'historique de lecture"))
                }
                .tint(.brand)
            } header: { Text(L("Confidentialité")) } footer: {
                Text(L("Sans compte Cinevo Pro, tout reste sur cet appareil. Le Coffre n'apparaît jamais ici."))
            }
            Section {
                NavigationLink(value: SettingsPage.faq) {
                    SpaceRow(icon: "questionmark.circle.fill", title: L("Centre d'aide"), detail: L("Les réponses aux questions fréquentes"))
                }
                NavigationLink(value: SettingsPage.rate) {
                    SpaceRow(icon: "bubble.left.and.bubble.right.fill", title: L("Donner mon avis"), detail: L("Une idée, un problème ? On lit tout"))
                }
                NavigationLink(value: SettingsPage.about) {
                    SpaceRow(icon: "info.circle.fill", title: L("À propos"), detail: L("Version, liens et informations légales"))
                }
            } header: { Text(L("Aide")) }
        }
        .buttonStyle(.plain)
        .dockClearance()
        .onAppear {
            account.restore()
            InsightCenter.shared.refresh()
        }
        .navigationTitle(L("Mon espace"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func count(_ n: Int) -> String? { n > 0 ? "\(n)" : nil }
}

// MARK: - Historique

struct PlayHistoryView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var space = MySpace.shared
    @State private var filter = 0
    @State private var confirm = false

    private struct Day: Identifiable {
        let id: Date
        let events: [PlayJournal.Event]
    }

    private var days: [Day] {
        _ = space.revision
        let calendar = Calendar.current
        let events = space.journal.events.filter { $0.seconds >= 8 && (filter == 0 || $0.video == (filter == 1)) }
        let groups = Dictionary(grouping: events) { calendar.startOfDay(for: Date(timeIntervalSince1970: $0.start)) }
        return groups.keys.sorted(by: >).map { Day(id: $0, events: groups[$0] ?? []) }
    }

    var body: some View {
        let days = days
        List {
            Section {
                Picker("", selection: $filter) {
                    Text(L("Tout")).tag(0)
                    Text(L("Vidéos")).tag(1)
                    Text(L("Musique")).tag(2)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if days.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath", title: L("Rien pour l'instant"), subtitle: L("Ce que vous regardez et écoutez apparaîtra ici."))
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            ForEach(days) { day in
                Section {
                    ForEach(day.events) { event in row(event) }
                        .onDelete { places in places.map { day.events[$0] }.forEach(space.forget) }
                } header: {
                    Text(day.id.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: Lang.code))))
                }
            }
        }
        .dockClearance()
        .navigationTitle(L("Historique de lecture"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !space.journal.events.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(role: .destructive) { confirm = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel(L("Tout effacer"))
                }
            }
        }
        .confirmationDialog(L("Effacer tout l'historique et les statistiques ?"), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Tout effacer"), role: .destructive) { space.clearJournal() }
            Button(L("Annuler"), role: .cancel) {}
        }
    }

    private func row(_ event: PlayJournal.Event) -> some View {
        let track = model.track(path: MySpace.path(event.path))
        return Button {
            if let track { model.play([track], start: 0) } else { model.show(L("Ce fichier n'est plus dans la bibliothèque."), .info) }
        } label: {
            HStack(spacing: 12) {
                if let track {
                    TrackArtwork(track: track, width: event.video ? 74 : 44, height: 44)
                } else {
                    Artwork(url: nil, seed: event.path, icon: event.video ? "film" : "music.note", width: event.video ? 74 : 44, height: 44, radius: 8)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).font(.ui(size: 15, weight: .medium)).foregroundColor(track == nil ? .secondary : .primary).lineLimit(2)
                    Text(Date(timeIntervalSince1970: event.start).formatted(date: .omitted, time: .shortened) + " · " + Fmt.spent(event.seconds))
                        .font(.ui(size: 12)).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Notes et avis

struct Stars: View {
    let value: Int
    var size: CGFloat = 14
    var pick: ((Int) -> Void)?

    var body: some View {
        HStack(spacing: size * 0.35) {
            ForEach(1...5, id: \.self) { n in
                let star = Image(systemName: n <= value ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundColor(n <= value ? .yellow : .secondary)
                if let pick {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        pick(n == value ? 0 : n)
                    } label: { star }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("{n} étoile(s)", ["n": "\(n)"]))
                } else {
                    star
                }
            }
        }
    }
}

struct ReviewsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var space = MySpace.shared
    @State private var choosing = false
    @State private var search = ""

    private var list: [(key: String, value: MySpace.Review)] { space.reviews.sorted { $0.value.date > $1.value.date } }

    var body: some View {
        List {
            if space.reviews.isEmpty {
                EmptyState(icon: "star.bubble", title: L("Aucune note pour l'instant"), subtitle: L("Notez une vidéo ou un morceau : vos avis restent sur cet appareil."))
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            ForEach(list, id: \.key) { item in
                let track = model.track(path: MySpace.path(item.key))
                Button {
                    if let track { ReviewCenter.shared.track = track } else { model.show(L("Ce fichier n'est plus dans la bibliothèque."), .info) }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        if let track {
                            TrackArtwork(track: track, width: track.isAudio ? 44 : 74, height: 44)
                        } else {
                            Artwork(url: nil, seed: item.key, icon: "star.fill", width: 44, height: 44, radius: 8)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.value.title).font(.ui(size: 15, weight: .semibold)).foregroundColor(.primary).lineLimit(2)
                            if item.value.stars > 0 { Stars(value: item.value.stars, size: 12) }
                            if !item.value.text.isEmpty { Text(item.value.text).font(.ui(size: 14)).foregroundColor(.secondary).lineLimit(4) }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(L("Supprimer"), role: .destructive) { space.removeReview(item.key) }
                }
            }
        }
        .dockClearance()
        .navigationTitle(L("Mes notes et avis"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { choosing = true } label: { Image(systemName: "plus") }.accessibilityLabel(L("Noter une vidéo ou un morceau"))
            }
        }
        .sheet(isPresented: $choosing) { chooser }
    }

    private var chooser: some View {
        let found = model.recentlyAdded.filter { Find(search).hits($0.title, $0.uploader) }
        return NavigationStack {
            List(found.prefix(200)) { track in
                Button {
                    choosing = false
                    // La fenêtre de la note s'ouvre quand celle-ci est refermée.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ReviewCenter.shared.track = track }
                } label: {
                    HStack(spacing: 12) {
                        TrackArtwork(track: track, width: track.isAudio ? 44 : 74, height: 44)
                        Text(track.title).font(.ui(size: 15)).foregroundColor(.primary).lineLimit(2)
                    }
                }
            }
            .topSearch($search, L("Rechercher"))
            .navigationTitle(L("Noter une vidéo ou un morceau"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Fermer")) { choosing = false } } }
        }
    }
}

/// « Ma note » : étoiles et commentaire.
struct ReviewEditor: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var stars = 0
    @State private var text = ""
    @State private var share = false
    @ObservedObject private var account = AccountStore.shared
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        TrackArtwork(track: track, width: track.isAudio ? 60 : 100, height: 60)
                        Text(track.title).font(.ui(size: 16, weight: .semibold)).lineLimit(3)
                    }
                    HStack { Spacer(); Stars(value: stars, size: 32) { stars = $0 }; Spacer() }.padding(.vertical, 8)
                }
                Section {
                    TextField(L("Ce que vous en avez pensé…"), text: $text, axis: .vertical)
                        .lineLimit(4...10)
                        .onChange(of: text) { value in if value.count > 1000 { text = String(value.prefix(1000)) } }
                } footer: { Text("\(text.count)/1000 · " + (share ? L("Vos amis verront votre avis.") : L("Votre avis reste sur cet appareil."))) }
                if account.profile != nil && !track.path.contains("/.coffre/") {
                    Toggle(L("Partager avec mes amis"), isOn: $share).tint(.brand)
                }
                if MySpace.shared.review(track) != nil {
                    Button(L("Retirer ma note"), role: .destructive) {
                        MySpace.shared.setReview(track, stars: 0, text: "")
                        dismiss()
                    }
                }
            }
            .navigationTitle(L("Ma note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Enregistrer")) {
                        MySpace.shared.setReview(track, stars: stars, text: text)
                        if share {
                            account.share(title: track.title, video: !track.isAudio, stars: stars, text: text) { message in
                                model.show(message ?? L("Avis partagé avec vos amis."), message == nil ? .ok : .info)
                            }
                        }
                        dismiss()
                    }
                    .disabled(stars == 0 && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            account.restore()
            guard let known = MySpace.shared.review(track) else { return }
            stars = known.stars
            text = known.text
        }
    }
}

private struct ReviewPresenter: ViewModifier {
    @ObservedObject private var center = ReviewCenter.shared

    func body(content: Content) -> some View {
        content.sheet(item: $center.track) { ReviewEditor(track: $0) }
    }
}

extension View {
    func reviewEditor() -> some View { modifier(ReviewPresenter()) }
}

// MARK: - Statistiques

struct MyStatsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var space = MySpace.shared

    var body: some View {
        let _ = space.revision
        let journal = space.journal
        let recent = space.recentDays(7)
        let week = recent.map { journal.days[$0]?.total ?? 0 }
        let streak = journal.streak(space.recentDays(366))
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    tile("hourglass", Fmt.spent(journal.video + journal.audio), L("de lecture en tout"))
                    tile("calendar", Fmt.spent(week.reduce(0, +)), L("ces 7 derniers jours"))
                    tile("flame.fill", L("{n} jour(s)", ["n": "\(streak)"]), L("d'affilée"))
                    tile("star.fill", space.reviews.isEmpty ? "—" : String(format: "%.1f/5", average), L("note moyenne donnée"))
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section { bars(recent, week) } header: { Text(L("Cette semaine")) }
            tops(journal.top(5, video: true), L("Vidéos les plus regardées"))
            tops(journal.top(5, video: false), L("Morceaux les plus écoutés"))
            Section {
                NavigationLink(value: SettingsPage.card) {
                    SpaceRow(icon: "person.text.rectangle.fill", title: L("Ma carte à partager"), detail: L("Votre profil et vos chiffres en une image"))
                }
            }
        }
        .dockClearance()
        .navigationTitle(L("Mes statistiques"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var average: Double {
        let stars = space.reviews.values.map(\.stars).filter { $0 > 0 }
        return stars.isEmpty ? 0 : Double(stars.reduce(0, +)) / Double(stars.count)
    }

    private func tile(_ icon: String, _ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon).font(.ui(size: 17, weight: .semibold)).foregroundColor(.brand)
            Text(value).font(.ui(size: 21, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func bars(_ days: [String], _ values: [Double]) -> some View {
        let most = max(values.max() ?? 0, 60)
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(zip(days, values)).reversed(), id: \.0) { day, value in
                VStack(spacing: 6) {
                    Text(value >= 60 ? "\(Int(value / 60))" : "").font(.ui(size: 10)).foregroundColor(.secondary)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(value > 0 ? Color.brand : Color(.tertiarySystemFill))
                        .frame(height: max(5, 90 * value / most))
                    Text(letter(day)).font(.ui(size: 11, weight: .medium)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(letter(day) + " : " + Fmt.spent(value))
            }
        }
        .frame(height: 130, alignment: .bottom)
        .padding(.vertical, 6)
    }

    private func letter(_ day: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        guard let date = format.date(from: day) else { return "" }
        return date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: Lang.code)))
    }

    @ViewBuilder
    private func tops(_ list: [(path: String, title: String, seconds: Double)], _ title: String) -> some View {
        if !list.isEmpty {
            Section {
                ForEach(Array(list.enumerated()), id: \.element.path) { k, item in
                    HStack(spacing: 12) {
                        Text("\(k + 1)").font(.ui(size: 17, weight: .bold)).foregroundColor(.brand).frame(width: 22)
                        Text(item.title).font(.ui(size: 15)).lineLimit(2)
                        Spacer(minLength: 6)
                        Text(Fmt.spent(item.seconds)).font(.ui(size: 13)).foregroundColor(.secondary)
                    }
                }
            } header: { Text(title) }
        }
    }
}

// MARK: - Carte à partager

struct ShareCardView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("faxelProfileName") private var name = ""
    @AppStorage("profilePseudo") private var pseudo = ""
    @AppStorage("profileBio") private var bio = ""
    @AppStorage("faxelProfilePhotoPath") private var photo = ""
    @AppStorage("cardTitles") private var showTitles = false
    @State private var image: UIImage?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(L("Ma carte Cinevo"), image: Image(uiImage: image))) {
                        Label(L("Partager ma carte"), systemImage: "square.and.arrow.up")
                            .font(.ui(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.brand)
                } else {
                    ProgressView().padding(.vertical, 80)
                }
                Toggle(L("Montrer mon titre préféré"), isOn: $showTitles).tint(.brand)
                Text(L("Rien n'est envoyé tant que vous ne partagez pas l'image."))
                    .font(.ui(size: 13)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
        }
        .dockClearance()
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("Ma carte à partager"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: name + pseudo + bio + photo + "\(showTitles)") { await draw() }
    }

    @MainActor private func draw() {
        let journal = MySpace.shared.journal
        let card = ShareCard(name: name, pseudo: pseudo, bio: bio, photo: storedPhoto(photo),
                             figures: [(Fmt.spent(journal.video + journal.audio), L("de lecture en tout")),
                                       ("\(model.videos.count)", L("vidéos")), ("\(model.songs.count)", L("morceaux")),
                                       (L("{n} jour(s)", ["n": "\(journal.streak(MySpace.shared.recentDays(366)))"]), L("d'affilée"))],
                             favorite: showTitles ? journal.top(1).first?.title : nil)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        image = renderer.uiImage
    }
}

/// L'image partagée : taille fixe, lisible dans une conversation.
private struct ShareCard: View {
    let name: String
    let pseudo: String
    let bio: String
    let photo: UIImage?
    let figures: [(String, String)]
    let favorite: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Group {
                    if let photo { Image(uiImage: photo).resizable().scaledToFill() } else {
                        Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundColor(.white.opacity(0.8))
                    }
                }
                .frame(width: 76, height: 76)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 2.5))
                VStack(alignment: .leading, spacing: 3) {
                    Text(name.isEmpty ? "Cinevo" : name).font(.system(size: 24, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                    if !pseudo.isEmpty { Text("@" + pseudo).font(.system(size: 14, weight: .semibold)).opacity(0.85) }
                }
                Spacer(minLength: 0)
            }
            if !bio.isEmpty { Text(bio).font(.system(size: 14)).opacity(0.9).lineLimit(3) }
            HStack(spacing: 10) { figure(0); figure(3) }
            HStack(spacing: 10) { figure(1); figure(2) }
            if let favorite {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Mon titre préféré")).font(.system(size: 12, weight: .semibold)).opacity(0.8)
                    Text(favorite).font(.system(size: 16, weight: .bold)).lineLimit(2)
                }
            }
            HStack(spacing: 8) {
                Image("AppCinevo").resizable().scaledToFit().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 6))
                Text("Cinevo · github.com/Faxelh/Cinevo").font(.system(size: 12, weight: .medium)).opacity(0.85)
            }
        }
        .foregroundColor(.white)
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(LinearGradient(colors: [Color.brand, Color(red: 0.05, green: 0.07, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func figure(_ k: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(figures[k].0).font(.system(size: 19, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
            Text(figures[k].1).font(.system(size: 12)).opacity(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
