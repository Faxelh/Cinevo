import CryptoKit
import Foundation
import LocalAuthentication

/// Espace enfant : seulement les vidéos choisies, pendant la durée choisie ; un code pour en sortir.
/// Gardé quand l'app est fermée : la rouvrir ramène dans l'Espace enfant.
final class KidsSpace: ObservableObject {
    static let shared = KidsSpace()

    struct Item: Codable, Identifiable, Equatable {
        var path: String
        var title: String
        var thumbnail: String?
        var id: String { path }

        /// Le dossier de l'app change d'adresse à chaque mise à jour : on repart de « Documents ».
        var url: URL {
            guard let range = path.range(of: "/Documents/") else { return URL(fileURLWithPath: path) }
            return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(String(path[range.upperBound...]))
        }
    }

    private struct Saved: Codable {
        var items: [Item] = []
        var limit = 30
        var watched = 0.0
        var active = false
        var salt = ""
        var digest = ""
        var fails = 0
        var blocked = 0.0
    }

    @Published private(set) var active = false
    @Published private(set) var remaining: Double?
    @Published var items: [Item] { didSet { saved.items = items; save() } }
    /// Minutes ; 0 : pas de limite.
    @Published var limit: Int { didSet { saved.limit = limit; save() } }

    private var saved: Saved
    private var savedAt = Date.distantPast

    private init() {
        let data = UserDefaults.standard.data(forKey: "kidsSpace")
        let found = data.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        saved = found
        items = found.items
        limit = found.limit
        active = found.active
        remaining = KidsRules.remaining(limitMinutes: found.limit, watched: found.watched)
    }

    var hasCode: Bool { !saved.digest.isEmpty }
    /// Secondes d'attente après trop d'erreurs.
    var blockedFor: Int { max(0, Int((saved.blocked - Date().timeIntervalSince1970).rounded(.up))) }

    private func save() {
        savedAt = Date()
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "kidsSpace") }
    }

    private static func digest(_ code: String, _ salt: String) -> String {
        var value = Data((salt + code).utf8)
        for _ in 0..<60_000 { value = Data(SHA256.hash(data: value)) }
        return value.map { String(format: "%02x", $0) }.joined()
    }

    /// Le code n'est jamais gardé, seulement son empreinte salée.
    func setCode(_ code: String) {
        saved.salt = UUID().uuidString
        saved.digest = Self.digest(code, saved.salt)
        saved.fails = 0
        saved.blocked = 0
        save()
        objectWillChange.send()
    }

    func start() {
        guard hasCode, !items.isEmpty else { return }
        saved.watched = 0
        saved.active = true
        save()
        remaining = KidsRules.remaining(limitMinutes: limit, watched: 0)
        active = true
    }

    /// Vrai si le code est bon : on sort.
    func leave(_ code: String) -> Bool {
        guard blockedFor == 0 else { return false }
        guard Self.digest(code, saved.salt) == saved.digest else {
            saved.fails += 1
            saved.blocked = Date().timeIntervalSince1970 + KidsRules.wait(fails: saved.fails)
            save()
            return false
        }
        finish()
        return true
    }

    /// Code oublié : Face ID ou le code de l'iPhone.
    func leaveWithDevice(_ done: @escaping (Bool) -> Void) {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return done(false) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("Quitter l'Espace enfant")) { ok, _ in
            DispatchQueue.main.async {
                if ok { self.finish() }
                done(ok)
            }
        }
    }

    private func finish() {
        saved.active = false
        saved.fails = 0
        saved.blocked = 0
        save()
        active = false
    }

    /// Temps vraiment regardé. Vrai quand il n'en reste plus.
    func watched(_ gap: Double) -> Bool {
        saved.watched += KidsRules.counted(gap)
        let left = KidsRules.remaining(limitMinutes: limit, watched: saved.watched)
        if left != remaining { remaining = left }
        if Date().timeIntervalSince(savedAt) > 5 || left == 0 { save() }
        return left == 0
    }
}
