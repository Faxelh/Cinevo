import Foundation
import SwiftUI
import UIKit

/// Nouvelle version publiée sur GitHub (Releases, étiquette ios-NUMÉRO).
struct AvailableVersion: Identifiable, Equatable, Codable {
    let number: Int
    /// Version affichée, ex. « 2026.1.3 ».
    let version: String
    let ipaURL: URL
    let notes: String
    /// Taille de l'IPA (octets) et date de publication.
    var size: Int64 = 0
    var published: Date?
    var id: Int { number }

    /// « publiée il y a 3 h · 48 Mo ».
    var details: String {
        var parts: [String] = []
        if let published {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = Lang.locale
            formatter.unitsStyle = .full
            parts.append(L("publiée {when}", ["when": formatter.localizedString(for: published, relativeTo: Date())]))
        }
        if size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}

/// Mises à jour : chaque compilation GitHub publie l'IPA dans « Releases ».
/// L'app compare ce numéro au sien et propose la mise à jour : avec SideStore / AltStore
/// elle s'installe directement, sinon on télécharge l'IPA pour Sideloadly.
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "Faxelh/Cinevo"
    static let appName = "Faxel"
    /// Nom montré à l'utilisateur (le nom de fichier de l'IPA reste « Faxel »).
    static let displayName = "Cinevo Pro"
    static let source = "https://github.com/\(repo)/releases/download/ios-source/source.json"

    @Published private(set) var available: AvailableVersion?
    @Published private(set) var checking = false
    @Published private(set) var failed = false
    @Published var sideStoreMissing = false
    @Published private(set) var downloading = false
    @Published private(set) var ipaFile: URL?
    @Published private(set) var downloadFailed = false
    /// Nouveautés et correctifs de la version disponible (HISTORIQUE.json en ligne).
    @Published private(set) var news: [ChangeEntry] = []

    var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// Date et heure de compilation de la version installée (build.json écrit par GitHub,
    /// sinon le numéro de build, en minutes depuis 1970).
    static var buildDate: Date {
        if let url = Bundle.main.url(forResource: "build", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["date"] as? String, let date = ChangeEntry.parse(text) {
            return date
        }
        return Date(timeIntervalSince1970: Double(shared.currentBuild) * 60)
    }

    /// « 23 décembre 2026 · 20:47:31 ».
    static var buildDateText: String {
        buildDate.formatted(.dateTime.day().month(.wide).year().locale(Lang.locale)) + " · " + ChangeEntry.clock(buildDate)
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// Au plus une fois par jour, sauf si `force`.
    @discardableResult
    @MainActor
    func check(force: Bool = false) async -> AvailableVersion? {
        let key = "updates.last"
        let last = UserDefaults.standard.double(forKey: key)
        if !force, Date().timeIntervalSince1970 - last < 24 * 3600 {
            // Garde en mémoire la version trouvée plus tôt : la pastille et la carte restent possibles.
            if available == nil, let data = UserDefaults.standard.data(forKey: "updates.cached"),
               let cached = try? JSONDecoder().decode(AvailableVersion.self, from: data), cached.number > currentBuild {
                available = cached
                news = Changelog.pending(in: await Changelog.remote())
            }
            return available
        }
        checking = true
        failed = false
        defer { checking = false }
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases?per_page=20") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                failed = true
                return nil
            }
            var best: AvailableVersion?
            for release in list {
                guard let tag = release["tag_name"] as? String, tag.hasPrefix("ios-"),
                      let number = Int(tag.dropFirst(4)),
                      let assets = release["assets"] as? [[String: Any]],
                      let ipa = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".ipa") == true }),
                      let link = (ipa["browser_download_url"] as? String).flatMap(URL.init(string:)) else { continue }
                if number > (best?.number ?? 0) {
                    let name = (release["name"] as? String ?? "").split(separator: " ").last.map(String.init) ?? "\(number)"
                    var found = AvailableVersion(number: number, version: name, ipaURL: link, notes: release["body"] as? String ?? "")
                    found.size = (ipa["size"] as? NSNumber)?.int64Value ?? 0
                    found.published = (release["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                    best = found
                }
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
            available = best.flatMap { $0.number > currentBuild ? $0 : nil }
            if let available, let data = try? JSONEncoder().encode(available) {
                UserDefaults.standard.set(data, forKey: "updates.cached")
            } else {
                UserDefaults.standard.removeObject(forKey: "updates.cached")
            }
            news = available == nil ? [] : Changelog.pending(in: await Changelog.remote())
            return available
        } catch {
            failed = true
            return nil
        }
    }

