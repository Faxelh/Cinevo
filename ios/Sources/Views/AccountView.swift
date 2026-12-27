import SwiftUI

/// Cinevo Pro : compte facultatif, amis et leurs avis.
struct AccountView: View {
    @ObservedObject private var store = AccountStore.shared
    @State private var tab = 0
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        Group {
            if !store.signed {
                AccountSignIn()
            } else if store.profile != nil {
                List {
                    Section {
                        Picker("", selection: $tab) {
                            Text(L("Fil")).tag(0)
                            Text(store.requests > 0 ? L("Amis") + " (\(store.requests))" : L("Amis")).tag(1)
                            Text(L("Compte")).tag(2)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    if let error { AccountNotice(text: error, bad: true) }
                    switch tab {
                    case 0: AccountFeed(error: $error)
                    case 1: AccountFriends(error: $error)
                    default: AccountSettings(error: $error)
                    }
                }
                .refreshable { refresh() }
            } else if store.loaded {
                Form { AccountProfileForm() }
            } else {
                VStack(spacing: 16) {
                    if let error {
                        Text(error).multilineTextAlignment(.center)
                        Button(L("Réessayer")) { refresh() }.buttonStyle(.borderedProminent)
                        Button(L("Se déconnecter")) { store.call("logout") }
                    } else {
                        ProgressView()
                    }
                }
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .dockClearance()
        .navigationTitle("Cinevo Pro")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onChange(of: store.profile?.id) { id in if id != nil { load() } }
    }

    private func refresh() {
        guard store.signed, !loading else { return }
        loading = true
        store.restore { message in
            loading = false
            error = message
            if message == nil { load() }
        }
    }

    private func load() {
        guard store.profile != nil else { return }
        store.shareRecent()
        store.loadFriends { if let message = $0 { error = message } }
        store.loadFeed { if let message = $0 { error = message } }
        store.loadCircle { if let message = $0 { error = message } }
        store.loadSocial()
    }
}

private struct AccountNotice: View {
    let text: String
    var bad = false

    var body: some View {
        Label(text, systemImage: bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.ui(size: 14))
            .foregroundColor(bad ? .orange : .green)
    }
}

// MARK: - Connexion

private struct AccountSignIn: View {
    @ObservedObject private var store = AccountStore.shared
    @State private var creating = false
    @State private var email = ""
    @State private var password = ""
    @State private var agreed = false
    @State private var busy = false
    @State private var notice: String?
    @State private var error: String?
    /// « confirm » (inscription) ou « reset » (mot de passe oublié) : on attend le lien reçu par e-mail.
    @State private var step = ""
    @State private var proof = ""
    @State private var fresh = ""

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "person.2.circle.fill").font(.system(size: 54)).foregroundColor(.brand)
                    Text(L("Vos amis dans Cinevo")).font(.ui(size: 22, weight: .bold))
                    Text(L("Retrouvez vos amis et partagez vos avis. C'est facultatif : sans compte, Cinevo marche exactement pareil."))
                        .font(.ui(size: 14)).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            Section {
                TextField(creating ? L("E-mail") : L("E-mail ou nom d'utilisateur"), text: $email)
                    .keyboardType(.emailAddress).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(L("Mot de passe"), text: $password).textContentType(creating ? .newPassword : .password)
                if creating {
                    Toggle(isOn: $agreed) {
                        Text(L("J'ai au moins 13 ans et j'accepte que mon profil soit visible par les autres membres.")).font(.ui(size: 13))
                    }
                    .tint(.brand)
                }
                Button(action: send) {
                    HStack {
                        Spacer()
                        if busy { ProgressView() } else { Text(creating ? L("Créer un compte") : L("Se connecter")).font(.ui(size: 17, weight: .bold)) }
                        Spacer()
                    }
                }
                .disabled(busy || email.isEmpty || password.isEmpty)
                if let error { AccountNotice(text: error, bad: true) }
                if let notice { AccountNotice(text: notice) }
            }
            if !step.isEmpty {
                Section {
                    HStack {
                        TextField(L("Lien ou code reçu par e-mail"), text: $proof).textInputAutocapitalization(.never).autocorrectionDisabled()
                        PasteButton(payloadType: String.self) { texts in proof = texts.first ?? proof }.labelStyle(.iconOnly)
                    }
                    if step == "reset" { SecureField(L("Nouveau mot de passe"), text: $fresh).textContentType(.newPassword) }
                    Button(step == "reset" ? L("Changer le mot de passe") : L("Confirmer mon e-mail"), action: prove).disabled(busy || proof.isEmpty)
                    if step == "confirm" {
                        Button(L("Renvoyer l'e-mail")) {
                            store.call("resend", ["email": email]) { _, message in
                                error = message
                                if message == nil { notice = L("E-mail renvoyé.") }
                            }
                        }
                    }
                } footer: { Text(L("Le plus simple : gardez le doigt sur le lien de l'e-mail, copiez-le sans l'ouvrir, puis collez-le ici. Il ne sert qu'une fois.")) }
            }
            Section {
                Button(creating ? L("J'ai déjà un compte") : L("Créer un compte")) {
                    creating.toggle()
                    error = nil
                    notice = nil
                }
                if !creating {
                    Button(L("Mot de passe oublié")) {
                        busy = true
                        store.call("recover", ["email": email]) { _, message in
                            busy = false
                            error = message
                            if message == nil { step = "reset" }
                            notice = message == nil ? L("Si un compte existe, un e-mail vient de partir pour changer le mot de passe.") : nil
                        }
                    }
                    .disabled(busy || email.isEmpty)
                }
            } footer: {
                Text(L("Les comptes sont communs avec TransferBox, un autre service de Faxel : le même e-mail et le même mot de passe ouvrent les deux, et les e-mails reçus portent son nom."))
            }
        }
    }

