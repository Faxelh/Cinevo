import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Un dossier de l'app Fichiers relié à Cinevo (iCloud Drive, Sur mon iPhone, clé USB…).
struct LinkedFolder: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var bookmark: Data
}

/// Sources de la bibliothèque : en plus du dossier de Cinevo, des dossiers reliés dont les
/// vidéos et les sons apparaissent dans la bibliothèque sans être copiés.
final class LinkedFolders: ObservableObject {
    static let shared = LinkedFolders()

    @Published private(set) var folders: [LinkedFolder] = []
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var scanning = false

    private var bases: [String: URL] = [:]
    private let queue = DispatchQueue(label: "cinevo.linked-folders", qos: .utility)

    private static var file: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("linked-folders.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode([LinkedFolder].self, from: data) {
            folders = saved
            for folder in saved { open(folder) }
        }
    }

    func count(in folder: LinkedFolder) -> Int {
        tracks.filter { $0.platformName == folder.name && $0.path.hasPrefix(bases[folder.id]?.path ?? "\u{0}") }.count
    }

    /// Relie un dossier choisi dans l'app Fichiers.
    func link(_ url: URL, completion: @escaping (String?, Int) -> Void) {
        let scoped = url.startAccessingSecurityScopedResource()
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            if scoped { url.stopAccessingSecurityScopedResource() }
            completion(nil, 0)
            return
        }
        if folders.contains(where: { bases[$0.id]?.standardizedFileURL == url.standardizedFileURL }) {
            completion(url.lastPathComponent, 0)
            return
        }
        let folder = LinkedFolder(id: UUID().uuidString, name: url.lastPathComponent, bookmark: bookmark)
        folders.append(folder)
        bases[folder.id] = url
        save()
        scan { completion(folder.name, self.tracks.filter { $0.path.hasPrefix(url.path) }.count) }
    }

    func unlink(_ id: String) {
        bases[id]?.stopAccessingSecurityScopedResource()
        bases[id] = nil
        folders.removeAll { $0.id == id }
        save()
        scan {}
    }

    /// Relit les dossiers reliés (fichiers ajoutés ou retirés depuis l'app Fichiers).
    func scan(completion: @escaping () -> Void) {
        let list = folders.compactMap { folder in bases[folder.id].map { (folder, $0) } }
        guard !list.isEmpty else {
            if !tracks.isEmpty { tracks = [] }
            completion()
            return
        }
        scanning = true
        queue.async {
            var found: [Track] = []
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "fr_FR")
            formatter.dateFormat = "dd/MM/yyyy HH:mm"
            let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey]
            for (folder, base) in list {
                guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in walker {
                    let ext = url.pathExtension.lowercased()
                    let isAudio = audioExtensions.contains(ext)
                    guard isAudio || videoExtensions.contains(ext) else { continue }
                    let values = try? url.resourceValues(forKeys: Set(keys))
                    guard values?.isRegularFile ?? true else { continue }
                    found.append(Track([
                        "filepath": url.path,
                        "title": url.deletingPathExtension().lastPathComponent,
                        "filesize": Double(values?.fileSize ?? 0),
                        "date": formatter.string(from: values?.creationDate ?? Date()),
                        "platform_name": folder.name,
                        "media_type": isAudio ? "audio" : "video",
                        "exists": true,
                    ]))
                    if found.count > 5000 { break }
                }
            }
            found.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            DispatchQueue.main.async {
                self.scanning = false
                if found != self.tracks { self.tracks = found }
                completion()
            }
        }
    }

    private func open(_ folder: LinkedFolder) {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: folder.bookmark, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return }
        _ = url.startAccessingSecurityScopedResource()
        bases[folder.id] = url
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
           let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index].bookmark = fresh
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(folders) {
            try? data.write(to: Self.file, options: .atomic)
        }
    }
}

/// Réglages › Sources : le dossier de Cinevo et les dossiers reliés.
struct SourcesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var linked = LinkedFolders.shared
    @ObservedObject private var ipod = IPodLibrary.shared
    @State private var linking = false
    @State private var ipodOn = IPodLibrary.shared.enabled

    var body: some View {
        List {
            Section {
                HStack {
                    SettingsLabel(title: L("Dossier de Cinevo"), icon: "folder.fill", color: .blue)
                    Spacer()
                    // Fichiers propres à Cinevo : ni dans un dossier relié, ni de la Musique de l'iPhone.
                    let outside = Set(linked.tracks.map { $0.path }).union(ipod.tracks.map { $0.path })
                    Text("\(model.tracks.filter { $0.exists && !$0.isFolder && !outside.contains($0.path) }.count)")
                        .foregroundColor(.secondary)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { ipodOn }, set: { on in
                    ipodOn = on
                    ipod.setEnabled(on) {
                        ipodOn = ipod.enabled
                        model.refreshLibrary()
                        if on && !ipod.enabled {
                            model.show(L("Autorisez l'accès à Musique dans Réglages › Cinevo."), .warn)
                        }
                    }
                })) {
                    HStack {
                        SettingsLabel(title: L("Musique de l'iPhone"), icon: "music.note", color: .red)
                        if ipodOn {
                            Spacer()
                            Text("\(ipod.tracks.count)").foregroundColor(.secondary)
                        }
                    }
                }
            } footer: {
                Text(L("Les morceaux de l'app Musique (achetés ou synchronisés depuis un ordinateur) apparaissent dans la bibliothèque. Ceux d'Apple Music, protégés, ne peuvent pas être lus."))
            }
            Section {
                ForEach(linked.folders) { folder in
                    HStack {
                        SettingsLabel(title: folder.name, icon: "folder.badge.gearshape", color: .orange)
                        Spacer()
                        Text("\(linked.count(in: folder))").foregroundColor(.secondary)
                    }
                }
                .onDelete { offsets in
                    for offset in offsets { linked.unlink(linked.folders[offset].id) }
                    model.refreshLibrary()
                }
                Button {
                    linking = true
                } label: {
                    Label(L("Relier un dossier…"), systemImage: "plus.circle.fill")
                }
            } header: {
                Text(L("Dossiers liés"))
            } footer: {
                Text(L("Les vidéos et les sons d'un dossier relié apparaissent dans la bibliothèque sans être copiés. Glissez vers la gauche pour délier un dossier : ses fichiers ne sont pas supprimés."))
            }
        }
        .navigationTitle(L("Sources"))
        .refreshable { linked.scan { model.refreshLibrary() } }
        .fileImporter(isPresented: $linking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            linked.link(url) { name, count in
                guard let name else {
                    model.show(L("Ce dossier ne peut pas être relié."), .error)
                    return
                }
                model.refreshLibrary()
                model.show(L("« {name} » relié : {count} fichier(s).", ["name": name, "count": "\(count)"]), .ok)
            }
        }
    }
}
