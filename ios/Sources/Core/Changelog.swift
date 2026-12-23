import SwiftUI

/// Une mise à jour de l'historique (HISTORIQUE.json du dépôt, aussi intégré à l'app).
struct ChangeEntry: Decodable, Identifiable, Hashable {
    struct Item: Decodable, Hashable {
        let texte: String
        let plateforme: String?
        /// Heure de mise en ligne de ce point (facultative, sinon celle de la carte).
        let date: String?
        // Traductions : la ligne s'affiche dans la langue de l'app quand elle existe.
        let en: String?
        let es: String?
        let de: String?
        let ru: String?

        /// La ligne dans la langue courante, français par défaut.
        var text: String {
            switch Lang.code {
            case "en": return en ?? texte
            case "es": return es ?? texte
            case "de": return de ?? texte
            case "ru": return ru ?? texte
            default: return texte
            }
        }

        var time: Date? { date.flatMap(ChangeEntry.parse) }
    }

    let date: String
    let titre: String?
    let titre_en: String?
    let titre_es: String?
    let titre_de: String?
    let titre_ru: String?
    let items: [Item]

    /// Le titre dans la langue courante.
    var title: String? {
        switch Lang.code {
        case "en": return titre_en ?? titre
        case "es": return titre_es ?? titre
        case "de": return titre_de ?? titre
        case "ru": return titre_ru ?? titre
        default: return titre
        }
    }

    var id: String { date }

    var time: Date { Self.parse(date) ?? .distantPast }

    static func parse(_ date: String) -> Date? {
        if let parsed = ISO8601DateFormatter().date(from: date) { return parsed }
        // Accepte aussi « 2026-12-20T10:23 » (sans secondes ni Z, heure UTC).
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(identifier: "UTC")
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            fallback.dateFormat = pattern
            if let parsed = fallback.date(from: date.hasSuffix("Z") ? String(date.dropLast()) : date) { return parsed }
        }
        return nil
    }

    /// Lignes qui concernent l'iPhone.
    var lines: [String] {
        items.filter { item in
            let p = (item.plateforme ?? "").lowercased()
            return p != "android" && p != "windows"
        }.map { $0.text }
    }

    /// « 23 décembre 2026 · 20:44:12 » : la date et l'heure de mise en ligne.
    var dayText: String {
        time.formatted(.dateTime.day().month(.wide).year().locale(Lang.locale)) + " · " + Self.clock(time)
    }

    /// Heure « hh:mm:ss » (heure du téléphone).
    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    /// La même mise à jour, réduite à certains points.
    func keeping(_ keep: (Item) -> Bool) -> ChangeEntry {
        ChangeEntry(date: date, titre: titre, titre_en: titre_en, titre_es: titre_es, titre_de: titre_de, titre_ru: titre_ru,
                    items: items.filter(keep))
    }
}

/// Historique des nouveautés : intégré à l'app (tout ce qui est installé) et en ligne
/// (ce qu'apporte une nouvelle version, avant de l'installer).
enum Changelog {
    static var remoteURL: URL? {
        URL(string: "https://raw.githubusercontent.com/\(Updater.repo)/main/ios/Resources/historique.json")
    }

    static let bundled: [ChangeEntry] = {
        guard let url = Bundle.main.url(forResource: "historique", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return Changelog.decode(data)
    }()

    static func decode(_ data: Data) -> [ChangeEntry] {
        let list = (try? JSONDecoder().decode([ChangeEntry].self, from: data)) ?? []
        return list.filter { !$0.lines.isEmpty }.sorted { $0.time > $1.time }
    }

    static func remote() async -> [ChangeEntry] {
        guard let url = remoteURL else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return decode(data)
    }

    /// Les points mis en ligne après la compilation `build` (minutes depuis 1970), point par point :
    /// une carte du jour peut mélanger des points déjà installés et des nouveaux.
    static func since(build: Int, in list: [ChangeEntry]) -> [ChangeEntry] {
        let limit = Date(timeIntervalSince1970: Double(build) * 60)
        return list.map { entry in entry.keeping { ($0.time ?? entry.time) > limit } }.filter { !$0.lines.isEmpty }
    }

    /// Les vrais nouveaux points de la version en ligne : ceux qui ne sont pas déjà dans l'app installée.
    static func pending(in remote: [ChangeEntry]) -> [ChangeEntry] {
        let installed = Set(bundled.flatMap { $0.items.map { $0.texte } })
        return remote.map { $0.keeping { !installed.contains($0.texte) } }.filter { !$0.lines.isEmpty }
    }

    /// Texte court pour une alerte : « • correctif » (au plus `limit` lignes).
    static func summary(_ entries: [ChangeEntry], limit: Int = 8) -> String {
        let lines = entries.flatMap { $0.lines }
        guard !lines.isEmpty else { return "" }
        var text = lines.prefix(limit).map { "• " + $0 }.joined(separator: "\n")
        if lines.count > limit {
            text += "\n" + L("… et {count} autre(s)", ["count": "\(lines.count - limit)"])
        }
        return text
    }
}

/// Liste de mises à jour avec leurs correctifs.
struct ChangeList: View {
    let entries: [ChangeEntry]

