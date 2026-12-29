import Foundation
import UIKit

/// Appareils associés et « Reprise partout », en Wi-Fi local. Le travail (chiffrement, réseau) est fait par le moteur
/// (link.py), le même sur les trois systèmes ; ici, on dit seulement quand se réveiller et ce qui est regardé.
final class DeviceLink: ObservableObject {
    static let shared = DeviceLink()

    struct Peer: Identifiable, Equatable {
        let id: String
        let name: String
        let seen: Double
    }

    struct Mark {
        let position: Double
        let name: String
        let audio: String
        let subtitles: String
    }

    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: "deviceLink")
    @Published private(set) var name = ""
    @Published private(set) var peers: [Peer] = []
    @Published private(set) var code = ""
    @Published private(set) var codeLeft = 0
    @Published private(set) var lastSync = 0.0
    @Published private(set) var busy = false

    private var timer: Timer?
    private var lastMark: (path: String, at: Date)?

    // MARK: Réveil

    /// App à l'écran (après l'ouverture) : on écoute, et on échange chaque minute. Rien si la fonction est éteinte.
    func wake() {
        guard isOn else { return }
        sync()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.sync() }
    }

    /// App en arrière-plan : plus rien n'écoute.
    func sleep() {
        timer?.invalidate()
        timer = nil
        if isOn { send(["do": "sleep"]) }
    }

    func sync(_ done: ((Int) -> Void)? = nil) {
        guard isOn else { return }
        send(["do": "sync"]) { done?(Int(jsonDouble($0["reached"]) ?? 0)) }
    }

    // MARK: Réglages

    func refresh() { send([:]) }

    func set(on: Bool? = nil, name: String? = nil) {
        var values: [String: Any] = ["do": "set"]
        if let on { values["on"] = on }
        if let name { values["name"] = name }
        send(values) { [weak self] _ in
            guard let self, let on else { return }
            if on { self.wake() } else { self.timer?.invalidate(); self.timer = nil }
        }
    }

    func showCode() { send(["do": "code"]) { [weak self] _ in self?.wake() } }
    func hideCode() { send(["do": "cancel"]) }
    func forget(_ peer: Peer) { send(["do": "forget", "peer": peer.id]) }

    /// Nom de l'appareil trouvé, ou nil.
    func join(_ code: String, done: @escaping (String?, _ badCode: Bool) -> Void) {
        busy = true
        send(["do": "join", "code": code]) { [weak self] result in
            self?.busy = false
            let joined = jsonString(result["joined"])
            if joined != nil { self?.wake() }
            done(joined, jsonString(result["failed"]) == "code")
        }
    }

    // MARK: Lecteur

    /// Note où on en est. `now` : pause, fermeture ou fin (envoyé tout de suite) ; sinon toutes les 30 secondes au plus.
    func mark(_ path: String, position: Double, duration: Double, audio: String, subtitles: String, now: Bool) {
        guard isOn else { return }
        if !now, let last = lastMark, last.path == path, Date().timeIntervalSince(last.at) < 30 { return }
        lastMark = (path, Date())
        send(["do": "mark", "path": path, "position": position, "duration": duration, "audio": audio, "subtitles": subtitles]) { [weak self] _ in
            if now { self?.sync() }
        }
    }

    /// Un autre appareil est-il allé plus loin (ou ailleurs) depuis ?
    func newer(_ path: String, duration: Double, since: Double, done: @escaping (Mark?) -> Void) {
        guard isOn else { return }
        send(["do": "newer", "path": path, "duration": duration, "since": since]) { result in
            guard let mark = result["mark"] as? [String: Any], let position = jsonDouble(mark["position"]) else { return done(nil) }
            done(Mark(position: position, name: jsonString(mark["name"]) ?? "?", audio: jsonString(mark["audio"]) ?? "",
                      subtitles: jsonString(mark["subtitles"]) ?? ""))
        }
    }

    private func send(_ values: [String: Any], done: (([String: Any]) -> Void)? = nil) {
        var values = values
        values["device"] = UIDevice.current.name
        // File lente du moteur : chercher un appareil ne retarde jamais le reste.
        PythonEngine.shared.run("link", values, slow: true) { [weak self] result in
            self?.apply(result)
            done?(result)
        }
    }

    private func apply(_ result: [String: Any]) {
        guard result["peers"] != nil else { return }
        let on = jsonBool(result["on"])
        if on != isOn { isOn = on }
        UserDefaults.standard.set(on, forKey: "deviceLink")
        name = jsonString(result["name"]) ?? name
        let found = (result["peers"] as? [[String: Any]] ?? []).map {
            Peer(id: jsonString($0["id"]) ?? "", name: jsonString($0["name"]) ?? "?", seen: jsonDouble($0["seen"]) ?? 0)
        }
        if found != peers { peers = found }
        code = jsonString(result["code"]) ?? ""
        codeLeft = Int(jsonDouble(result["code_left"]) ?? 0)
        lastSync = jsonDouble(result["last_sync"]) ?? 0
    }
}
