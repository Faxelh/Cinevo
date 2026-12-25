import Foundation
import UIKit

/// « Demander à l'iPhone » : quand un morceau n'est pas dans Cinevo, l'app Raccourcis l'écoute avec la reconnaissance
/// intégrée d'iOS, gratuite et sans limite, puis renvoie le titre à Cinevo.
///
/// Il faut créer une fois un raccourci nommé « Cinevo Musique », avec la seule action « Reconnaître la musique ».
@MainActor
final class PhoneRecognition: ObservableObject {
    static let shared = PhoneRecognition()
    static let shortcut = "Cinevo Musique"

    enum Answer: Equatable {
        case song(SongText)
        case cancelled
        case failed(String)
    }

    /// Réponse reçue, à montrer dès que l'écran est ouvert.
    @Published var answer: Answer?
    /// Le raccourci a déjà répondu : Cinevo peut passer la main tout seul.
    @Published private(set) var ready = UserDefaults.standard.bool(forKey: "phoneRecognition.ready")
    /// Passer la main tout seul quand le morceau n'est pas dans la bibliothèque.
    @Published var automatic = UserDefaults.standard.object(forKey: "phoneRecognition.auto") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "phoneRecognition.auto") }
    }
    /// L'écran de reconnaissance est affiché.
    var screenOpen = false

    /// Lance le raccourci ; la réponse revient par `receive`.
    func ask() {
        let plain = CharacterSet.alphanumerics
        func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        let link = "shortcuts://x-callback-url/run-shortcut?name=" + encoded(Self.shortcut)
            + "&x-success=" + encoded("faxel://morceau")
            + "&x-cancel=" + encoded("faxel://morceau?etat=annule")
            + "&x-error=" + encoded("faxel://morceau?etat=erreur")
        guard let url = URL(string: link) else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { self.answer = .failed(L("L'app Raccourcis n'est pas installée sur cet iPhone.")) }
        }
    }

    /// Ouvre l'éditeur de l'app Raccourcis sur un nouveau raccourci.
    func create() {
        guard let url = URL(string: "shortcuts://create-shortcut") else { return }
        UIPasteboard.general.string = Self.shortcut
        UIApplication.shared.open(url)
    }

    /// Lien de retour `faxel://morceau?…`. Renvoie false si ce n'en est pas un.
    func receive(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "faxel", url.host?.lowercased() == "morceau" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch value("etat") {
        case "annule":
            answer = .cancelled
        case "erreur":
            answer = .failed(value("errorMessage") ?? "")
        default:
            if let song = SongText(value("result") ?? "") {
                if !ready {
                    ready = true
                    UserDefaults.standard.set(true, forKey: "phoneRecognition.ready")
                }
                answer = .song(song)
            } else {
                answer = .failed(L("L'iPhone n'a pas reconnu ce morceau."))
            }
        }
        return true
    }
}
