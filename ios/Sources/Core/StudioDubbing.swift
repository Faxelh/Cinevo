import Foundation
import Security

/// « Doublage studio » : comme les traductions Meta AI de Facebook, la vidéo est doublée dans
/// une autre langue AVEC LES VOIX D'ORIGINE (clonées), sans garder l'ancienne voix.
/// Le travail est fait en ligne par ElevenLabs (clé personnelle, payante à l'usage) :
/// la vidéo est envoyée, doublée, puis la version doublée revient et rejoint la bibliothèque
/// à côté de l'originale (« Titre (FR).mp4 »). L'original n'est jamais modifié.
final class StudioDubbing: ObservableObject {
    static let shared = StudioDubbing()

    enum Stage: Equatable {
        case idle
        case uploading(Double)
        case dubbing(String)
        case downloading
        case done(URL)
        case failed(String)
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var trackPath: String?
    private var cancelled = false

    private static let account = "elevenlabs-dubbing"
    private static let base = "https://api.elevenlabs.io/v1/dubbing"

    static var apiKey: String? {
        get {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: account,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
                  let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
            return key
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
            SecItemDelete(base as CFDictionary)
            guard let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(value.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    var busy: Bool {
        switch stage {
        case .uploading, .dubbing, .downloading: return true
        default: return false
        }
    }

    func cancel() {
        cancelled = true
        stage = .idle
        trackPath = nil
    }

    /// Lance le doublage de la vidéo dans la langue choisie (code ISO 639-1 : "fr", "en"…).
    func start(video: URL, title: String, language: String, completion: @escaping (URL?) -> Void) {
        guard let key = Self.apiKey else {
            stage = .failed(L("Ajoutez votre clé ElevenLabs."))
            return
        }
        cancelled = false
        trackPath = video.path
        stage = .uploading(0)
        Task {
            do {
                let id = try await upload(video: video, title: title, language: language, key: key)
                let ready = try await waitUntilDubbed(id: id, key: key)
                guard ready, !cancelled else { return }
                await MainActor.run { self.stage = .downloading }
                let target = try await download(id: id, language: language, next: video, key: key)
                await MainActor.run {
                    self.stage = .done(target)
                    completion(target)
                }
            } catch {
                await MainActor.run {
                    guard !self.cancelled else { return }
                    self.stage = .failed((error as? Failure)?.message ?? error.localizedDescription)
                }
            }
        }
    }

    struct Failure: Error {
        let message: String
    }

    private func check(_ response: URLResponse, data: Data?) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let detail = data.flatMap { String(data: $0, encoding: .utf8) }?.prefix(200) ?? ""
            switch code {
            case 401: throw Failure(message: L("Clé refusée par ElevenLabs. Vérifiez-la."))
            case 402, 429: throw Failure(message: L("Crédits ElevenLabs épuisés ou quota atteint."))
            default: throw Failure(message: L("ElevenLabs a répondu {code}.", ["code": "\(code)"]) + (detail.isEmpty ? "" : " \(detail)"))
            }
        }
    }

    /// Envoi en plusieurs parties, écrit sur disque pour ne pas charger la vidéo en mémoire.
    private func upload(video: URL, title: String, language: String, key: String) async throws -> String {
        let boundary = "Cinevo-\(UUID().uuidString)"
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("dub-\(UUID().uuidString).body")
        defer { try? FileManager.default.removeItem(at: body) }
        FileManager.default.createFile(atPath: body.path, contents: nil)
        let out = try FileHandle(forWritingTo: body)
        func text(_ name: String, _ value: String) {
            out.write(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        text("target_lang", language)
        text("source_lang", "auto")
        text("num_speakers", "0")
        text("watermark", "false")
        text("name", String(title.prefix(80)))
        let mime = video.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4"
        out.write(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(video.lastPathComponent)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        let input = try FileHandle(forReadingFrom: video)
        while let chunk = try input.read(upToCount: 4 << 20), !chunk.isEmpty {
            out.write(chunk)
        }
        try input.close()
        out.write(Data("\r\n--\(boundary)--\r\n".utf8))
        try out.close()

        var request = URLRequest(url: URL(string: Self.base)!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 600
        let watcher = UploadProgress { value in
            DispatchQueue.main.async { if !self.cancelled { self.stage = .uploading(value) } }
        }
        let session = URLSession(configuration: .default, delegate: watcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.upload(for: request, fromFile: body)
        try check(response, data: data)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["dubbing_id"] as? String else {
            throw Failure(message: L("Réponse inattendue d'ElevenLabs."))
        }
        return id
    }

    /// Attend la fin du doublage (quelques minutes selon la durée de la vidéo).
    private func waitUntilDubbed(id: String, key: String) async throws -> Bool {
        var request = URLRequest(url: URL(string: "\(Self.base)/\(id)")!)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        for _ in 0..<360 {
            if cancelled { return false }
            let (data, response) = try await URLSession.shared.data(for: request)
            try check(response, data: data)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let status = (json["status"] as? String ?? "").lowercased()
            if status == "dubbed" { return true }
            if status == "failed" || (json["error"] as? String).map({ !$0.isEmpty }) == true {
                throw Failure(message: (json["error"] as? String) ?? L("Le doublage a échoué."))
            }
            await MainActor.run { self.stage = .dubbing(status) }
            try await Task.sleep(nanoseconds: 10_000_000_000)
        }
        throw Failure(message: L("Le doublage prend trop de temps. Réessayez plus tard."))
    }

    /// Récupère la vidéo doublée et la range à côté de l'originale.
    private func download(id: String, language: String, next video: URL, key: String) async throws -> URL {
        var request = URLRequest(url: URL(string: "\(Self.base)/\(id)/audio/\(language)")!)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        request.timeoutInterval = 600
        let (temporary, response) = try await URLSession.shared.download(for: request)
        try check(response, data: nil)
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        let ext = type.contains("audio") || type.contains("mpeg") ? "mp3" : "mp4"
        let stem = video.deletingPathExtension().lastPathComponent
        var target = video.deletingLastPathComponent().appendingPathComponent("\(stem) (\(language.uppercased())).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = video.deletingLastPathComponent().appendingPathComponent("\(stem) (\(language.uppercased()) \(index)).\(ext)")
            index += 1
        }
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }
}

/// Avancement de l'envoi (0…1).
private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    let report: (Double) -> Void
    init(report: @escaping (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
