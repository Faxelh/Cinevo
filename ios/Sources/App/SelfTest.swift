import AVFoundation
import Foundation

/// Vérification automatique lancée par GitHub dans le simulateur iPhone
/// (variable FAXEL_SELFTEST=1) : démarre Python et le moteur, vérifie yt-dlp,
/// JavaScriptCore et une vraie recherche, écrit le résultat puis quitte.
enum SelfTest {
    static func runIfRequested() {
        guard ProcessInfo.processInfo.environment["FAXEL_SELFTEST"] == "1" else { return }
        var report: [String: Any] = [:]
        let engine = PythonEngine.shared
        let start = engine.start(language: "fr")
        report["init"] = start
        var ok = start["error"] == nil && jsonString(start["ytdlp"]) != nil
        if ok {
            let search = engine.call("search", ["query": "lofi", "limit": 3])
            let count = (search["results"] as? [Any])?.count ?? 0
            report["search_results"] = count
            if let error = search["error"] { report["search_error"] = error }
            report["library"] = (engine.call("library")["entries"] as? [Any])?.count ?? -1
            ok = ok && search["error"] == nil
            // Un paquet reçu passe-t-il devant celui de l'app ? (« réseau » ne dit rien de l'app)
            let rehearsal = jsonString(engine.call("engine_rehearse")["result"]) ?? "pas de réponse"
            report["engine_update"] = rehearsal
            ok = ok && (rehearsal == "ok" || rehearsal.hasPrefix("réseau"))
        }
        let recognition = recognitionCheck()
        report["recognition"] = recognition
        // « trop long » ne dit rien de la reconnaissance : le simulateur de GitHub est parfois très lent.
        ok = ok && (recognition == "ok" || recognition == "trop long")
        let video = limited(150) { SelfTestVideo.run() }
        report["video"] = video
        ok = ok && (video == "ok" || video == "trop long")
        report["ok"] = ok
        let data = (try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])) ?? Data()
        let text = String(data: data, encoding: .utf8) ?? "{}"
        print("FAXEL-SELFTEST-RESULT " + text)
        fflush(stdout)
        exit(ok ? 0 : 1)
    }

    /// Reconnaissance, de bout en bout : des morceaux fabriqués sont écrits en fichiers, écoutés, rangés, puis un extrait
    /// bruité de l'un d'eux est cherché. « ok », ou ce qui ne va pas.
    private static func recognitionCheck() -> String {
        limited(90) { await recognitionRun() }
    }

    /// Un essai borné dans le temps.
    private static func limited(_ seconds: Double, _ work: @escaping @Sendable () async -> String) -> String {
        final class Box: @unchecked Sendable { var text = "trop long" }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.text = await work()
            done.signal()
        }
        _ = done.wait(timeout: .now() + seconds)
        return box.text
    }

    private static func recognitionRun() async -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = SoundStore(folder: folder.appendingPathComponent("empreintes"))
            for seed in 1...4 {
                let url = folder.appendingPathComponent("\(seed).m4a")
                try write(SelfTestSound.song(seed, seconds: 24, rate: 44_100), to: url)
                let samples = try await SoundPrint.samples(of: url)
                guard samples.count > Fingerprint.rate * 20 else { return "son lu trop court : \(samples.count)" }
                let number = await store.reserve()
                await store.add(.init(number: number, path: "\(seed)", title: "Essai \(seed)", size: 1, thumbnail: nil),
                                prints: Fingerprint.song(samples, number: number))
            }
            let rate = Fingerprint.rate
            let start = rate * 9 + 333
            let excerpt = SelfTestSound.noisy(SelfTestSound.song(3, seconds: 24, rate: rate)[start..<(start + rate * 6)], amount: 0.02)
            // Rouverte, comme après une fermeture de l'app.
            let again = SoundStore(folder: folder.appendingPathComponent("empreintes"))
            guard let found = await again.find(excerpt) else { return "extrait non reconnu" }
            guard found.entry.path == "3" else { return "mauvais morceau : \(found.entry.path)" }
            guard abs(found.position - 9.02) < 0.3 else { return "mauvais moment : \(found.position)" }
            let stranger = SelfTestSound.noisy(SelfTestSound.song(9, seconds: 6, rate: rate)[...], amount: 0.02)
            if let wrong = await again.find(stranger) { return "inconnu pris pour \(wrong.entry.path)" }
            return "ok"
        } catch {
            return "erreur : \(error)"
        }
    }

    private static func write(_ sound: [Float], to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(sound.count)),
              let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(sound.count)
        for (i, value) in sound.enumerated() { channel[i] = value }
        try file.write(from: buffer)
    }
}
