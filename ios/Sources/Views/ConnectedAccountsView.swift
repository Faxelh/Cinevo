import SwiftUI
import WebKit

/// Sites dont les connexions servent aux téléchargements.
struct WebAccount: Identifiable {
    let name: String
    let domains: [String]
    /// Cookies présents seulement quand on est connecté.
    let keys: Set<String>
    var id: String { name }

    static let all: [WebAccount] = [
        WebAccount(name: "YouTube", domains: ["youtube.com", "google.com"], keys: ["SAPISID", "__Secure-3PSID", "LOGIN_INFO"]),
        WebAccount(name: "Facebook", domains: ["facebook.com"], keys: ["c_user"]),
        WebAccount(name: "Instagram", domains: ["instagram.com"], keys: ["sessionid"]),
        WebAccount(name: "TikTok", domains: ["tiktok.com"], keys: ["sessionid", "sid_tt"]),
        WebAccount(name: "X", domains: ["x.com", "twitter.com"], keys: ["auth_token"]),
        WebAccount(name: "Threads", domains: ["threads.net", "threads.com"], keys: ["sessionid"]),
    ]

    private static let others = [
        "youtu.be", "fb.watch", "googlevideo.com", "twitch.tv", "reddit.com", "bilibili.com", "rumble.com", "kwai.com",
        "likee.video", "soundcloud.com", "snapchat.com", "pinterest.com", "pinterest.fr", "vimeo.com", "dailymotion.com",
    ]
    private static let media: [String] = all.flatMap { $0.domains } + others

    static func matches(_ domain: String, _ sites: [String]) -> Bool {
        let bare = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return sites.contains { bare == $0 || bare.hasSuffix("." + $0) }
    }

    /// Un cookie n'est donné au moteur que pour un site de vidéos ou pour le site affiché.
    static func shareable(_ domain: String, page host: String) -> Bool {
        let bare = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !bare.isEmpty else { return false }
        return matches(domain, media) || host == bare || host.hasSuffix("." + bare)
    }
}

/// Réglages › Navigateur › Comptes connectés.
struct ConnectedAccountsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var connected: [WebAccount] = []
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                if loaded && connected.isEmpty {
                    Text(L("Aucun compte connecté. Connectez-vous à un site dans le Navigateur."))
                        .foregroundColor(.secondary)
                }
                ForEach(connected) { account in
                    HStack {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text(account.name)
                        Spacer()
                        Button(L("Se déconnecter")) { signOut(account) }
                            .buttonStyle(.borderless)
                            .foregroundColor(.red)
                    }
                }
            }
        }
        .navigationTitle(L("Comptes connectés"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
    }

    private func reload() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            connected = WebAccount.all.filter { account in
                cookies.contains { account.keys.contains($0.name) && WebAccount.matches($0.domain, account.domains) }
            }
            loaded = true
        }
    }

    private func signOut(_ account: WebAccount) {
        let store = WKWebsiteDataStore.default()
        store.httpCookieStore.getAllCookies { cookies in
            let group = DispatchGroup()
            for cookie in cookies where WebAccount.matches(cookie.domain, account.domains) {
                group.enter()
                store.httpCookieStore.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                // Le fichier donné au moteur est effacé aussi ; il sera refait sans ce compte.
                model.forgetCookies()
                reload()
            }
        }
    }
}
