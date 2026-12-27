import Foundation
import Security
import SwiftUI
import UIKit

/// Une personne de Cinevo Pro.
struct Member: Identifiable, Equatable {
    let id: String
    let handle: String
    let name: String
    let bio: String
    let avatar: UIImage?
    /// « friend », « asked » (demande envoyée), « asks » (demande reçue), ou vide.
    let link: String

    init?(_ value: Any?) {
        guard let value = value as? [String: Any], let id = jsonString(value["id"]) else { return nil }
        self.id = id
        handle = jsonString(value["handle"]) ?? ""
        name = jsonString(value["name"]) ?? ""
        bio = jsonString(value["bio"]) ?? ""
        link = jsonString(value["link"]) ?? ""
        avatar = Data(base64Encoded: jsonString(value["avatar"]) ?? "").flatMap { UIImage(data: $0) }
    }

    static func == (a: Member, b: Member) -> Bool { a.id == b.id && a.name == b.name && a.link == b.link && a.bio == b.bio }
}

struct FriendPost: Identifiable {
    let id: String
    let activity: Bool
    let title: String
    let video: Bool
    let stars: Int
    let text: String
    let date: Date
    let mine: Bool
    let author: Member

    init?(_ value: Any) {
        guard let value = value as? [String: Any], let id = jsonString(value["id"]), let author = Member(value["author"]) else { return nil }
        self.id = id
        self.author = author
        activity = jsonString(value["kind"]) == "activity"
        title = jsonString(value["title"]) ?? ""
        video = jsonBool(value["video"])
        stars = Int(jsonDouble(value["stars"]) ?? 0)
        text = jsonString(value["text"]) ?? ""
        date = Date(timeIntervalSince1970: jsonDouble(value["date"]) ?? 0)
        mine = jsonBool(value["mine"])
    }
}

/// Un titre souvent lu, par une personne ou par le cercle d'amis.
struct TopTitle: Identifiable {
    let title: String
    let video: Bool
    let seconds: Double
    let plays: Int
    let names: [String]
    var id: String { (video ? "v:" : "a:") + title }

    init?(_ value: Any, video known: Bool? = nil) {
        guard let value = value as? [String: Any], let title = jsonString(value["title"]) else { return nil }
        self.title = title
        video = known ?? jsonBool(value["video"])
        seconds = jsonDouble(value["seconds"]) ?? 0
        plays = Int(jsonDouble(value["plays"]) ?? 0)
        names = value["names"] as? [String] ?? []
    }
}

struct FriendMood {
    let emoji: String
    let text: String
}

/// Un titre conseillé par un ami.
struct Advice: Identifiable {
    let id: String
    let title: String
    let note: String
    let author: Member
}

/// Une réponse à un avis.
struct FriendReply: Identifiable {
    let id: String
    let name: String
    let text: String
    let mine: Bool
    let canDelete: Bool
}

struct FriendPoll: Identifiable {
    let id: String
    let question: String
    let options: [String]
    let counts: [Int]
    let choice: Int?
    let mine: Bool
    let author: Member
}

/// Ce qu'un ami a fait d'un de mes avis. `kind` : une réaction, ou « comment ».
struct FriendNews: Identifiable {
    let id: String
    let name: String
    let title: String
    let kind: String
    let text: String
    let date: Double
}

struct Ranked: Identifiable {
    let id: String
    let name: String
    let seconds: Double
    let mine: Bool
}

/// Ce qu'un ami (ou soi-même) montre : ses titres des 30 derniers jours.
struct FriendTaste {
    let member: Member
    let share: Bool
    let since: Date?
    let audio: Double
    let video: Double
    let days: [Double]
    let songs: [TopTitle]
    let videos: [TopTitle]
    let match: Int?
    let common: [String]

