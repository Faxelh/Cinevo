import SwiftUI

// Le fil d'amis : tout ce que l'on peut faire d'un avis (mêmes écrans que sur Android et Windows).

/// Capsule qui se touche, pour les petits choix du fil.
private struct FeedTag: View {
    let text: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { FeedTagLabel(text: text, on: on) }.buttonStyle(.plain)
    }
}

private struct FeedTagLabel: View {
    let text: String
    var on = false

    var body: some View {
        Text(text).font(.ui(size: 13, weight: .medium)).lineLimit(1)
            .foregroundColor(on ? .white : .primary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(on ? Color.brand : Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Tout, avis, activité, moi.
struct FeedFilter: View {
    @Binding var chosen: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([("all", "Tout"), ("review", "Avis"), ("activity", "Activité"), ("mine", "Moi")], id: \.0) { item in
                    FeedTag(text: L(item.1), on: chosen == item.0) { chosen = item.0 }
                }
            }
        }
    }
}

/// Titres repérés chez ses amis, gardés sur l'iPhone.
struct LaterSection: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = AccountStore.shared

    var body: some View {
        if !store.later.isEmpty {
            Section(L("À découvrir")) {
                ForEach(store.later.prefix(8), id: \.self) { title in
                    HStack(spacing: 6) {
                        Text(title).font(.ui(size: 15)).lineLimit(2)
                        Spacer(minLength: 4)
                        Button { searchTitle(title, model) } label: { Image(systemName: "magnifyingglass").frame(width: 38, height: 38).contentShape(Rectangle()) }
                            .foregroundColor(.brand).accessibilityLabel(L("Chercher dans Cinevo"))
                        Button { store.keep(title, false) } label: { Image(systemName: "checkmark").frame(width: 38, height: 38).contentShape(Rectangle()) }
                            .foregroundColor(.secondary).accessibilityLabel(L("Supprimer"))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Cherche un titre en ligne, pour l'ajouter chez soi.
func searchTitle(_ title: String, _ model: AppModel) {
    UserDefaults.standard.set(title, forKey: "searchQuery")
    model.searchOnline(title)
    model.showSearch = true
}

/// Ce que ses amis ont fait de ses avis depuis la dernière visite.
struct NewsSection: View {
    @ObservedObject private var store = AccountStore.shared

    var body: some View {
        if !store.freshNews.isEmpty {
            Section(L("Du nouveau sur vos avis")) {
                ForEach(store.freshNews.prefix(6)) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.kind == "comment" ? L("{name} a répondu : {text}", ["name": item.name, "text": item.text])
                            : (reactionKinds.first { $0.id == item.kind }?.emoji ?? "") + "  " + item.name)
                            .font(.ui(size: 15, weight: .semibold))
                        Text(item.title).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                    }
                }
            }
        }
    }
}

/// « On regarde quoi ce soir ? » : les sondages de la semaine.
struct PollsSection: View {
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var asking = false

    var body: some View {
        if store.social {
            ForEach(store.polls) { poll in
                Section { card(poll) }
            }
            Section {
                Button { asking = true } label: { Label(L("Demander à mes amis quoi regarder"), systemImage: "chart.bar.xaxis") }
                    .sheet(isPresented: $asking) { PollSheet() }
            }
        }
    }

    @ViewBuilder private func card(_ poll: FriendPoll) -> some View {
        let total = poll.counts.reduce(0, +)
        HStack(spacing: 10) {
            MemberPhoto(member: poll.author, size: 34)
            Text(poll.question).font(.ui(size: 16, weight: .bold))
        }
        .swipeActions {
            if poll.mine { Button(L("Supprimer"), role: .destructive) { store.removePoll(poll.id) { error = $0 } } }
        }
        ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
            let count = poll.counts.indices.contains(index) ? poll.counts[index] : 0
            let share = total > 0 && poll.choice != nil ? Double(count) / Double(total) : 0
            Button { store.vote(poll.id, index) { error = $0 } } label: {
                HStack {
                    if poll.choice == index { Image(systemName: "checkmark").font(.ui(size: 13, weight: .bold)).foregroundColor(.brand) }
                    Text(option).font(.ui(size: 15)).multilineTextAlignment(.leading)
                    Spacer()
                    if poll.choice != nil { Text("\(Int((share * 100).rounded())) %").font(.ui(size: 14)).foregroundColor(.secondary) }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(alignment: .leading) {
                    GeometryReader { box in Color.brand.opacity(0.24).frame(width: box.size.width * share) }
                }
                .background(Color(.tertiarySystemFill))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowSeparator(.hidden)
        }
        Text(L("{n} vote(s)", ["n": "\(total)"])).font(.ui(size: 12)).foregroundColor(.secondary)
    }
}

private struct PollSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var question = L("On regarde quoi ce soir ?")
    @State private var choices: [String] = (0..<4).map { index in
        let later = AccountStore.shared.later
        return later.indices.contains(index) ? String(later[index].prefix(80)) : ""
    }
    @State private var error: String?
    @State private var busy = false

    private var ready: [String] { choices.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("On regarde quoi ce soir ?"), text: $question)
                        .onChange(of: question) { value in if value.count > 120 { question = String(value.prefix(120)) } }
                }
                Section {
                    ForEach(choices.indices, id: \.self) { index in
                        TextField(L("Choix {n}", ["n": "\(index + 1)"]), text: $choices[index])
                    }
                    if let error { Text(error).foregroundColor(.orange) }
                } footer: { Text(L("Vos amis votent pendant une semaine. Ils voient les totaux, pas les noms.")) }
            }
            .navigationTitle(L("Nouveau sondage"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Envoyer")) {
                        busy = true
                        AccountStore.shared.ask(question, ready) { message in
                            busy = false
                            error = message
                            if message == nil { dismiss() }
                        }
                    }
                    .disabled(busy || ready.count < 2 || question.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Chercher, garder, conseiller.
struct PostTools: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = AccountStore.shared
    let post: FriendPost
    @Binding var error: String?

    var body: some View {
        let kept = store.later.contains(post.title)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FeedTag(text: L("Chercher")) { searchTitle(post.title, model) }
                FeedTag(text: (kept ? "✓ " : "＋ ") + L("À découvrir"), on: kept) { store.keep(post.title, !kept) }
                if store.social && !store.friends.isEmpty {
                    Menu {
                        ForEach(store.friends) { friend in
                            Button(friend.name) {
                                store.advise(friend.id, title: post.title, video: post.video, note: "") { message in
                                    error = message
                                    if message == nil { model.show(L("Titre conseillé."), .ok) }
                                }
                            }
                        }
                    } label: { FeedTagLabel(text: L("Conseiller")) }
                }
            }
        }
        .padding(.top, 3)
    }
}

/// Les réponses à un avis, et de quoi répondre.
struct RepliesView: View {
    @ObservedObject private var store = AccountStore.shared
    let post: String
    @Binding var error: String?
    @State private var open = false
    @State private var text = ""

