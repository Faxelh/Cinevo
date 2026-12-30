import SwiftUI

/// Séance à deux : la même vidéo au même instant sur deux appareils du même Wi-Fi.
/// Le moteur (party.py) décide ; ici, on lui dit deux fois par seconde ce que fait le lecteur, et on lui obéit.
final class WatchParty: ObservableObject {
    static let shared = WatchParty()
    static let settingKey = "watchParty"

    @Published private(set) var code = ""
    @Published private(set) var together = false
    @Published private(set) var same = false
    @Published private(set) var waiting = false
    @Published private(set) var busy = false
    @Published var message: String?

    private weak var video: VideoPlayerModel?
    private var timer: Timer?
    private var asking = false

    var active: Bool { together || !code.isEmpty }

    func open(_ video: VideoPlayerModel) {
        self.video = video
        message = nil
        send(["do": "open"]) { [weak self] result in
            if !jsonBool(result["ok"]) { self?.message = L("Impossible d'ouvrir une séance. Vérifiez le Wi-Fi.") }
            self?.start()
        }
    }

    func join(_ text: String, _ video: VideoPlayerModel) {
        self.video = video
        busy = true
        message = nil
        // Chercher l'autre appareil peut prendre quelques secondes : hors de la file rapide du moteur.
        send(["do": "join", "code": text], slow: true) { [weak self] result in
            guard let self else { return }
            self.busy = false
            if jsonString(result["failed"]) == "code" {
                self.message = L("Ce code n'est pas complet.")
            } else if result["failed"] != nil {
                self.message = L("Séance introuvable. Vérifiez le code et le Wi-Fi.")
            } else {
                self.start()
            }
        }
    }

    func leave() {
        timer?.invalidate()
        timer = nil
        send(["do": "leave"])
    }

    private func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard !asking else { return }
        guard let video, let track = video.current else { return leave() }
        asking = true
        send(["do": "tick", "path": track.path, "duration": video.duration, "playing": video.isPlaying, "position": video.currentTime]) { [weak self] result in
            guard let self else { return }
            self.asking = false
            if let order = result["order"] as? [String: Any], let position = jsonDouble(order["position"]), self.video?.current?.path == track.path {
                let playing = jsonBool(order["playing"])
                if abs(video.currentTime - position) > 0.3 { video.seek(to: position) }
                if playing != video.isPlaying { if playing { video.play() } else { video.pause() } }
            }
            if !self.together, self.code.isEmpty {
                self.timer?.invalidate()
                self.timer = nil
                if jsonBool(result["ended"]) { video.notice = L("La séance à deux est terminée.") }
            }
        }
    }

    private func send(_ values: [String: Any], slow: Bool = false, done: (([String: Any]) -> Void)? = nil) {
        PythonEngine.shared.run("party", values, slow: slow) { [weak self] result in
            guard let self else { return }
            if result["together"] != nil {
                let before = self.together
                func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<WatchParty, Value>, _ value: Value) {
                    if self[keyPath: path] != value { self[keyPath: path] = value }
                }
                set(\.code, jsonString(result["code"]) ?? "")
                set(\.together, jsonBool(result["together"]))
                set(\.same, jsonBool(result["same"]))
                set(\.waiting, jsonBool(result["waiting"]))
                if !before, self.together { self.video?.notice = L("Vous regardez à deux.") }
            }
            done?(result)
        }
    }
}

struct PartyPanel: View {
    @ObservedObject private var party = WatchParty.shared
    let video: VideoPlayerModel
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            Form {
                if party.together {
                    Section {
                        if party.same {
                            Label(L("Vous regardez à deux."), systemImage: "person.2.fill").foregroundColor(.green)
                        } else {
                            Label(party.waiting ? L("Connexion…") : L("Ouvrez la même vidéo sur les deux appareils."), systemImage: "exclamationmark.triangle")
                                .foregroundColor(.orange)
                        }
                        Button(L("Quitter la séance"), role: .destructive) { party.leave() }
                    }
                } else {
                    Section {
                        if party.code.isEmpty {
                            Button(L("Ouvrir une séance")) { party.open(video) }
                        } else {
                            VStack(spacing: 6) {
                                Text(party.code).font(.system(size: 24, weight: .bold, design: .monospaced))
                                    .minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled)
                                Text(L("Donnez ce code à l'autre personne. Il sert une seule fois.")).font(.ui(size: 13)).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                            Button(L("Annuler"), role: .cancel) { party.leave() }
                        }
                    }
                    Section {
                        HStack {
                            CodeField(text: $typed)
                            if party.busy { ProgressView() } else {
                                Button(L("Rejoindre")) { party.join(typed, video) }.disabled(typed.count < 19)
                            }
                        }
                        if let message = party.message {
                            Label(message, systemImage: "exclamationmark.triangle").foregroundColor(.orange)
                        }
                    } header: { Text(L("Rejoindre une séance")) }
                }
                Section {} footer: {
                    Text(L("Les deux appareils ont la même vidéo et sont sur le même Wi-Fi. Lecture, pause et avance se font ensemble. Seuls ces ordres circulent, chiffrés : ni image, ni son, ni nom de fichier."))
                }
            }
            .navigationTitle(L("Séance à deux"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Code de 16 signes : les tirets se mettent tout seuls, tous les quatre signes.
struct CodeField: View {
    @Binding var text: String

    var body: some View {
        TextField(L("Code de l'autre appareil"), text: $text)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.system(size: 17, design: .monospaced))
            .onChange(of: text) { new in
                let signs = Array(new.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(16))
                let shown = stride(from: 0, to: signs.count, by: 4).map { String(signs[$0..<min($0 + 4, signs.count)]) }.joined(separator: "-")
                if shown != new { text = shown }
            }
    }
}
