import Foundation
import UIKit

/// Bibliothèque de reconnaissance : chaque morceau de Cinevo est « écouté » une fois, puis reconnu en quelques
/// secondes, au micro ou dans le son d'une vidéo, même sans Internet.
///
/// Elle se remplit toute seule, peu à peu, quand l'iPhone est tranquille ; et à pleine vitesse quand l'écran
/// « Reconnaître un morceau » est ouvert, même en mode économie d'énergie.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    /// Morceaux reconnaissables maintenant.
    @Published private(set) var count = 0
    /// Morceaux de Cinevo qui pourraient l'être.
    @Published private(set) var wanted = 0
    @Published private(set) var indexing = false
    /// En pause : l'iPhone est trop chaud.
    @Published private(set) var cooling = false
    /// Fichiers dont iOS ne sait pas lire le son.
    @Published private(set) var unreadable = 0

    private struct Job {
        let url: URL
        let path: String
        let title: String
        let size: Int64
        let thumbnail: String?
    }

    private let store: SoundStore
    private var job: Task<Void, Never>?
    /// L'écran de reconnaissance est ouvert : on ne fait pas attendre.
    private var urgent = false
    /// Une vidéo ou un téléchargement est en cours : le remplissage de fond attend.
    var isBusy: @MainActor () -> Bool = { false }
    /// Fichiers illisibles, à ne pas réessayer sans cesse.
    private var failed: Set<String> = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        store = SoundStore(folder: base.appendingPathComponent("SoundPrint2", isDirectory: true))
        // Ancienne version de la bibliothèque : illisible avec la nouvelle empreinte, on libère la place.
        let old = base.appendingPathComponent("SoundPrint", isDirectory: true)
        Task.detached(priority: .background) { try? FileManager.default.removeItem(at: old) }
    }

    /// Nom stable d'un fichier : le dossier de l'app change d'adresse à chaque mise à jour, pas la suite du chemin.
    static func key(_ path: String) -> String {
        for folder in ["/Documents/", "/Library/"] {
            if let range = path.range(of: folder, options: .backwards) { return String(path[range.lowerBound...]) }
        }
        return path
    }

    /// Écran ouvert ou fermé.
    func setUrgent(_ on: Bool) { urgent = on }

    /// Écoute les nouveaux morceaux, et oublie ceux qui ont disparu.
    func refresh(with tracks: [Track]) {
        guard job == nil else { return }
        let songs = tracks.filter { $0.exists && !$0.isFolder && !$0.path.isEmpty && ($0.isAudio || (1...600).contains($0.duration ?? 0)) }
        wanted = songs.count
        // Les sons d'abord, et les derniers ajoutés en premier : ce sont eux qu'on essaie de reconnaître.
        let jobs = songs
            .sorted { $0.isAudio == $1.isAudio ? $0.addedDate > $1.addedDate : $0.isAudio }
            .map { Job(url: $0.fileURL, path: Self.key($0.path), title: MediaLibrary.shared.title($0),
                       size: Int64($0.filesize ?? -1), thumbnail: $0.thumbnail) }
        job = Task { [weak self] in
            await self?.fill(jobs)
            self?.indexing = false
            self?.cooling = false
            self?.job = nil
        }
    }

    private func fill(_ jobs: [Job]) async {
        let known = Dictionary(await store.known().map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let paths = Set(jobs.map(\.path))
        for entry in known.values where !paths.contains(entry.path) { await store.forget(entry.number) }
        let missing = jobs.filter { job in
            guard !failed.contains(job.path) else { return false }
            guard let entry = known[job.path] else { return true }
            return job.size > 0 && entry.size != job.size
        }
        count = await store.known().count
        guard !missing.isEmpty else { return }
        indexing = true
        var listened = 0
        for item in missing {
            // Sans l'écran ouvert : quelques morceaux à la fois, et seulement si l'iPhone n'a rien de mieux à faire.
            while !urgent || isHot {
                if Task.isCancelled { return }
                if !urgent && (isHot || isTired || listened >= 60) { return }
                if !urgent { break }
                cooling = true
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
            cooling = false
            if Task.isCancelled { return }
            let number = await store.reserve()
            let prints = await Self.prints(of: item.url, number: number)
            if Task.isCancelled { return }
            if let prints {
                await store.add(.init(number: number, path: item.path, title: item.title, size: item.size, thumbnail: item.thumbnail),
                                prints: prints)
                count = await store.known().count
            } else {
                failed.insert(item.path)
                unreadable = failed.count
            }
            listened += 1
            if !urgent { try? await Task.sleep(nanoseconds: 1_500_000_000) }
        }
    }

    private var isHot: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    /// Économie d'énergie, batterie basse, app occupée ou à l'arrière-plan, iPhone tiède : on verra plus tard.
    private var isTired: Bool {
        let device = UIDevice.current
        let low = device.batteryState == .unplugged && device.batteryLevel >= 0 && device.batteryLevel < 0.3
        return low || ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState != .nominal
            || UIApplication.shared.applicationState != .active || isBusy()
    }

    /// Écoute un fichier (7 minutes au plus). nil si son son est illisible ou trop court.
    nonisolated private static func prints(of url: URL, number: UInt16) async -> [UInt64]? {
        await Task.detached(priority: .utility) { () -> [UInt64]? in
            guard let samples = try? await SoundPrint.samples(of: url, seconds: 420),
                  samples.count > Fingerprint.rate * 5 else { return nil }
            let prints = Fingerprint.song(samples, number: number)
            return prints.isEmpty ? nil : prints
        }.value
    }

    func stop() { job?.cancel() }

    /// Cherche un extrait (mono 16 kHz), hors du fil principal.
    func find(_ samples: [Float]) async -> SoundStore.Found? { await store.find(samples) }
}
