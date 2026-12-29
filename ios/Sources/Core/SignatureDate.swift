import Foundation

/// Date de fin de la signature, lue dans `embedded.mobileprovision` (le fichier que SideStore met dans l'app).
/// Seulement Foundation : ce fichier est aussi compilé seul par les tests de GitHub (ios/Essais).
enum SignatureDate {
    enum Reading: Equatable {
        case until(Date)
        /// Pas de fichier dans l'app (simulateur, App Store…).
        case missing
        /// Fichier présent, mais aucune date sûre dedans.
        case unreadable
    }

    struct Reminder: Equatable {
        let hours: Int
        let date: Date
    }

    /// Le fichier est une enveloppe signée (CMS) : la fiche XML est écrite en clair à l'intérieur.
    static func read(_ data: Data?) -> Reading {
        guard let data else { return .missing }
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: Data(data[start.lowerBound..<end.upperBound]), format: nil),
              let fields = plist as? [String: Any],
              let until = fields["ExpirationDate"] as? Date else { return .unreadable }
        // Une fin avant le début n'a pas de sens : on ne l'affiche pas.
        if let created = fields["CreationDate"] as? Date, until <= created { return .unreadable }
        return .until(until)
    }

    /// Rappels encore à venir : 48 h puis 24 h avant la fin.
    static func reminders(until: Date, now: Date) -> [Reminder] {
        [48, 24].map { Reminder(hours: $0, date: until.addingTimeInterval(-Double($0) * 3600)) }
            .filter { $0.date > now }
    }

    /// Jours entiers restants (0 pendant les dernières 24 heures, et après la fin).
    static func daysLeft(until: Date, now: Date) -> Int {
        max(0, Int(until.timeIntervalSince(now) / 86_400))
    }
}
