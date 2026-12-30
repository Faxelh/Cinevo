import Foundation

/// Règles de l'Espace enfant : durée, code et essais. Même calcul que kids.py et KidsRules.kt.
enum KidsRules {
    static func validCode(_ code: String) -> Bool {
        (4...8).contains(code.utf8.count) && code.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// Temps restant (secondes) ; nil : pas de limite.
    static func remaining(limitMinutes: Int, watched: Double) -> Double? {
        limitMinutes > 0 ? max(0, Double(limitMinutes) * 60 - watched) : nil
    }

    /// Une pause, une veille ou un changement d'heure ne comptent pas.
    static func counted(_ gap: Double) -> Double { gap > 0 && gap <= 5 ? gap : 0 }

    /// Attente avant un nouvel essai (secondes) : rien jusqu'à quatre erreurs, puis de plus en plus.
    static func wait(fails: Int) -> Double {
        fails < 5 ? 0 : min(900, 60 * pow(2, Double(min(fails, 20) - 5)))
    }
}