    // MARK: choix de l'utilisateur

    /// « Plus tard » : la carte revient demain ; en attendant, une pastille discrète.
    func snooze() {
        UserDefaults.standard.set(Date().timeIntervalSince1970 + 24 * 3600, forKey: "updates.snoozedUntil")
    }

    var snoozed: Bool { Date().timeIntervalSince1970 < UserDefaults.standard.double(forKey: "updates.snoozedUntil") }

    func ignore(_ version: AvailableVersion) { UserDefaults.standard.set(version.number, forKey: "updates.ignored") }

    func isIgnored(_ version: AvailableVersion) -> Bool {
        UserDefaults.standard.integer(forKey: "updates.ignored") == version.number
    }

    /// SideStore (ou AltStore) télécharge et installe tout de suite la version disponible.
    /// Sans version connue, on ouvre la source.
    @MainActor
    func installWithSideStore() {
        guard let link = available?.ipaURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let sidestore = URL(string: "sidestore://install?url=\(link)"),
              let altstore = URL(string: "altstore://install?url=\(link)") else { return openInSideStore() }
        sideStoreMissing = false
        UIApplication.shared.open(sidestore) { ok in
            guard !ok else { return }
            UIApplication.shared.open(altstore) { ok2 in
                Task { @MainActor in Updater.shared.sideStoreMissing = !ok2 }
            }
        }
    }

    /// Ouvre SideStore (ou AltStore) sur la source de l'app : elle s'y met à jour toute seule ensuite.
    @MainActor
    func openInSideStore() {
        let encoded = Self.source.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? Self.source
        guard let sidestore = URL(string: "sidestore://source?url=\(encoded)"),
              let altstore = URL(string: "altstore://source?url=\(encoded)") else { return }
        sideStoreMissing = false
        UIApplication.shared.open(sidestore) { ok in
            guard !ok else { return }
            UIApplication.shared.open(altstore) { ok2 in
                Task { @MainActor in Updater.shared.sideStoreMissing = !ok2 }
            }
        }
    }

    /// Télécharge l'IPA dans l'app (un lien GitHub ouvrirait l'app GitHub ou Safari).
    @MainActor
    func downloadIPA(_ version: AvailableVersion) async {
        guard !downloading else { return }
        downloading = true
        downloadFailed = false
        ipaFile = nil
        defer { downloading = false }
        do {
            let (temp, response) = try await URLSession.shared.download(from: version.ipaURL)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
                downloadFailed = true
                return
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("maj", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent("Cinevo-\(version.version).ipa")
            try FileManager.default.moveItem(at: temp, to: target)
            ipaFile = target
        } catch {
            downloadFailed = true
        }
    }
}

/// Proposition de mise à jour au démarrage : la carte complète la première fois,
/// puis (après « Plus tard ») une pastille discrète qui se range toute seule.
struct UpdatePrompt: ViewModifier {
    @ObservedObject private var updater = Updater.shared
    @State private var offered: AvailableVersion?
    @State private var pill: AvailableVersion?

    func body(content: Content) -> some View {
        content
            .modifier(AppNameAfterUpdate())
            .overlay(alignment: .top) {
                if let v = pill {
                    UpdatePill(version: v) {
                        withAnimation(.spring(response: 0.35)) { pill = nil }
                        offered = v
                    }
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task {
                guard let v = await updater.check(), !updater.isIgnored(v) else { return }
                if updater.snoozed {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { pill = v }
                    try? await Task.sleep(nanoseconds: 9_000_000_000)
                    withAnimation(.easeInOut) { pill = nil }
                } else {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    offered = v
                }
            }
            .sheet(item: $offered) { v in
                UpdateCard(version: v)
                    .presentationDragIndicator(.visible)
            }
    }
}

/// Pastille « Cinevo 26.12.40 est prêt › » en haut de l'écran.
struct UpdatePill: View {
    let version: AvailableVersion
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill").font(.ui(size: 17))
                Text(L("{app} {new} est prêt", ["app": AppName.current, "new": version.version]))
                    .font(.ui(size: 14, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.right").font(.ui(size: 11, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(LinearGradient(colors: [Color.accentColor, Color(red: 0.43, green: 0.16, blue: 0.85)],
                                              startPoint: .leading, endPoint: .trailing))
            )
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }
}

/// Carte « Nouvelle version » : ce qui change, quand, combien, et trois choix clairs.
struct UpdateCard: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var updater = Updater.shared
    let version: AvailableVersion
    @State private var ignored = false