    private func send() {
        busy = true
        error = nil
        notice = nil
        store.call(creating ? "signup" : "login", ["email": email, "password": password, "agreed": agreed]) { result, message in
            busy = false
            error = message
            guard message == nil else { return }
            password = ""
            if let address = jsonString(result["confirm"]) {
                notice = L("Un e-mail est parti à {email}. Touchez son lien pour confirmer, puis revenez vous connecter ici.", ["email": address])
                creating = false
                step = "confirm"
            }
        }
    }

    private func prove() {
        busy = true
        error = nil
        store.call(step, ["email": email, "proof": proof, "password": fresh]) { _, message in
            busy = false
            error = message
            proof = ""
            if message == nil { fresh = "" }
        }
    }
}

// MARK: - Profil public

private struct AccountProfileForm: View {
    @ObservedObject private var store = AccountStore.shared
    @AppStorage("faxelProfileName") private var localName = "Faxel"
    @AppStorage("profilePseudo") private var pseudo = ""
    @AppStorage("profileBio") private var localBio = ""
    @State private var handle = ""
    @State private var name = ""
    @State private var bio = ""
    @State private var share = false
    @State private var busy = false
    @State private var error: String?
    @State private var saved = false

    var body: some View {
        Section {
            HStack(spacing: 2) {
                Text("@").foregroundColor(.secondary)
                TextField(L("pseudo"), text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            TextField(L("Nom du profil"), text: $name)
            TextField(L("Quelques mots sur vous"), text: $bio, axis: .vertical).lineLimit(1...4)
        } header: { Text(L("Votre profil public")) } footer: {
            Text(L("Vos amis vous cherchent par votre nom d'utilisateur. La photo est celle de « Modifier le profil »."))
        }
        Section {
            Toggle(L("Partager automatiquement ce que je regarde et écoute"), isOn: $share).tint(.brand)
        } footer: {
            Text(L("Seulement avec vos amis, et seulement les titres. Jamais le Coffre, les fichiers ni les liens."))
        }
        Section {
            Button(action: save) {
                HStack {
                    Spacer()
                    if busy { ProgressView() } else { Text(store.profile == nil ? L("Créer mon profil") : L("Enregistrer")).font(.ui(size: 17, weight: .bold)) }
                    Spacer()
                }
            }
            .disabled(busy)
            if let error { AccountNotice(text: error, bad: true) }
            if saved { AccountNotice(text: L("Enregistré")) }
        }
        .onAppear {
            handle = store.profile?.handle ?? pseudo
            name = store.profile?.name ?? localName
            bio = store.profile?.bio ?? localBio
            share = store.shareActivity
        }
    }

    private func save() {
        busy = true
        saved = false
        if share && !store.shareActivity { store.startSharing() }
        store.call("save_profile", ["handle": handle, "name": name, "bio": bio, "share_activity": share, "avatar": AccountStore.avatar()]) { _, message in
            busy = false
            error = message
            saved = message == nil
            if message == nil { pseudo = store.profile?.handle ?? pseudo }
        }
    }
}

// MARK: - Fil

struct MemberPhoto: View {
    let member: Member
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let avatar = member.avatar {
                Image(uiImage: avatar).resizable().scaledToFill()
            } else {
                Text(member.name.prefix(1).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold)).foregroundColor(.white)
                    .frame(width: size, height: size).background(Color.brand)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

private struct AccountFeed: View {
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var filter = "all"
    @State private var editing: FriendPost?

    var body: some View {
        LaterSection()
        NewsSection()
        PollsSection(error: $error)
        SocialSections(error: $error)
        FriendsWeek(error: $error)
        if store.posts.isEmpty {
            Section {
                EmptyState(icon: "bubble.left.and.bubble.right", title: L("Rien pour l'instant"),
                           subtitle: L("Les avis de vos amis apparaîtront ici. Pour partager le vôtre : « Ma note », puis « Partager avec mes amis »."))
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section {
                FeedFilter(chosen: $filter)
                ForEach(shown) { post in row(post) }
            }
            .sheet(item: $editing) { ReviewSheet(post: $0) }
        }
    }

    private var shown: [FriendPost] {
        store.posts.filter { filter == "all" || (filter == "mine" && $0.mine) || filter == ($0.activity ? "activity" : "review") }
    }

    private func row(_ post: FriendPost) -> some View {
        HStack(alignment: .top, spacing: 12) {
            MemberPhoto(member: post.author)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(post.author.name).font(.ui(size: 15, weight: .bold)).lineLimit(1)
                    Text(!post.activity ? L("a donné son avis") : post.video ? L("a regardé") : L("a écouté"))
                        .font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(1)
                }
                Text(post.title).font(.ui(size: 15, weight: .medium)).lineLimit(3)
                if post.stars > 0 {
                    Text(String(repeating: "★", count: post.stars) + String(repeating: "☆", count: 5 - post.stars)).foregroundColor(.brand)
                }
                if post.stars > 0, let circle = store.ratings[post.title.lowercased()] {
                    Text(L("Entre amis : ★ {note} ({n} avis)", ["note": circle.average.formatted(.number.precision(.fractionLength(1))), "n": "\(circle.count)"]))
                        .font(.ui(size: 12)).foregroundColor(.secondary)
                }
                if !post.text.isEmpty { Text(post.text).font(.ui(size: 14)).foregroundColor(.secondary) }
                Text(post.date, format: .relative(presentation: .named)).font(.ui(size: 12)).foregroundColor(.secondary)
                ReactionBar(post: post.id, error: $error)
                PostTools(post: post, error: $error)
                RepliesView(post: post.id, error: $error)
            }
            Spacer(minLength: 0)
            Menu {
                if post.mine {
                    if !post.activity { Button(L("Modifier mon avis")) { editing = post } }
                    Button(L("Supprimer"), role: .destructive) { act("unpost", ["post": post.id]) }
                } else {
                    Button(L("Signaler")) { act("report", ["id": post.author.id, "post": post.id]) }
                    Button(L("Bloquer"), role: .destructive) { act("block", ["id": post.author.id]) }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 36, height: 36).contentShape(Rectangle())
            }
        }
        .padding(.vertical, 4)
    }

    private func act(_ action: String, _ values: [String: Any]) {
        store.call(action, values) { _, message in
            error = message
            guard message == nil else { return }
            store.loadFeed()
            if action == "block" { store.loadFriends() }
        }
    }
}

// MARK: - Amis

private struct AccountFriends: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var query = ""
    @State private var found: [Member] = []
    @State private var searched = false
    @State private var opened: Member?
    @State private var advising: Member?

    var body: some View {
        Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(L("Chercher un @pseudo"), text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).onSubmit(search)
                Button(L("Chercher"), action: search).disabled(query.count < 3)
            }
            ForEach(found) { person in
                row(person) {
                    switch person.link {
                    case "friend": Text(L("Amis")).font(.ui(size: 13)).foregroundColor(.secondary)
                    case "asked": Text(L("Demande envoyée")).font(.ui(size: 13)).foregroundColor(.secondary)
                    default: Button(person.link == "asks" ? L("Accepter") : L("Ajouter")) { act("ask", person) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            if searched && found.isEmpty { Text(L("Personne n'a ce nom d'utilisateur.")).foregroundColor(.secondary) }
        }
        .sheet(item: $opened) { FriendView(id: $0.id, name: $0.name).environmentObject(model) }
        .background { Color.clear.sheet(item: $advising) { AdviseSheet(person: $0).environmentObject(model) } }
        if !store.incoming.isEmpty {
            Section(L("Demandes reçues")) {
                ForEach(store.incoming) { person in
                    row(person) {
                        Button(L("Refuser")) { act("remove", person) }.buttonStyle(.bordered)
                        Button(L("Accepter")) { act("accept", person) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        Section(L("Mes amis")) {
            if store.friends.isEmpty { Text(L("Cherchez une personne par son nom d'utilisateur pour l'ajouter.")).foregroundColor(.secondary) }
            ForEach(store.friends) { person in row(person) { menu(person) }.contentShape(Rectangle()).onTapGesture { opened = person } }
        }
        if !store.outgoing.isEmpty {
            Section(L("Demandes envoyées")) {
                ForEach(store.outgoing) { person in row(person) { Button(L("Annuler")) { act("remove", person) }.buttonStyle(.bordered) } }
            }
        }
        if !store.blocked.isEmpty {
            Section(L("Personnes bloquées")) {
                ForEach(store.blocked) { person in row(person) { Button(L("Débloquer")) { act("unblock", person) }.buttonStyle(.bordered) } }
            }
        }
    }

    private func menu(_ person: Member) -> some View {
        Menu {
            if store.social { Button(L("Conseiller un titre")) { advising = person } }
            Button(L("Retirer")) { act("remove", person) }
            Button(L("Signaler")) { act("report", person) }
            Button(L("Bloquer"), role: .destructive) { act("block", person) }
        } label: {
            Image(systemName: "ellipsis").frame(width: 40, height: 40).contentShape(Rectangle())
        }
    }

    private func row<Buttons: View>(_ person: Member, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(spacing: 12) {
            MemberPhoto(member: person)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).font(.ui(size: 16, weight: .semibold)).lineLimit(1)
                if let mood = store.moods[person.id] {
                    Text((mood.emoji + " " + mood.text).trimmingCharacters(in: .whitespaces)).font(.ui(size: 13)).lineLimit(1)
                }
                if let best = store.weekOf[person.id] {
                    Label(best.title, systemImage: best.video ? "play.rectangle.fill" : "music.note")
                        .font(.ui(size: 13)).foregroundColor(.brand).lineLimit(1)
                } else {
                    Text("@" + person.handle).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            buttons()
        }
    }

    private func search() {
        guard query.count >= 3 else { return }
        store.call("search", ["q": query]) { result, message in
            error = message
            found = (result["people"] as? [Any] ?? []).compactMap { Member($0) }
            searched = message == nil
        }
    }

    private func act(_ action: String, _ person: Member) {
        store.call(action, ["id": person.id]) { _, message in
            error = message
            guard message == nil else { return }
            store.loadFriends()
            store.loadFeed()
            if searched { search() }
        }
    }
}

// MARK: - Compte

private struct AccountSettings: View {
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var confirm = false
    @State private var current = ""
    @State private var fresh = ""
    @State private var address = ""
    @State private var notice: String?

    var body: some View {
        AccountProfileForm()
        TopsConsent(error: $error)
        Section(L("Sécurité")) {
            Text(store.email).foregroundColor(.secondary)
            SecureField(L("Mot de passe actuel"), text: $current).textContentType(.password)
            SecureField(L("Nouveau mot de passe"), text: $fresh).textContentType(.newPassword)
            Button(L("Changer le mot de passe")) { change("password", ["password": fresh], L("Mot de passe changé.")) }.disabled(current.isEmpty || fresh.isEmpty)
            TextField(L("Nouvel e-mail"), text: $address).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(L("Changer l'e-mail")) {
                change("change_email", ["email": address], L("Touchez le lien envoyé à la nouvelle adresse pour confirmer (et celui de l'ancienne si vous en recevez un)."))
            }
            .disabled(current.isEmpty || address.isEmpty)
            if let notice { AccountNotice(text: notice) }
        }
        Section {
            Button(L("Se déconnecter de tous les appareils")) { store.call("logout", ["everywhere": true]) }
            Button(L("Se déconnecter")) { store.call("logout") }
            Button(L("Supprimer mon compte"), role: .destructive) { confirm = true }
        } footer: {
            Text(L("Vos vidéos, favoris et réglages restent sur l'appareil. Si vous utilisez aussi TransferBox, votre accès à TransferBox est gardé."))
        }
        .confirmationDialog(L("Supprimer le compte et tout ce que vous avez partagé ? C'est définitif."), isPresented: $confirm, titleVisibility: .visible) {
            Button(L("Supprimer mon compte"), role: .destructive) { store.call("delete") { _, message in error = message } }
            Button(L("Annuler"), role: .cancel) {}
        }
    }

    private func change(_ action: String, _ values: [String: Any], _ success: String) {
        notice = nil
        store.call(action, values.merging(["current": current]) { old, _ in old }) { _, message in
            error = message
            guard message == nil else { return }
            notice = success
            current = ""
            fresh = ""
            address = ""
        }
    }
}
