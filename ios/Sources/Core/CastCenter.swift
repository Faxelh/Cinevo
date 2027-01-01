import SwiftUI

/// Regarder sur la TV (Google Cast). Le moteur (cast.py) parle à la TV et lui prête les fichiers par le Wi-Fi ;
/// ici, on montre ce qu'elle fait et on transmet les ordres.
final class CastCenter: ObservableObject {
    static let shared = CastCenter()

    struct Device: Identifiable, Equatable {
        let host: String
        let name: String
        var id: String { host }
    }

    struct Choice: Identifiable, Equatable {
        let id: Int
        let name: String
        let on: Bool
    }

    struct State: Equatable {
        var phase = "idle"
        var failure = ""
        var name = ""
        var playing = false
        var loading = false
        var position = 0.0
        var duration = 0.0
        var volume = 0.0
        var muted = false
        var index = 0
        var repeatMode = "off"
        var titles: [String] = []
        var paths: [String] = []
        var subtitles: [Choice] = []
        var audio: [Choice] = []
    }

    @Published private(set) var state = State()
    @Published private(set) var devices: [Device] = []
    @Published private(set) var searching = false

    private weak var video: VideoPlayerModel?
    private var timer: Timer?
    private var asking = false
    private let awakeKey = "cast"

    var casting: Bool { state.phase == "casting" }
    var active: Bool { casting || state.phase == "connecting" }

    func search() {
        guard !searching else { return }
        searching = true
        PythonEngine.shared.run("cast", ["do": "find"], slow: true) { [weak self] result in
            self?.searching = false
            self?.devices = (result["devices"] as? [[String: Any]] ?? []).compactMap { item in
                guard let host = jsonString(item["host"]) else { return nil }
                return Device(host: host, name: jsonString(item["name"]) ?? host)
            }
        }
    }

    func start(_ device: Device, _ video: VideoPlayerModel) {
        self.video = video
        video.pause()
        var values: [String: Any] = [
            "do": "start", "host": device.host, "name": device.name, "index": video.index, "position": video.currentTime,
            "items": video.items.map { ["path": $0.path, "title": MediaLibrary.shared.title($0)] },
            "auto": UserDefaults.standard.object(forKey: "autoSubtitles") as? Bool ?? true,
            "subtitle": video.selectedExternal?.path ?? "", "delay": video.subtitleDelay,
        ]
        if let second = video.secondSubtitle { values["second"] = second.path }
        state = State(phase: "connecting", name: device.name)
        ScreenAwake.set(awakeKey, true)
        // Lire les sous-titres de toute une saison peut prendre un instant.
        PythonEngine.shared.run("cast", values, slow: true) { [weak self] result in
            self?.take(result)
            self?.watch()
        }
    }

    func order(_ what: String, _ value: Any? = nil) {
        var values: [String: Any] = ["do": what]
        if let value { values["value"] = value }
        PythonEngine.shared.run("cast", values) { [weak self] result in self?.take(result) }
    }

    /// Retour sur l'iPhone, à l'endroit où en était la TV.
    func stop(back: Bool = true) {
        guard active || state.phase == "failed" else { return }
        let last = state
        timer?.invalidate()
        timer = nil
        ScreenAwake.set(awakeKey, false)
        state = State()
        PythonEngine.shared.run("cast", ["do": "stop"], slow: true)
        guard back, last.phase == "casting", let video else { return }
        resume(video, last)
    }

    private func resume(_ video: VideoPlayerModel, _ last: State) {
        guard last.paths.indices.contains(last.index), let place = video.items.firstIndex(where: { $0.path == last.paths[last.index] }) else { return }
        if place != video.index { video.playEpisode(at: place) }
        if last.position > 1 { video.seek(to: last.position) }
    }

    private func watch() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.asking else { return }
            self.asking = true
            PythonEngine.shared.run("cast", ["do": "status"]) { result in
                self.asking = false
                if self.timer != nil { self.take(result) }
            }
        }
    }

    private func take(_ result: [String: Any]) {
        guard let phase = jsonString(result["phase"]), active || phase == "failed" else { return }
        func choices(_ key: String) -> [Choice] {
            (result[key] as? [[String: Any]] ?? []).compactMap { item in
                guard let id = item["id"] as? Int else { return nil }
                return Choice(id: id, name: jsonString(item["name"]) ?? "", on: jsonBool(item["on"]))
            }
        }
        let before = state
        let queue = result["queue"] as? [[String: Any]] ?? []
        let doing = jsonString(result["state"]) ?? ""
        let new = State(phase: phase, failure: jsonString(result["failure"]) ?? "", name: jsonString(result["name"]) ?? before.name,
                        playing: doing == "PLAYING", loading: doing == "BUFFERING" || doing == "LOADING",
                        position: jsonDouble(result["position"]) ?? 0, duration: jsonDouble(result["duration"]) ?? 0,
                        volume: jsonDouble(result["volume"]) ?? 0, muted: jsonBool(result["muted"]),
                        index: result["index"] as? Int ?? 0, repeatMode: jsonString(result["repeat"]) ?? "off",
                        titles: queue.map { jsonString($0["title"]) ?? "" }, paths: queue.map { jsonString($0["path"]) ?? "" },
                        subtitles: choices("subtitles"), audio: choices("audio"))
        if new != state { state = new }
        if phase == "failed" {
            timer?.invalidate()
            timer = nil
            ScreenAwake.set(awakeKey, false)
            if before.phase == "casting", let video { resume(video, before) }
        }
    }
}

