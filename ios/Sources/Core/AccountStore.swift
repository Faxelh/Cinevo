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
        case "identifiants": return L("E-mail ou mot de passe incorrect.")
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
