import SwiftUI

/// Valise de voyage : une sélection proposée pour la durée du trajet. Rien n'est téléchargé ni effacé sans accord.
struct SuitcaseView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hours = 3
    @State private var minutes = 0
    @State private var plan: Plan?
    @State private var chosen: Set<String> = []
    @State private var jobs: Set<String> = []
    @State private var sizes: [String: (duration: Double, size: Double)] = [:]
    @State private var looking = false
    @State private var done = ""

    private struct Waiting: Identifiable {
        let id: String
        let title: String
    }

    private struct Plan {
        let free: Double
        let waiting: [Waiting]
    }

    private var wanted: Double { Double(hours * 60 + minutes) * 60 }
    private var videos: [Track] { model.videos.filter { $0.exists && !$0.isFolder } }

    private func left(_ track: Track) -> Double {
        let length = MediaLibrary.shared.duration(track) ?? 0, position = VideoPlayerModel.savedPosition(forPath: track.path) ?? 0
        return position < length ? length - position : length
    }

    private var total: Double {
        videos.filter { chosen.contains($0.path) }.reduce(0) { $0 + left($1) } + jobs.reduce(0) { $0 + (sizes[$1]?.duration ?? 0) }
    }
    private var weight: Double { jobs.reduce(0) { $0 + (sizes[$1]?.size ?? 0) } }

    var body: some View {
        SettingsForm(page: .suitcase) {
            Section {
                Stepper(L("{n} h", ["n": "\(hours)"]), value: $hours, in: 0...24)
                Stepper("\(minutes) min", value: $minutes, in: 0...45, step: 15)
                Button(L("Préparer ma valise"), action: prepare).disabled(wanted == 0)
            } header: {
                Text(L("Durée du trajet"))
            } footer: {
                Text(L("Cinevo propose, vous décidez : rien n'est téléchargé ni effacé sans votre accord."))
            }
            if let plan { proposal(plan) }
            if !done.isEmpty { Section { Label(done, systemImage: "checkmark.circle.fill").foregroundColor(.green) } }
        }
    }

    @ViewBuilder private func proposal(_ plan: Plan) -> some View {
        Section {
            HStack {
                Text(L("Choisi"))
                Spacer()
                Text("\(Fmt.duration(total)) / \(Fmt.duration(wanted))").foregroundColor(total >= wanted ? .green : .orange).monospacedDigit()
            }
            HStack {
                Text(L("Place libre"))
                Spacer()
                Text(Fmt.size(plan.free)).foregroundColor(weight > plan.free ? .red : .secondary)
            }
        }
        Section(L("Déjà sur l'appareil")) {
            // Les choisies d'abord ; le reste peut être ajouté.
            ForEach(videos.sorted { (chosen.contains($0.path) ? 0 : 1) < (chosen.contains($1.path) ? 0 : 1) }.prefix(60)) { track in
                row(track.title, Fmt.duration(left(track)), chosen.contains(track.path)) { toggle(&chosen, track.path) }
            }
            if videos.isEmpty { Text(L("Aucune vidéo dans la bibliothèque.")).foregroundColor(.secondary) }
        }
        if !plan.waiting.isEmpty {
            Section {
                ForEach(plan.waiting) { item in
                    let known = sizes[item.id]
                    row(item.title, known.map { $0.size > 0 ? "\(Fmt.duration($0.duration)) · \(Fmt.size($0.size))" : L("Taille inconnue") } ?? "", jobs.contains(item.id)) {
                        toggle(&jobs, item.id)
                    }
                }
                if sizes.isEmpty {
                    Button(action: look) {
                        HStack {
                            Text(L("Regarder leur durée et leur taille"))
                            if looking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(looking)
                }
            } header: {
                Text(L("À télécharger (mis « Plus tard »)"))
            }
        }
        Section {
            Button(jobs.isEmpty ? L("Créer la playlist « Voyage »") : L("Créer la playlist et télécharger {n} vidéo(s)", ["n": "\(jobs.count)"]), action: pack)
                .disabled(chosen.isEmpty && jobs.isEmpty)
        }
    }

    private func row(_ title: String, _ detail: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundColor(on ? .brand : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary).lineLimit(2)
                    if !detail.isEmpty { Text(detail).font(.ui(size: 12)).foregroundColor(.secondary) }
                }
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ id: String) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }

    private func described(_ list: [Track]) -> [[String: Any]] {
        list.map {
            ["path": $0.path, "title": $0.title, "thumbnail": $0.thumbnail ?? "", "duration": MediaLibrary.shared.duration($0) ?? 0,
             "position": VideoPlayerModel.savedPosition(forPath: $0.path) ?? 0, "watched": SeriesStore.shared.isWatched($0)]
        }
    }

    private func prepare() {
        done = ""
        PythonEngine.shared.run("suitcase", ["do": "plan", "minutes": wanted / 60, "videos": described(videos)]) { result in
            chosen = Set((result["chosen"] as? [Any] ?? []).compactMap { jsonString($0) })
            jobs = []
            sizes = [:]
            plan = Plan(free: jsonDouble(result["free"]) ?? 0, waiting: (result["waiting"] as? [[String: Any]] ?? []).map {
                Waiting(id: jsonString($0["id"]) ?? "", title: jsonString($0["title"]) ?? "")
            })
        }
    }

    /// Lit seulement les pages des vidéos (quelques Ko), sans rien télécharger.
    private func look() {
        guard let plan else { return }
        looking = true
        PythonEngine.shared.run("suitcase", ["do": "look", "jobs": plan.waiting.map(\.id), "missing": max(0, wanted - total)], slow: true) { result in
            looking = false
            for item in result["found"] as? [[String: Any]] ?? [] {
                sizes[jsonString(item["id"]) ?? ""] = (jsonDouble(item["duration"]) ?? 0, jsonDouble(item["size"]) ?? 0)
            }
            jobs = Set((result["chosen"] as? [Any] ?? []).compactMap { jsonString($0) })
        }
    }

    private func pack() {
        let list = videos.filter { chosen.contains($0.path) }
        PythonEngine.shared.run("suitcase", ["do": "pack", "name": L("Voyage"), "videos": described(list), "jobs": Array(jobs)]) { result in
            done = L("Playlist « Voyage » prête : {n} vidéo(s).", ["n": "\(Int(jsonDouble(result["added"]) ?? 0))"])
            plan = nil
            model.refreshLibrary()
        }
    }
}