struct CastPanel: View {
    @ObservedObject private var cast = CastCenter.shared
    let video: VideoPlayerModel
    @State private var place: Double?
    @State private var volume: Double?

    var body: some View {
        NavigationStack {
            List {
                if cast.active { remote } else { choose }
                Section {} footer: {
                    Text(L("La TV et l'appareil sont sur le même Wi-Fi. Gardez Cinevo ouvert à l'écran : c'est lui qui envoie la vidéo. Le Coffre n'est jamais envoyé."))
                }
            }
            .navigationTitle(L("Regarder sur la TV"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { if !cast.active { cast.search() } }
    }

    @ViewBuilder private var choose: some View {
        if cast.state.phase == "failed" {
            Section {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundColor(.orange)
            }
        }
        Section {
            ForEach(cast.devices) { device in
                Button { cast.start(device, video) } label: { Label(device.name, systemImage: "tv") }
            }
            if cast.searching {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(L("Recherche des TV…")).foregroundColor(.secondary)
                }
            } else {
                if cast.devices.isEmpty {
                    Text(L("Aucune TV avec Google Cast trouvée. Vérifiez qu'elle est allumée et sur le même Wi-Fi.")).foregroundColor(.secondary)
                }
                Button(L("Chercher à nouveau")) { cast.search() }
            }
        } header: { Text("Google Cast") }
    }

    private var reason: String {
        switch cast.state.failure {
        case "format": return L("La TV ne sait pas lire cette vidéo.")
        case "pris": return L("La diffusion a été arrêtée sur la TV.")
        default: return L("La connexion avec la TV est coupée.")
        }
    }

    @ViewBuilder private var remote: some View {
        let state = cast.state
        Section {
            Label(state.phase == "connecting" ? L("Connexion à {name}…", ["name": state.name]) : L("Sur {name}", ["name": state.name]), systemImage: "tv")
                .foregroundColor(.brand)
            if cast.casting {
                if state.titles.indices.contains(state.index) {
                    Text(state.titles[state.index]).font(.ui(.headline)).lineLimit(2)
                }
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { min(place ?? state.position, max(state.duration, 1)) }, set: { place = $0 }), in: 0...max(state.duration, 1)) { editing in
                        if !editing, let target = place {
                            cast.order("seek", target)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { place = nil }
                        }
                    }
                    .accessibilityLabel(L("Position"))
                    HStack {
                        Text(Fmt.clock(place ?? state.position))
                        Spacer()
                        Text(Fmt.clock(state.duration))
                    }
                    .font(.ui(size: 12)).foregroundColor(.secondary).monospacedDigit()
                }
                HStack {
                    key("backward.end.fill", L("Vidéo précédente")) { cast.order("previous") }.disabled(state.index == 0)
                    key("gobackward.10", L("Reculer de 10 s")) { cast.order("seek", max(0, state.position - 10)) }
                    key(state.playing ? "pause.fill" : "play.fill", L("Lecture / pause"), size: 30) { cast.order(state.playing ? "pause" : "play") }
                    key("goforward.10", L("Avancer de 10 s")) { cast.order("seek", state.position + 10) }
                    key("forward.end.fill", L("Vidéo suivante")) { cast.order("next") }.disabled(state.index + 1 >= state.titles.count)
                }
                HStack {
                    Button { cast.order("mute", !state.muted) } label: { Image(systemName: state.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 34, height: 34) }
                        .accessibilityLabel(L("Son"))
                    Slider(value: Binding(get: { volume ?? state.volume }, set: { volume = $0 }), in: 0...1) { editing in
                        if !editing, let target = volume {
                            cast.order("volume", target)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { volume = nil }
                        }
                    }
                    .accessibilityLabel(L("Volume de la TV"))
                }
                .buttonStyle(.borderless)
            }
            Button(L("Arrêter la diffusion"), role: .destructive) { cast.stop() }
        }
        if cast.casting {
            Section {
                if !state.subtitles.isEmpty {
                    Picker(L("Sous-titres"), selection: Binding(get: { state.subtitles.first(where: \.on)?.id ?? 0 }, set: { cast.order("subtitle", $0) })) {
                        Text(L("Désactivés")).tag(0)
                        ForEach(state.subtitles) { Text($0.name).tag($0.id) }
                    }
                }
                if state.audio.count > 1 {
                    Picker(L("Piste audio"), selection: Binding(get: { state.audio.first(where: \.on)?.id ?? state.audio[0].id }, set: { cast.order("audio", $0) })) {
                        ForEach(state.audio) { Text($0.name).tag($0.id) }
                    }
                }
                Picker(L("Répétition"), selection: Binding(get: { state.repeatMode }, set: { cast.order("repeat", $0) })) {
                    Text(L("Aucune")).tag("off")
                    Text(L("Cette vidéo")).tag("one")
                    Text(L("Toute la liste")).tag("all")
                }
            }
            if state.titles.count > 1 {
                Section(L("File d'attente")) {
                    ForEach(Array(state.titles.enumerated()), id: \.offset) { number, title in
                        Button { cast.order("jump", number) } label: {
                            HStack {
                                Text(title).lineLimit(1).foregroundColor(number == state.index ? .brand : .primary)
                                Spacer()
                                if number == state.index { Image(systemName: "speaker.wave.2.fill").foregroundColor(.brand) }
                            }
                        }
                        .swipeActions {
                            if number != state.index { Button(L("Retirer"), role: .destructive) { cast.order("remove", number) } }
                        }
                    }
                }
            }
        }
    }

    private func key(_ icon: String, _ label: String, size: CGFloat = 21, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(size: size, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}