    var body: some View {
        ForEach(entries) { entry in
            Section {
                ForEach(entry.items.filter { !["android", "windows"].contains(($0.plateforme ?? "").lowercased()) }, id: \.self) { item in
                    let kind = ChangeKind.of(item.texte)
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: kind.symbol)
                            .font(.ui(size: 13))
                            .foregroundColor(kind.color)
                            .frame(width: 18)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.text).font(.ui(size: 15))
                            if let time = item.time {
                                Text(ChangeEntry.clock(time)).font(.ui(size: 11).monospacedDigit()).foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    if let title = entry.title {
                        Text(title).font(.ui(size: 17, weight: .bold)).foregroundColor(.primary).textCase(nil)
                    }
                    Text(entry.dayText).font(.ui(size: 12)).textCase(nil)
                }
            }
        }
    }
}

/// Réglages › Historique des nouveautés : tout ce qui a été ajouté ou corrigé.
struct ChangelogView: View {
    @ObservedObject private var updater = Updater.shared
    @State private var upcoming: [ChangeEntry] = []

    var body: some View {
        List {
            Section {
                HStack {
                    Text(L("Version installée"))
                    Spacer()
                    Text(updater.currentVersion).foregroundColor(.secondary)
                }
                HStack {
                    Text(L("Déployée le"))
                    Spacer()
                    Text(Updater.buildDateText).foregroundColor(.secondary).monospacedDigit()
                }
            }
            if !upcoming.isEmpty {
                Section {
                    Text(L("Pas encore installé : disponible dans la prochaine mise à jour."))
                        .font(.ui(size: 13))
                        .foregroundColor(.orange)
                }
                ChangeList(entries: upcoming)
            }
            let installed = Changelog.bundled
            if installed.isEmpty && upcoming.isEmpty {
                Text(L("Aucun historique pour le moment.")).foregroundColor(.secondary)
            }
            ChangeList(entries: installed)
        }
        .navigationTitle(L("Historique des nouveautés"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // « Pas encore installé » seulement s'il existe vraiment une version plus récente,
            // et seulement ses vrais nouveaux points.
            await updater.check()
            upcoming = updater.available == nil ? [] : Changelog.pending(in: await Changelog.remote())
        }
    }
}

/// Après une mise à jour : ce qui a changé, et la proposition de changer le nom de l'app.
struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    let entries: [ChangeEntry]

