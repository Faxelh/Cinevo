import AVFoundation
import Foundation
import MediaPlayer

/// Source « Musique de l'iPhone » : les morceaux de l'app Musique d'Apple (achetés ou synchronisés,
/// sans protection) apparaissent dans la bibliothèque. Un morceau est copié en cache au moment
/// de sa première lecture, puis lu comme les autres sons.
final class IPodLibrary: ObservableObject {
    static let shared = IPodLibrary()

    @Published private(set) var tracks: [Track] = []

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "useIPodLibrary") }
        set { UserDefaults.standard.set(newValue, forKey: "useIPodLibrary") }
    }

    var authorized: Bool { MPMediaLibrary.authorizationStatus() == .authorized }

    private static let folder: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = base.appendingPathComponent("MusiqueiPhone", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private var exporting: Set<String> = []

    /// Active ou coupe la source (demande l'accès la première fois).
    func setEnabled(_ on: Bool, completion: @escaping () -> Void) {
        guard on else {
            enabled = false
            tracks = []
            completion()
            return
        }
        MPMediaLibrary.requestAuthorization { status in
            DispatchQueue.main.async {
                self.enabled = status == .authorized
                self.scan(completion: completion)
            }
        }
    }

    func scan(completion: @escaping () -> Void) {
        guard enabled, authorized else {
            if !tracks.isEmpty { tracks = [] }
            completion()
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "fr_FR")
            formatter.dateFormat = "dd/MM/yyyy HH:mm"
            let items = MPMediaQuery.songs().items ?? []
            var found: [Track] = []
            for item in items {
                guard let asset = item.assetURL, !item.hasProtectedAsset else { continue }
                let id = String(item.persistentID)
                let path = Self.folder.appendingPathComponent(id + ".m4a").path
                found.append(Track([
                    "uid": "ipod-" + id,
                    "filepath": path,
                    "title": item.title ?? L("Sans titre"),
                    "uploader": item.artist ?? "",
                    "duration": item.playbackDuration,
                    "date": formatter.string(from: item.dateAdded),
                    "platform_name": L("Musique de l'iPhone"),
                    "media_type": "audio",
                    "exists": true,
                    "ipod_url": asset.absoluteString,
                ]))
            }
            found.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            DispatchQueue.main.async {
                if found != self.tracks { self.tracks = found }
                completion()
            }
        }
    }

    static func isIPod(_ track: Track) -> Bool { track.raw["ipod_url"] != nil }

    /// Copie le morceau en cache s'il ne l'est pas encore (première lecture).
    func prepare(_ track: Track, completion: @escaping (Bool) -> Void) {
        if FileManager.default.fileExists(atPath: track.path) { completion(true); return }
        guard let link = track.raw["ipod_url"] as? String, let source = URL(string: link),
              let export = AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetAppleM4A) else {
            completion(false)
            return
        }
        guard !exporting.contains(track.path) else { completion(false); return }
        exporting.insert(track.path)
        let target = URL(fileURLWithPath: track.path)
        let temporary = target.deletingPathExtension().appendingPathExtension("part.m4a")
        try? FileManager.default.removeItem(at: temporary)
        export.outputURL = temporary
        export.outputFileType = .m4a
        export.exportAsynchronously {
            let ok = export.status == .completed
            if ok { try? FileManager.default.moveItem(at: temporary, to: target) }
            DispatchQueue.main.async {
                self.exporting.remove(track.path)
                completion(ok && FileManager.default.fileExists(atPath: target.path))
            }
        }
    }
}