    private var groups: [ChangeKind: [String]] { Changelog.grouped(updater.news) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                UpdateHero(
                    badge: L("Nouvelle version"),
                    title: AppName.current + " " + version.version,
                    subtitle: [L("vous avez la {old}", ["old": updater.currentVersion]), version.details]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                )
                let behind = updater.news.count
                ChangeChips(groups: groups,
                            extra: behind > 1 ? L("{count} mises à jour de retard", ["count": "\(behind)"]) : nil)
                if groups.isEmpty {
                    Text(L("Corrections de stabilité et améliorations des performances."))
                        .font(.ui(size: 15))
                        .foregroundColor(.secondary)
                } else {
                    ChangeHighlights(groups: groups)
                }
                Label(L("Vos vidéos, playlists et réglages sont gardés pendant la mise à jour."), systemImage: "lock.shield")
                    .font(.ui(size: 13))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 12)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    updater.installWithSideStore()
                } label: {
                    Label(L("Mettre à jour avec SideStore"), systemImage: "arrow.down.app.fill")
                        .font(.ui(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundColor(.white)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor))
                }
                if updater.sideStoreMissing {
                    Label(L("SideStore et AltStore ne sont pas installés sur cet iPhone."), systemImage: "exclamationmark.triangle")
                        .font(.ui(size: 13))
                        .foregroundColor(.orange)
                }
                Group {
                    if updater.downloading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(L("Téléchargement de l'IPA…"))
                        }
                    } else if let file = updater.ipaFile {
                        ShareLink(item: file) {
                            Label(L("Enregistrer l'IPA (Fichiers, AirDrop…)"), systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button { Task { await updater.downloadIPA(version) } } label: {
                            Label(L("Télécharger l'IPA (Sideloadly)"), systemImage: "arrow.down.doc")
                        }
                    }
                }
                .font(.ui(size: 15, weight: .semibold))
                if updater.downloadFailed {
                    Text(L("Le téléchargement de l'IPA a échoué. Réessayez."))
                        .font(.ui(size: 13))
                        .foregroundColor(.orange)
                }
                HStack {
                    Button(L("Ignorer cette version")) {
                        ignored = true
                        updater.ignore(version)
                        dismiss()
                    }
                    .foregroundColor(.secondary)
                    Spacer()
                    Button(L("Plus tard")) { dismiss() }
                        .font(.ui(size: 15, weight: .semibold))
                }
                .font(.ui(size: 14))
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(.ultraThinMaterial)
        }
        .onDisappear {
            // Fermer la carte (glisser, « Plus tard », SideStore) la remet à demain.
            if !ignored { updater.snooze() }
        }
    }
}

extension View {
    func updatePrompt() -> some View { modifier(UpdatePrompt()) }
}

