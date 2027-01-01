import SwiftUI

/// Réglages › Aide et à propos › Bilan de santé. Le moteur regarde (checkup.py), cette page le dit.
struct CheckupView: View {
    private struct Point: Identifiable {
        let id: String
        let level: String
        let count: Int
        let size: Double
    }

    @State private var points: [Point] = []
    @State private var looking = true
    @State private var freed: Double?

    private var worries: Int { points.filter { $0.level != "ok" }.count }
    private var leftovers: Double { points.first { $0.id == "leftovers" && $0.level != "ok" }?.size ?? 0 }

    var body: some View {
        SettingsForm(page: .checkup) {
            Section {
                HStack(spacing: 14) {
                    if looking {
                        ProgressView().frame(width: 34, height: 34)
                    } else {
                        Image(systemName: worries == 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .font(.ui(size: 30)).foregroundColor(worries == 0 ? .green : .orange)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(looking ? L("Vérification…") : worries == 0 ? L("Tout va bien.") : L("{n} point(s) à regarder", ["n": "\(worries)"]))
                            .font(.ui(size: 18, weight: .bold))
                        if let freed, freed > 0 {
                            Text(L("{size} libérés.", ["size": Fmt.size(freed)])).font(.ui(size: 13)).foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                ForEach(points) { point in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: point.level == "ok" ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundColor(point.level == "ok" ? .green : point.level == "bad" ? .red : .orange)
                        Text(text(point)).font(.ui(size: 15))
                    }
                }
            }
            Section {
                if leftovers > 0 {
                    Button(L("Nettoyer les restes ({size})", ["size": Fmt.size(leftovers)])) { look(fix: true) }
                }
                Button(L("Vérifier à nouveau")) { look(fix: false) }
            }
            .disabled(looking)
        }
        .onAppear { look(fix: false) }
    }

    private func look(fix: Bool) {
        looking = true
        PythonEngine.shared.run("checkup", ["fix": fix], slow: true) { result in
            points = (result["points"] as? [[String: Any]] ?? []).map {
                Point(id: jsonString($0["key"]) ?? "", level: jsonString($0["level"]) ?? "ok",
                      count: ($0["count"] as? NSNumber)?.intValue ?? 0, size: ($0["size"] as? NSNumber)?.doubleValue ?? 0)
            }
            freed = (result["freed"] as? NSNumber)?.doubleValue
            looking = false
        }
    }

    private func text(_ point: Point) -> String {
        let good = point.level == "ok"
        let n = ["n": "\(point.count)"], size = ["size": Fmt.size(point.size)]
        switch point.id {
        case "storage": return good ? L("Place libre : {size}", size) : L("Place libre : {size}. C'est peu : supprimez ou compressez des vidéos.", size)
        case "library": return good ? L("Bibliothèque : {n} fichier(s), tous présents", n) : L("{n} fichier(s) introuvable(s) : supprimés ailleurs, ou carte débranchée", n)
        case "empty": return L("{n} fichier(s) vide(s), illisible(s)", n)
        case "leftovers": return good ? L("Aucun reste de téléchargement") : L("Restes de téléchargements interrompus : {size}", size)
        case "queue": return good ? L("Aucun téléchargement en échec") : L("{n} téléchargement(s) en échec dans la file", n)
        case "engine": return good ? L("Moteur de téléchargement récent : {n} jour(s)", n) : L("Moteur de téléchargement ancien : {n} jours. Regardez Mises à jour.", n)
        default: return good ? L("Copie de secours de la bibliothèque prête") : L("Copie de secours de la bibliothèque : créée au prochain changement")
        }
    }
}
