/// Sélection en glissant : le premier élément touché décide (choisir ou retirer), tout ce qui est entre lui et le doigt
/// le suit, et ce que le doigt quitte redevient comme avant. Même calcul que SweepRange.kt.
struct SweepRange {
    let before: Set<String>
    let selecting: Bool

    init(before: Set<String>, first: String) {
        self.before = before
        selecting = !before.contains(first)
    }

    func result(_ covered: [String]) -> Set<String> {
        selecting ? before.union(covered) : before.subtracting(covered)
    }

    /// Vitesse du défilement automatique près des bords (-1 à 1) ; 0 au milieu.
    static func pull(_ y: Double, top: Double, bottom: Double, zone: Double) -> Double {
        if bottom - top < zone * 3 { return 0 }
        if y < top + zone { return -min(1, (top + zone - y) / zone) }
        if y > bottom - zone { return min(1, (y - bottom + zone) / zone) }
        return 0
    }
}
