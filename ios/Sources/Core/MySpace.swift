import Foundation

/// « Mon espace » : journal de lecture et notes personnelles. Deux petits fichiers sur l'appareil, sans compte ni serveur.
/// À utiliser depuis le fil principal.
final class MySpace: ObservableObject {
    static let shared = MySpace()

    struct Review: Codable, Equatable {
        var title: String
        var stars: Int
        var text: String
        var date: Double
    }

    /// Pas publié à chaque seconde de lecture : les écrans le relisent quand `revision` change.
    private(set) var journal = PlayJournal()
    @Published private(set) var revision = 0
    @Published private(set) var reviews: [String: Review] = [:]

    private let folder: URL
    private let queue = DispatchQueue(label: "cinevo.espace", qos: .utility)
    private var saved = Date.distantPast
    private let calendar = Calendar(identifier: .gregorian)

    private init() {
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MonEspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let known: PlayJournal = Self.load("journal.json", in: folder) { journal = known }
        if let known: [String: Review] = Self.load("notes.json", in: folder) { reviews = known }
        if journal.ledger == nil, !journal.events.isEmpty {
            // Premier relevé : avec ce que l'historique sait encore.
            var ledger = MonthLedger()
            for event in journal.events where event.seconds >= 8 {
                ledger.add(month: month(event), path: event.path, title: event.title, video: event.video, seconds: event.seconds, play: true)
            }
            journal.ledger = ledger
        }
    }

    /// Un fichier abîmé (batterie vide pendant l'écriture) ne fait rien perdre : la copie de la dernière ouverture reprend.
    private static func load<Value: Decodable>(_ name: String, in folder: URL) -> Value? {
        let file = folder.appendingPathComponent(name), copy = folder.appendingPathComponent(name + ".copie")
        func read(_ url: URL) -> (Data, Value)? {
            guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(Value.self, from: data) else { return nil }
            return (data, value)
        }
        if let (data, value) = read(file) {
            try? data.write(to: copy, options: .atomic)
            return value
        }
        return read(copy)?.1
    }

    private func month(_ event: PlayJournal.Event) -> String { String(day(Date(timeIntervalSince1970: event.start)).prefix(7)) }

    /// Le dossier de l'app change de place à chaque installation : on garde l'adresse à partir de « Documents ».
    static func key(_ path: String) -> String {
        let root = PythonEngine.documentsURL.path + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    static func path(_ key: String) -> String { key.hasPrefix("/") ? key : PythonEngine.documentsURL.path + "/" + key }

    private func day(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Les jours, d'aujourd'hui en remontant.
    func recentDays(_ count: Int) -> [String] {
        (0..<count).compactMap { calendar.date(byAdding: .day, value: -$0, to: Date()).map(day) }
    }

    // MARK: Journal

    /// Appelé par les lecteurs pendant la lecture. Le Coffre ne laisse aucune trace.
    func played(_ track: Track, video: Bool) {
        guard !track.path.contains("/.coffre/"), !track.path.contains("://"),
              UserDefaults.standard.object(forKey: "keepHistory") as? Bool ?? true else { return }
        let now = Date(), first = journal.events.first?.start
        journal.touch(path: Self.key(track.path), title: track.title, isVideo: video, now: now.timeIntervalSince1970, day: day(now))
        if journal.events.first?.start != first || now.timeIntervalSince(saved) > 20 { save() }
    }

    func save() {
        saved = Date()
        revision += 1
        let journal = journal, url = folder.appendingPathComponent("journal.json")
        queue.async { if let data = try? JSONEncoder().encode(journal) { try? data.write(to: url, options: .atomic) } }
    }

    func forget(_ event: PlayJournal.Event) {
        journal.events.removeAll { $0.id == event.id }
        journal.ledger?.forget(month: month(event), path: event.path, seconds: event.seconds)
        save()
    }

    func clearJournal() {
        journal = PlayJournal()
        save()
    }

    // MARK: Notes

    func review(_ track: Track) -> Review? { reviews[Self.key(track.path)] }

    /// Zéro étoile et aucun texte : la note est retirée.
    func setReview(_ track: Track, stars: Int, text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        reviews[Self.key(track.path)] = stars == 0 && text.isEmpty ? nil : Review(title: track.title, stars: stars, text: text, date: Date().timeIntervalSince1970)
        saveReviews()
    }

    func removeReview(_ key: String) {
        reviews[key] = nil
        saveReviews()
    }

    private func saveReviews() {
        let reviews = reviews, url = folder.appendingPathComponent("notes.json")
        queue.async { if let data = try? JSONEncoder().encode(reviews) { try? data.write(to: url, options: .atomic) } }
    }
}

/// Ouvre la fenêtre « Ma note » depuis le menu d'une vidéo ou d'un morceau.
final class ReviewCenter: ObservableObject {
    static let shared = ReviewCenter()
    @Published var track: Track?
}

extension Fmt {
    /// « 3 h 20 min », « 12 min ».
    static func spent(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.down))
        if minutes < 1 { return seconds > 0 ? L("moins d'une minute") : L("{n} min", ["n": "0"]) }
        return minutes < 60 ? L("{n} min", ["n": "\(minutes)"]) : L("{h} h {m} min", ["h": "\(minutes / 60)", "m": "\(minutes % 60)"])
    }
}