    init?(_ value: [String: Any]) {
        guard let member = Member(value) else { return nil }
        self.member = member
        share = jsonBool(value["share"])
        since = jsonDouble(value["since"]).map { Date(timeIntervalSince1970: $0) }
        audio = jsonDouble(value["audio"]) ?? 0
        video = jsonDouble(value["video_seconds"]) ?? 0
        days = (value["days"] as? [Any] ?? []).map { jsonDouble($0) ?? 0 }
        songs = (value["songs"] as? [Any] ?? []).compactMap { TopTitle($0, video: false) }
        videos = (value["videos"] as? [Any] ?? []).compactMap { TopTitle($0, video: true) }
        match = jsonDouble(value["match"]).map { Int($0) }
        common = value["common"] as? [String] ?? []
    }
}

/// Le compte Cinevo Pro, facultatif. Sans compte, rien ne part sur le réseau. À utiliser depuis le fil principal.
/// La session est gardée dans le trousseau ; le mot de passe n'est jamais enregistré.
final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    @Published private(set) var signed = AccountStore.session != nil
    @Published private(set) var profile: Member?
    @Published private(set) var shareActivity = false
    @Published private(set) var email = ""
    @Published private(set) var requests = 0
    @Published private(set) var loaded = false
    @Published private(set) var friends: [Member] = []
    @Published private(set) var incoming: [Member] = []
    @Published private(set) var outgoing: [Member] = []
    @Published private(set) var blocked: [Member] = []
    @Published private(set) var posts: [FriendPost] = []
    /// Tops de la semaine : du cercle, et de chaque ami (par identifiant).
    @Published private(set) var shareTop = false
    @Published private(set) var weekTop: [TopTitle] = []
    @Published private(set) var weekOf: [String: TopTitle] = [:]
    /// Réactions, humeurs, conseils et classement. `social` reste faux tant que le serveur ne les propose pas.
    @Published private(set) var social = false
    @Published private(set) var reactions: [String: (counts: [String: Int], mine: String)] = [:]
    @Published private(set) var moods: [String: FriendMood] = [:]
    @Published private(set) var inbox: [Advice] = []
    @Published private(set) var ranking: [Ranked] = []
    @Published private(set) var replies: [String: [FriendReply]] = [:]
    @Published private(set) var polls: [FriendPoll] = []
    /// Note moyenne du cercle, par titre en minuscules.
    @Published private(set) var ratings: [String: (average: Double, count: Int)] = [:]
    /// Réactions et réponses reçues depuis la dernière visite du fil.
    @Published private(set) var freshNews: [FriendNews] = []
    /// Titres repérés chez ses amis, gardés sur l'iPhone, le plus récent d'abord.
    @Published private(set) var later = UserDefaults.standard.stringArray(forKey: "accountLater") ?? []
    private var restored = false

    // MARK: Trousseau

    private static let item = "cinevo-pro-session"

    private static var session: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: item,
                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var found: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
                  let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
            return text
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: item]
            SecItemDelete(base as CFDictionary)
            guard let value = newValue, !value.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Appels

    /// `done` reçoit la réponse, et le message d'erreur à montrer s'il y en a un.
    func call(_ action: String, _ values: [String: Any] = [:], done: @escaping ([String: Any], String?) -> Void = { _, _ in }) {
        var args = values
        args["do"] = action
        PythonEngine.shared.run("account", args, slow: true) { [weak self] result in
            guard let self else { return }
            if let session = result["session"] as? String { AccountStore.session = session }
            if result["signed"] != nil {
                self.signed = jsonBool(result["signed"])
                self.email = jsonString(result["email"]) ?? ""
                if !self.signed { self.clear() }
            }
            if result.keys.contains("profile") {
                self.profile = Member(result["profile"])
                // Aucun nom choisi sur cet iPhone : celui du compte sert partout (accueil, vœux…).
                if let name = self.profile?.name, !name.isEmpty, (UserDefaults.standard.string(forKey: "faxelProfileName") ?? "").isEmpty {
                    UserDefaults.standard.set(name, forKey: "faxelProfileName")
                }
                self.shareActivity = jsonBool((result["profile"] as? [String: Any])?["share_activity"])
                self.requests = Int(jsonDouble(result["requests"]) ?? 0)
                self.loaded = true
            }
            done(result, Self.message(jsonString(result["failure"]) ?? (result["error"] == nil ? nil : "serveur")))
        }
    }

    private func clear() {
        profile = nil
        friends = []
        incoming = []
        outgoing = []
        blocked = []
        posts = []
        weekTop = []
        weekOf = [:]
        shareTop = false
        social = false
        reactions = [:]
        moods = [:]
        inbox = []
        ranking = []
        replies = [:]
        polls = []
        ratings = [:]
        freshNews = []
        requests = 0
        loaded = false
    }

    /// Reprend la session gardée, une fois par ouverture de l'app.
    func restore(_ done: @escaping (String?) -> Void = { _ in }) {
        guard let session = Self.session else { return done(nil) }
        if restored { return call("me") { _, error in done(error) } }
        call("restore", ["session": session]) { [weak self] _, error in
            self?.restored = error == nil
            done(error)
        }
    }

    func loadFriends(_ done: @escaping (String?) -> Void = { _ in }) {
        call("friends") { [weak self] result, error in
            if error == nil, let self {
                func people(_ key: String) -> [Member] { (result[key] as? [Any] ?? []).compactMap { Member($0) } }
                self.friends = people("friends")
                self.incoming = people("incoming")
                self.outgoing = people("outgoing")
                self.blocked = people("blocked")
                self.requests = self.incoming.count
            }
            done(error)
        }
    }

    func loadFeed(_ done: @escaping (String?) -> Void = { _ in }) {
        call("feed") { [weak self] result, error in
            if error == nil { self?.posts = (result["posts"] as? [Any] ?? []).compactMap { FriendPost($0) } }
            done(error)
        }
    }

    // MARK: Entre amis

    func loadSocial() {
        call("social") { [weak self] result, error in
            guard let self, error == nil else { return }
            self.reactions = (result["reactions"] as? [String: Any] ?? [:]).compactMapValues { value in
                guard let value = value as? [String: Any] else { return nil }
                let counts = (value["counts"] as? [String: Any] ?? [:]).compactMapValues { jsonDouble($0).map { Int($0) } }
                return (counts: counts, mine: jsonString(value["mine"]) ?? "")
            }
            self.moods = (result["moods"] as? [String: Any] ?? [:]).compactMapValues { value in
                guard let value = value as? [String: Any], let emoji = jsonString(value["emoji"]) else { return nil }
                return FriendMood(emoji: emoji, text: jsonString(value["text"]) ?? "")
            }
            self.inbox = (result["inbox"] as? [[String: Any]] ?? []).compactMap { value in
                guard let id = jsonString(value["id"]), let title = jsonString(value["title"]), let author = Member(value["author"]) else { return nil }
                return Advice(id: id, title: title, note: jsonString(value["note"]) ?? "", author: author)
            }
            self.ranking = (result["ranking"] as? [[String: Any]] ?? []).compactMap { value in
                guard let id = jsonString(value["id"]) else { return nil }
                return Ranked(id: id, name: jsonString(value["name"]) ?? "", seconds: jsonDouble(value["seconds"]) ?? 0, mine: jsonBool(value["mine"]))
            }
            self.replies = (result["comments"] as? [String: Any] ?? [:]).mapValues { list in
                (list as? [[String: Any]] ?? []).compactMap { value in
                    guard let id = jsonString(value["id"]) else { return nil }
                    return FriendReply(id: id, name: jsonString((value["author"] as? [String: Any])?["name"]) ?? "", text: jsonString(value["text"]) ?? "",
                                       mine: jsonBool(value["mine"]), canDelete: jsonBool(value["can_delete"]))
                }
            }
            self.polls = (result["polls"] as? [[String: Any]] ?? []).compactMap { value in
                guard let id = jsonString(value["id"]), let author = Member(value["author"]) else { return nil }
                return FriendPoll(id: id, question: jsonString(value["question"]) ?? "", options: value["options"] as? [String] ?? [],
                                  counts: (value["counts"] as? [Any] ?? []).map { Int(jsonDouble($0) ?? 0) },
                                  choice: jsonDouble(value["choice"]).map { Int($0) }, mine: jsonBool(value["mine"]), author: author)
            }
            self.ratings = (result["ratings"] as? [String: Any] ?? [:]).compactMapValues { value in
                guard let value = value as? [String: Any], let average = jsonDouble(value["average"]) else { return nil }
                return (average: average, count: Int(jsonDouble(value["count"]) ?? 0))
            }
            self.readNews(result["news"] as? [[String: Any]] ?? [])
            self.social = true
        }
    }

    private func readNews(_ list: [[String: Any]]) {
        let key = "accountNewsSeen", seen = UserDefaults.standard.double(forKey: key)
        let news = list.enumerated().map { index, value in
            FriendNews(id: "\(index)-" + (jsonString(value["post"]) ?? ""), name: jsonString(value["name"]) ?? "", title: jsonString(value["title"]) ?? "",
                       kind: jsonString(value["kind"]) ?? "", text: jsonString(value["text"]) ?? "", date: jsonDouble(value["date"]) ?? 0)
        }
        let fresh = news.filter { $0.date > seen }
        guard !fresh.isEmpty else { return }
        freshNews = fresh
        UserDefaults.standard.set(news.map(\.date).max() ?? seen, forKey: key)
    }

    func keep(_ title: String, _ on: Bool) {
        later = Array(((on ? [title] : []) + later.filter { $0 != title }).prefix(100))
        UserDefaults.standard.set(later, forKey: "accountLater")
    }

    func reply(_ post: String, _ text: String, done: @escaping (String?) -> Void) { exchange("comment", ["item": post, "text": text], done) }
    func removeReply(_ id: String, done: @escaping (String?) -> Void) { exchange("uncomment", ["item": id], done) }
    func ask(_ question: String, _ options: [String], done: @escaping (String?) -> Void) { exchange("poll", ["question": question, "options": options], done) }
    func vote(_ id: String, _ choice: Int, done: @escaping (String?) -> Void) { exchange("vote", ["item": id, "choice": choice], done) }
    func removePoll(_ id: String, done: @escaping (String?) -> Void) { exchange("unpoll", ["item": id], done) }

    private func exchange(_ action: String, _ values: [String: Any], _ done: @escaping (String?) -> Void) {
        call(action, values) { [weak self] _, error in
            if error == nil { self?.loadSocial() }
            done(error)
        }
    }

    func react(_ post: String, _ kind: String, done: @escaping (String?) -> Void) { exchange("react", ["item": post, "kind": kind], done) }
    func setMood(_ emoji: String, _ text: String, done: @escaping (String?) -> Void) { exchange("mood", ["emoji": emoji, "text": text], done) }
    func dismissAdvice(_ id: String, done: @escaping (String?) -> Void) { exchange("dismiss", ["item": id], done) }
    func advise(_ id: String, title: String, video: Bool, note: String, done: @escaping (String?) -> Void) {
        exchange("suggest", ["id": id, "title": title, "video": video, "note": note], done)
    }

    // MARK: Tops

    private static let topsWanted = "accountTops", topsSent = "accountTopsSent"

    func loadCircle(_ done: @escaping (String?) -> Void = { _ in }) {
        call("circle") { [weak self] result, error in
            if error == nil, let self {
                self.shareTop = jsonBool(result["share"])
                UserDefaults.standard.set(self.shareTop, forKey: Self.topsWanted)
                self.weekTop = (result["top"] as? [Any] ?? []).compactMap { TopTitle($0) }
                self.weekOf = (result["friends"] as? [String: Any] ?? [:]).compactMapValues { TopTitle($0) }
                self.syncTops()
            }
            done(error)
        }
    }

    /// Ce que la personne accepte de montrer. Arrêter efface tout du serveur.
    func setShareTop(_ on: Bool, done: @escaping (String?) -> Void) {
        call("share_top", ["on": on]) { [weak self] result, error in
            if error == nil, let self {
                self.shareTop = jsonBool(result["share"])
                UserDefaults.standard.set(self.shareTop, forKey: Self.topsWanted)
                if self.shareTop { self.syncTops(force: true) { _ in self.loadCircle() } } else { self.loadCircle() }
            }
            done(error)
        }
    }

    /// Envoie les titres et le temps passé (30 jours), dix minutes au moins après le dernier envoi.
    func syncTops(force: Bool = false, done: @escaping (String?) -> Void = { _ in }) {
        let defaults = UserDefaults.standard, now = Date().timeIntervalSince1970
        guard profile != nil, shareTop, force || now - defaults.double(forKey: Self.topsSent) > 600 else { return done(nil) }
        defaults.set(now, forKey: Self.topsSent)
        let events = MySpace.shared.journal.events.map { ["title": $0.title, "video": $0.video, "start": $0.start, "seconds": $0.seconds] as [String: Any] }
        call("plays", ["events": events]) { _, error in done(error) }
    }

    /// À l'ouverture de l'app, seulement si la personne montre ses tops : ses amis voient des titres récents.
    func keepTopsFresh() {
        guard Self.session != nil, UserDefaults.standard.bool(forKey: Self.topsWanted) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.restore { error in if error == nil { self?.loadCircle() } }
        }
    }

    func taste(of id: String, done: @escaping (FriendTaste?, String?) -> Void) {
        call("friend", ["id": id]) { result, error in done(error == nil ? FriendTaste(result) : nil, error) }
    }

    func share(title: String, video: Bool, stars: Int, text: String, done: @escaping (String?) -> Void) {
        call("post", ["kind": "review", "title": title, "video": video, "stars": stars, "text": text]) { _, error in done(error) }
    }

    /// Ce qui a été regardé depuis la dernière fois (une minute au moins), si la personne l'a demandé. Les titres seulement.
    func shareRecent() {
        guard profile != nil, shareActivity else { return }
        let defaults = UserDefaults.standard, key = "accountActivityUntil"
        let since = defaults.double(forKey: key)
        let now = Date().timeIntervalSince1970
        defaults.set(now, forKey: key)
        guard since > 0 else { return }
        for event in MySpace.shared.journal.events.filter({ $0.start > since && $0.seconds >= 60 }).prefix(5) {
            call("post", ["kind": "activity", "title": event.title, "video": event.video])
        }
    }

    func startSharing() { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "accountActivityUntil") }

    /// La photo de profil, réduite à une vignette.
    static func avatar() -> String {
        guard let photo = storedPhoto(UserDefaults.standard.string(forKey: "faxelProfilePhotoPath") ?? "") else { return "" }
        let side: CGFloat = 128
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let ratio = max(side / max(1, photo.size.width), side / max(1, photo.size.height))
        let size = CGSize(width: photo.size.width * ratio, height: photo.size.height * ratio)
        let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            photo.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        let text = small.jpegData(compressionQuality: 0.6)?.base64EncodedString() ?? ""
        return text.count <= 24_000 ? text : ""
    }

    static func message(_ code: String?) -> String? {
        guard let code else { return nil }
        switch code {
        case "reseau": return L("Pas de connexion au serveur. Réessayez.")
        case "identifiants": return L("Identifiant ou mot de passe incorrect.")
        case "a_confirmer": return L("Confirmez d'abord votre e-mail : touchez le lien reçu.")
        case "deja_inscrit": return L("Un compte existe déjà avec cet e-mail : connectez-vous.")
        case "mot_de_passe": return L("Choisissez un mot de passe plus solide : 8 caractères au moins.")
        case "email": return L("Cet e-mail n'est pas valide.")
        case "patience", "trop": return L("Trop d'essais. Attendez quelques minutes.")
        case "conditions": return L("Cochez la case pour continuer.")
        case "pseudo_pris": return L("Ce nom d'utilisateur est déjà pris.")
        case "pseudo_invalide": return L("Nom d'utilisateur : 3 à 24 lettres sans accent, chiffres, points ou tirets bas.")
        case "introuvable": return L("Cette personne est introuvable.")
        case "lien": return L("Ce n'est pas le bon lien. Collez le lien entier de l'e-mail, ou le code.")
        case "lien_expire": return L("Ce lien a déjà servi ou a expiré. Demandez-en un nouveau.")
        case "meme_mot_de_passe": return L("Choisissez un mot de passe différent de l'ancien.")
        case "suspendu": return L("Ce compte est suspendu.")
        case "connexion": return L("Session terminée : reconnectez-vous.")
        default: return L("Le serveur n'a pas répondu comme prévu. Réessayez.")
        }
    }
}
