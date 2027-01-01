import Foundation

/// Journal de lecture : ce qui a été lu, quand et combien de temps. Sert à l'historique et aux statistiques.
/// Reste sur l'appareil. Même calcul que PlayJournal.kt et journal.py.
struct PlayJournal: Codable, Equatable {
    struct Event: Codable, Equatable, Identifiable {
        var path: String
        var title: String
        var video: Bool
        /// Début, en secondes depuis 1970.
        var start: Double
        /// Temps vraiment lu.
        var seconds: Double
        var id: String { "\(start)" + path }
    }

    struct Day: Codable, Equatable {
        var video = 0.0
        var audio = 0.0
        var total: Double { video + audio }
    }

    private static let most = 400

    /// Du plus récent au plus ancien.
    var events: [Event] = []
    /// « 2026-12-25 » → temps lu ce jour-là.
    var days: [String: Day] = [:]
    var video = 0.0
    var audio = 0.0
    /// Relevé mois par mois, pour les bilans ; absent des anciens journaux.
    var ledger: MonthLedger?
    private var last = 0.0

    private enum CodingKeys: String, CodingKey { case events, days, video, audio, ledger }

    /// Appelé régulièrement pendant la lecture (au moins toutes les cinq secondes). `now` : secondes depuis 1970.
    mutating func touch(path: String, title: String, isVideo: Bool, now: Double, day: String) {
        let gap = now - last
        if let current = events.first, current.path == path, gap >= 0, gap < 1800, last > 0 {
            if gap < 1 { return }
            last = now
            guard gap <= 6 else { return }            // une pause : elle ne compte pas
            let before = events[0].seconds
            events[0].seconds += gap
            // Compté à partir de 8 secondes, comme dans l'historique.
            if before + gap >= 8 {
                if ledger == nil { ledger = MonthLedger() }
                ledger?.add(month: String(day.prefix(7)), path: path, title: title, video: isVideo, seconds: before < 8 ? before + gap : gap, play: before < 8)
            }
            if isVideo { video += gap; days[day, default: Day()].video += gap } else { audio += gap; days[day, default: Day()].audio += gap }
            return
        }
        // Un morceau passé tout de suite n'est pas « écouté ».
        if let previous = events.first, previous.seconds < 8 { events.removeFirst() }
        events.insert(Event(path: path, title: title, video: isVideo, start: now, seconds: 0), at: 0)
        if events.count > Self.most { events.removeLast(events.count - Self.most) }
        if days.count > Self.most { for key in days.keys.sorted().prefix(days.count - Self.most) { days[key] = nil } }
        last = now
    }

    /// Titres les plus lus, temps cumulé.
    func top(_ count: Int, video: Bool? = nil) -> [(path: String, title: String, seconds: Double)] {
        var sums: [String: (title: String, seconds: Double, order: Int)] = [:]
        for (k, event) in events.enumerated() where video == nil || event.video == video {
            let known = sums[event.path]
            sums[event.path] = (known?.title ?? event.title, (known?.seconds ?? 0) + event.seconds, known?.order ?? k)
        }
        return sums.filter { $0.value.seconds >= 8 }.sorted { ($0.value.seconds, -$0.value.order) > ($1.value.seconds, -$1.value.order) }
            .prefix(count).map { ($0.key, $0.value.title, $0.value.seconds) }
    }

    /// Jours d'affilée avec au moins une minute de lecture. `recent` : les jours, d'aujourd'hui en remontant.
    func streak(_ recent: [String]) -> Int {
        var count = 0
        for (k, day) in recent.enumerated() {
            if (days[day]?.total ?? 0) >= 60 { count += 1 } else if k > 0 { break }     // aujourd'hui n'est pas fini
        }
        return count
    }
}