    var body: some View {
        let groups = Changelog.grouped(entries)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    UpdateHero(badge: L("Mise à jour installée"),
                               title: AppName.current + " " + Updater.shared.currentVersion,
                               subtitle: L("Voici ce qui a changé depuis votre dernière version."))
                    ChangeChips(groups: groups)
                    ChangeHighlights(groups: groups, collapsed: 6)
                    VStack(spacing: 0) {
                        NavigationLink {
                            AppNameView()
                        } label: {
                            row(L("Changer le nom de l'application"), "character.cursor.ibeam")
                        }
                        Divider().padding(.leading, 44)
                        NavigationLink {
                            ChangelogView()
                        } label: {
                            row(L("Historique des nouveautés"), "clock.arrow.circlepath")
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
                }
                .padding(18)
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(L("C'est parti"))
                        .font(.ui(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundColor(.white)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
    }

    private func row(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22).foregroundColor(.accentColor)
            Text(title).foregroundColor(.primary)
            Spacer()
            Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundColor(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 13)
    }
}

// MARK: - Classement des changements (Nouveautés / Correctifs / Plus rapide)

enum ChangeKind: String, CaseIterable, Identifiable {
    case new, fix, perf

    var id: String { rawValue }

    /// Classe une ligne d'après son texte français.
    static func of(_ french: String) -> ChangeKind {
        let text = french.lowercased()
        let fix = "corrig|bug|plant|crash|répar|réglé|erreur|échou|figé|écran noir|bloqu|ne s'ouvr|disparai|n'appara|ne marchait|ne fonctionn"
        let perf = "rapide|fluide|perform|batterie|chauff|mémoire|lenteur|plus léger|économ"
        if text.range(of: fix, options: .regularExpression) != nil { return .fix }
        if text.range(of: perf, options: .regularExpression) != nil { return .perf }
        return .new
    }

    var title: String {
        switch self {
        case .new: return L("Nouveautés")
        case .fix: return L("Correctifs")
        case .perf: return L("Plus rapide")
        }
    }

    func count(_ n: Int) -> String {
        if n == 1 {
            switch self {
            case .new: return L("1 nouveauté")
            case .fix: return L("1 correctif")
            case .perf: return L("1 amélioration de vitesse")
            }
        }
        switch self {
        case .new: return L("{count} nouveautés", ["count": "\(n)"])
        case .fix: return L("{count} correctifs", ["count": "\(n)"])
        case .perf: return L("{count} améliorations de vitesse", ["count": "\(n)"])
        }
    }

    var symbol: String {
        switch self {
        case .new: return "sparkles"
        case .fix: return "wrench.and.screwdriver.fill"
        case .perf: return "bolt.fill"
        }
    }

    var color: Color {
        switch self {
        case .new: return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .fix: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .perf: return Color(red: 0.96, green: 0.62, blue: 0.04)
        }
    }
}

extension Changelog {
    /// Lignes de plusieurs mises à jour, classées et sans doublons.
    static func grouped(_ entries: [ChangeEntry]) -> [ChangeKind: [String]] {
        var groups: [ChangeKind: [String]] = [:]
        var seen = Set<String>()
        for entry in entries {
            for item in entry.items where !["android", "windows"].contains((item.plateforme ?? "").lowercased()) {
                let text = item.text
                guard !seen.contains(text) else { continue }
                seen.insert(text)
                groups[ChangeKind.of(item.texte), default: []].append(text)
            }
        }
        return groups
    }
}

/// En-tête dégradé : icône de l'app, badge, titre et sous-titre.
struct UpdateHero: View {
    let badge: String
    let title: String
    let subtitle: String

    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color.accentColor, Color(red: 0.43, green: 0.16, blue: 0.85)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color.white.opacity(0.09)).frame(width: 220).offset(x: 230, y: -70)
            Circle().fill(Color.white.opacity(0.09)).frame(width: 120).offset(x: 300, y: 60)
            HStack(spacing: 16) {
                if let icon = AppName.icon {
                    Image(uiImage: icon)
                        .resizable()
                        .frame(width: 66, height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(badge.uppercased())
                        .font(.ui(size: 11, weight: .bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                    Text(title)
                        .font(.system(size: 27, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(subtitle)
                        .font(.ui(size: 13))
                        .opacity(0.88)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(.white)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Pastilles « 5 nouveautés · 2 correctifs · 1 amélioration de vitesse ».
struct ChangeChips: View {
    let groups: [ChangeKind: [String]]
    var extra: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChangeKind.allCases) { kind in
                    if let lines = groups[kind], !lines.isEmpty {
                        Label(kind.count(lines.count), systemImage: kind.symbol)
                            .font(.ui(size: 13, weight: .semibold))
                            .foregroundColor(kind.color)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(kind.color.opacity(0.14)))
                    }
                }
                if let extra {
                    Text(extra)
                        .font(.ui(size: 13))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
            }
        }
    }
}

/// Changements par catégorie, avec « Tout voir » au-delà de quelques lignes.
struct ChangeHighlights: View {
    let groups: [ChangeKind: [String]]
    var collapsed = 4
    @State private var expanded: Set<ChangeKind> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(ChangeKind.allCases) { kind in
                if let lines = groups[kind], !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(kind.title, systemImage: kind.symbol)
                            .font(.ui(size: 16, weight: .bold))
                            .foregroundColor(kind.color)
                        let shown = expanded.contains(kind) ? lines : Array(lines.prefix(collapsed))
                        ForEach(shown, id: \.self) { line in
                            HStack(alignment: .top, spacing: 10) {
                                Circle().fill(kind.color).frame(width: 7, height: 7).padding(.top, 6)
                                Text(line).font(.ui(size: 15)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if lines.count > collapsed && !expanded.contains(kind) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.25)) { _ = expanded.insert(kind) }
                            } label: {
                                Text(L("Tout voir ({count})", ["count": "\(lines.count)"]))
                                    .font(.ui(size: 14, weight: .semibold))
                                    .foregroundColor(kind.color)
                            }
                        }
                    }
                }
            }
        }
    }
}