    var body: some View {
        if store.social {
            let all = store.replies[post] ?? []
            VStack(alignment: .leading, spacing: 6) {
                ForEach(open ? all : Array(all.suffix(2))) { reply in
                    HStack(alignment: .top, spacing: 6) {
                        (Text(reply.mine ? L("Vous") : reply.name).font(.ui(size: 14, weight: .semibold)) + Text(" : " + reply.text).font(.ui(size: 14)))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if reply.canDelete {
                            Button { store.removeReply(reply.id) { error = $0 } } label: {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(.secondary).frame(width: 30, height: 26).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel(L("Supprimer"))
                        }
                    }
                }
                if !open && all.count > 2 { FeedTag(text: L("Voir les {n} réponses", ["n": "\(all.count)"])) { open = true } }
                HStack(spacing: 6) {
                    TextField(L("Répondre…"), text: $text, axis: .vertical).font(.ui(size: 14)).lineLimit(1...4).submitLabel(.send)
                        .onChange(of: text) { value in
                            // Un champ sur plusieurs lignes : « Envoyer » du clavier arrive comme un retour à la ligne.
                            if value.hasSuffix("\n") { text = String(value.dropLast()); send() } else if value.count > 300 { text = String(value.prefix(300)) }
                        }
                    if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button(action: send) { Image(systemName: "paperplane.fill").foregroundColor(.brand).frame(width: 34, height: 30).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel(L("Envoyer"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .padding(.top, 3)
        }
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        text = ""
        open = true
        store.reply(post, words) { message in
            error = message
            if message != nil && text.isEmpty { text = words }
        }
    }
}

/// Changer les étoiles ou le texte d'un avis déjà partagé.
struct ReviewSheet: View {
    let post: FriendPost
    @Environment(\.dismiss) private var dismiss
    @State private var stars = 0
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(post.title) {
                    Stars(value: stars, size: 28) { stars = $0 }.padding(.vertical, 4)
                    TextField(L("Quelques mots (facultatif)"), text: $text, axis: .vertical).lineLimit(3...8)
                        .onChange(of: text) { value in if value.count > 500 { text = String(value.prefix(500)) } }
                    if let error { Text(error).foregroundColor(.orange) }
                }
            }
            .navigationTitle(L("Modifier mon avis"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Enregistrer")) {
                        AccountStore.shared.share(title: post.title, video: post.video, stars: stars, text: text.trimmingCharacters(in: .whitespacesAndNewlines)) { message in
                            error = message
                            guard message == nil else { return }
                            AccountStore.shared.loadFeed()
                            AccountStore.shared.loadSocial()
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                stars = post.stars
                text = post.text
            }
        }
    }
}
