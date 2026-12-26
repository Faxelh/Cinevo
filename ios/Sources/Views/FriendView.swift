import SwiftUI

/// Accord pour montrer ses tops, et accès à « ce que mes amis voient ».
struct TopsConsent: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var busy = false
    @State private var preview = false

    var body: some View {
        Section {
            Toggle(L("Montrer mes tops à mes amis"), isOn: Binding(get: { store.shareTop }, set: change)).tint(.brand).disabled(busy)
            if store.shareTop, store.profile != nil { Button(L("Voir ce que mes amis voient")) { preview = true } }
        } footer: {
            Text(L("Vos amis verront vos titres les plus écoutés et regardés des 30 derniers jours, et le temps passé. Jamais le Coffre, les fichiers ni les liens. Vous pouvez arrêter quand vous voulez : tout est effacé du serveur."))
        }
        .sheet(isPresented: $preview) {
            if let me = store.profile { FriendView(id: me.id, name: me.name).environmentObject(model) }
        }
    }

    private func change(_ on: Bool) {
        busy = true
        store.setShareTop(on) { message in
            busy = false
            error = message
        }
    }
}

/// En haut du fil : le top de la semaine entre amis, ou l'invitation à montrer le sien.
struct FriendsWeek: View {
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?

    var body: some View {
        if !store.weekTop.isEmpty {
            Section(L("Top de la semaine")) {
                ForEach(Array(store.weekTop.prefix(5).enumerated()), id: \.element.id) { index, item in
                    TopRow(rank: index + 1, item: item, detail: item.names.joined(separator: ", "))
                }
            }
        }
        if !store.shareTop { TopsConsent(error: $error) }
    }
}

/// Un titre classé ; la loupe le cherche en ligne pour l'ajouter chez soi.
struct TopRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let rank: Int
    let item: TopTitle
    let detail: String
    var inSheet = false

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.system(size: 20, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundColor(rank == 1 ? .brand : .secondary).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.ui(size: 15, weight: .semibold)).lineLimit(2)
                Text(detail).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: find) {
                Image(systemName: "magnifyingglass").frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundColor(.brand)
            .accessibilityLabel(L("Chercher dans Cinevo"))
        }
    }

    private func find() {
        UserDefaults.standard.set(item.title, forKey: "searchQuery")
        model.searchOnline(item.title)
        if inSheet { dismiss() }
        // La fenêtre de l'ami se referme avant que la recherche s'ouvre.
        DispatchQueue.main.asyncAfter(deadline: .now() + (inSheet ? 0.6 : 0)) { model.showSearch = true }
    }
}

/// La page d'un ami : goûts en commun, activité de la semaine, titres préférés.
struct FriendView: View {
    let id: String
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var taste: FriendTaste?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let taste { page(taste) } else {
                    HStack {
                        Spacer()
                        if let error { Text(error).foregroundColor(.orange) } else { ProgressView() }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("OK")) { dismiss() } } }
        }
        .onAppear {
            AccountStore.shared.taste(of: id) { found, message in
                taste = found
                error = message
            }
        }
    }

    @ViewBuilder
    private func page(_ taste: FriendTaste) -> some View {
        Section {
            VStack(spacing: 8) {
                ZStack {
                    if let match = taste.match {
                        Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 6)
                        Circle().trim(from: 0, to: CGFloat(match) / 100)
                            .stroke(Color.brand, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    MemberPhoto(member: taste.member, size: 92)
                }
                .frame(width: 112, height: 112)
                Text("@" + taste.member.handle).foregroundColor(.secondary)
                if !taste.member.bio.isEmpty { Text(taste.member.bio).font(.ui(size: 15)).multilineTextAlignment(.center) }
                if let match = taste.match {
                    Text(L("{n} % de goûts en commun", ["n": "\(match)"])).font(.ui(size: 16, weight: .bold)).foregroundColor(.brand)
                }
                if let since = taste.since {
                    Text(L("Amis depuis le {date}", ["date": since.formatted(.dateTime.day().month(.wide).year().locale(Lang.locale))]))
                        .font(.ui(size: 13)).foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
        if !taste.share {
            Section { Text(L("{name} ne montre pas encore ses tops. Cela s'active dans Cinevo Pro, onglet Compte.", ["name": taste.member.name])).foregroundColor(.secondary) }
        } else if taste.songs.isEmpty && taste.videos.isEmpty {
            Section { Text(L("Rien d'écouté ces 30 derniers jours.")).foregroundColor(.secondary) }
        } else {
            Section(L("30 derniers jours")) {
                if taste.audio > 0 { LabeledContent { Text(Fmt.spent(taste.audio)) } label: { Label(L("Musique"), systemImage: "music.note") } }
                if taste.video > 0 { LabeledContent { Text(Fmt.spent(taste.video)) } label: { Label(L("Vidéos"), systemImage: "play.rectangle.fill") } }
                week(taste.days)
            }
            if !taste.common.isEmpty {
                Section(L("Vous aimez tous les deux")) { ForEach(taste.common, id: \.self) { Label($0, systemImage: "heart.fill").foregroundColor(.brand) } }
            }
            titles(L("Les plus écoutés"), taste.songs)
            titles(L("Les plus regardés"), taste.videos)
        }
    }

    @ViewBuilder
    private func titles(_ name: String, _ items: [TopTitle]) -> some View {
        if !items.isEmpty {
            Section(name) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    TopRow(rank: index + 1, item: item, detail: Fmt.spent(item.seconds) + " · " + L("{n} fois", ["n": "\(item.plays)"]), inSheet: true)
                }
            }
        }
    }

    /// Les sept derniers jours, aujourd'hui à droite.
    private func week(_ days: [Double]) -> some View {
        let most = max(1, days.max() ?? 1)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, seconds in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(index == days.count - 1 ? Color.brand : Color.brand.opacity(0.4))
                    .frame(height: max(4, 54 * seconds / most))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 58, alignment: .bottom)
        .accessibilityLabel(L("7 derniers jours") + " : " + Fmt.spent(days.reduce(0, +)))
    }
}