/// Réglages › Mises à jour.
struct UpdatesView: View {
    @ObservedObject private var updater = Updater.shared
    @State private var checked = false
    @State private var card: AvailableVersion?

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(L("Version installée"))
                    Spacer()
                    Text("\(updater.currentVersion) (\(updater.currentBuild))").foregroundColor(.secondary)
                }
                HStack {
                    Text(L("Déployée le"))
                    Spacer()
                    Text(Updater.buildDateText).foregroundColor(.secondary).monospacedDigit()
                }
                Button {
                    Task {
                        await updater.check(force: true)
                        checked = true
                    }
                } label: {
                    HStack {
                        Text(L("Rechercher une mise à jour"))
                        Spacer()
                        if updater.checking { ProgressView() }
                    }
                }
                if let v = updater.available {
                    Button { card = v } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(L("{app} {new} est disponible", ["app": AppName.current, "new": v.version]))
                                    .font(.ui(.headline))
                                    .foregroundColor(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(.secondary)
                            }
                            if !v.details.isEmpty {
                                Text(v.details).font(.ui(size: 13)).foregroundColor(.secondary)
                            }
                            ChangeChips(groups: Changelog.grouped(updater.news))
                        }
                        .padding(.vertical, 4)
                    }
                    Button { updater.installWithSideStore() } label: {
                        Label(L("Mettre à jour avec SideStore"), systemImage: "arrow.down.app")
                    }
                    if updater.downloading {
                        HStack {
                            Text(L("Téléchargement de l'IPA…"))
                            Spacer()
                            ProgressView()
                        }
                    } else if let file = updater.ipaFile {
                        ShareLink(item: file) {
                            Label(L("Enregistrer l'IPA (Fichiers, AirDrop…)"), systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button { Task { await updater.downloadIPA(v) } } label: {
                            Label(L("Télécharger l'IPA (Sideloadly)"), systemImage: "arrow.down.doc")
                        }
                    }
                    if updater.downloadFailed {
                        Label(L("Le téléchargement de l'IPA a échoué. Réessayez."), systemImage: "exclamationmark.triangle")
                            .foregroundColor(.orange)
                    }
                } else if checked && !updater.checking {
                    Label(updater.failed ? L("Vérification impossible. Vérifiez la connexion.") : L("L'app est à jour."),
                          systemImage: updater.failed ? "wifi.exclamationmark" : "checkmark.circle")
                        .foregroundColor(updater.failed ? .orange : .green)
                }
            }
            SignatureGuardSection()
            EngineUpdateSection()
            Section {
                SettingsLink(page: .changelog)
            }
            Section {
                Button { updater.openInSideStore() } label: {
                    Label(L("Ajouter à SideStore / AltStore"), systemImage: "plus.app")
                }
                Button {
                    UIPasteboard.general.string = Updater.source
                } label: {
                    Label(L("Copier l'adresse de la source"), systemImage: "doc.on.doc")
                }
                if updater.sideStoreMissing {
                    Label(L("SideStore et AltStore ne sont pas installés sur cet iPhone."), systemImage: "exclamationmark.triangle")
                        .foregroundColor(.orange)
                }
            }
        }
        .navigationTitle(L("Mises à jour"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $card) { v in
            UpdateCard(version: v).presentationDragIndicator(.visible)
        }
    }
}

/// Le moteur de téléchargement se met à jour tout seul, chaque jour, sans réinstaller l'app.
private struct EngineUpdateSection: View {
    @AppStorage("engineAuto") private var auto = true
    @State private var version = "—"
    @State private var waiting: String?
    @State private var state = ""
    @State private var checking = false

    var body: some View {
        Section {
            HStack {
                Text(L("Version"))
                Spacer()
                Text("yt-dlp " + version).foregroundColor(.secondary).monospacedDigit()
            }
            Toggle(L("Se met à jour tout seul, chaque jour"), isOn: $auto)
                .onChange(of: auto) { on in
                    PythonEngine.shared.run("settings", ["values": ["engine_auto": on]])
                }
            Button {
                checking = true
                PythonEngine.shared.run("engine_update", ["check": true], slow: true) { result in
                    checking = false
                    show(result)
                    if waiting == nil && state.isEmpty { state = "ok" }
                }
            } label: {
                HStack {
                    Text(L("Vérifier le moteur maintenant"))
                    Spacer()
                    if checking { ProgressView() }
                }
            }
            .disabled(checking)
            if let waiting {
                Label(L("La version {version} est prête : elle servira à la prochaine ouverture.", ["version": waiting]),
                      systemImage: "checkmark.seal.fill").foregroundColor(.green)
            } else if state == "ok" {
                Label(L("Le moteur est à jour."), systemImage: "checkmark.circle").foregroundColor(.green)
            } else if state == "erreur" {
                Label(L("Vérification impossible. Vérifiez la connexion."), systemImage: "wifi.exclamationmark").foregroundColor(.orange)
            }
        } header: {
            Text(L("Moteur de téléchargement"))
        } footer: {
            Text(L("Le moteur reçoit les corrections des sites et de sécurité sans réinstaller {app}. Environ 4 Mo, seulement quand il y a du nouveau.",
                   ["app": FaxelApps.me]))
        }
        .onAppear {
            PythonEngine.shared.run("info") { info in
                version = jsonString(info["ytdlp"]) ?? "—"
                show(info["engine"] as? [String: Any] ?? [:])
            }
        }
    }

    private func show(_ result: [String: Any]) {
        waiting = jsonString(result["waiting"])
        state = jsonString(result["message"]) ?? ""
    }
}
