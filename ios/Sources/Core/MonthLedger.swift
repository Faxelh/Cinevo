import Foundation

/// Les titres lus, mois par mois. L'historique ne garde que les 400 dernières lectures : sans ce relevé,
/// le bilan de l'année oublierait les premiers mois. Même calcul que MonthLedger.kt et journal.py.
struct MonthLedger: Codable, Equatable {
    struct Title: Codable, Equatable {
        var title: String
        var video: Bool
        var seconds = 0.0
        var plays = 0
    }

    static let titles = 200
    static let kept = 25

    /// « 2027-01 » → chemin → titre.
    private(set) var months: [String: [String: Title]] = [:]

    mutating func add(month: String, path: String, title: String, video: Bool, seconds: Double, play: Bool) {
        var list = months[month] ?? [:]
        // Mois plein : le titre le moins lu laisse sa place.
        if list[path] == nil, list.count >= Self.titles,
           let least = list.min(by: { ($0.value.seconds, $0.key) < ($1.value.seconds, $1.key) }) { list[least.key] = nil }
        var item = list[path] ?? Title(title: title, video: video)
        item.seconds += seconds
        if play { item.plays += 1 }
        list[path] = item
        months[month] = list
        if months.count > Self.kept, let oldest = months.keys.min() { months[oldest] = nil }
    }

    /// Une lecture retirée de l'historique disparaît aussi du bilan.
    mutating func forget(month: String, path: String, seconds: Double) {
        guard var item = months[month]?[path] else { return }
        item.seconds -= seconds
        item.plays -= 1
        months[month]?[path] = item.plays > 0 && item.seconds >= 8 ? item : nil
    }
}
