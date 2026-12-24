import SwiftUI

/// Une mise à jour de l'historique (HISTORIQUE.json du dépôt, aussi intégré à l'app).
struct ChangeEntry: Decodable, Identifiable, Hashable {
    struct Item: Decodable, Hashable {
        let texte: String
        let plateforme: String?
        /// Heure de mise en ligne de ce point (facultative, sinon celle de la carte).
        let date: String?
        /// Écran où se trouve cette nouveauté (bouton « Essayer »), facultatif.
        let ouvrir: String?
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

    /// Points qui concernent l'iPhone.
    var phoneItems: [Item] {
        items.filter { item in
            let p = (item.plateforme ?? "").lowercased()
            return p != "android" && p != "windows"
        }
    }

    var lines: [String] { phoneItems.map { $0.text } }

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

/// Écran de l'app ouvert par le bouton « Essayer » d'une nouveauté.
enum ChangeDestination: String {
    case accueil, bibliotheque, telecharger, navigateur, reglages

    static let opened = Notification.Name("cinevoOpenDestination")

    func open() { NotificationCenter.default.post(name: Self.opened, object: rawValue) }
}

/// Une journée de l'historique : l'en-tête se touche pour l'ouvrir ou la refermer.
private struct ChangeDay: View {
    let entry: ChangeEntry
    let items: [ChangeEntry.Item]
    let search: String
    /// Points mis en ligne après la dernière visite de l'historique.
    let isNew: (ChangeEntry.Item) -> Bool
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        Section {
            Button(action: toggle) { header }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? L("Refermer") : L("Ouvrir"))
            if expanded {
                ForEach(items, id: \.self) { item in
                    ChangeRow(item: item, search: search, isNew: isNew(item))
                }
            }
        }
    }

    private var newCount: Int { items.filter(isNew).count }

    private var header: some View {
        HStack(spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title ?? entry.dayText)
                    .font(.ui(size: 16, weight: .bold))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.dayText)
                    .font(.ui(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
                counts
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// Le jour, comme une page de calendrier.
    private var badge: some View {
        VStack(spacing: 0) {
            Text(entry.time.formatted(.dateTime.day().locale(Lang.locale)))
                .font(.system(size: 20, weight: .heavy, design: .rounded))
            Text(entry.time.formatted(.dateTime.month(.abbreviated).locale(Lang.locale)))
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(expanded ? .white : .accentColor)
        .frame(width: 46, height: 46)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(expanded ? Color.accentColor : Color.accentColor.opacity(0.14)))
    }

    private var counts: some View {
        HStack(spacing: 10) {
            ForEach(ChangeKind.allCases) { kind in
                let count = items.filter { ChangeKind.of($0.texte) == kind }.count
                if count > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: kind.symbol).font(.system(size: 10, weight: .semibold))
                        Text("\(count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    .foregroundColor(kind.color)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(kind.count(count))
                }
            }
            if newCount > 0 {
                Text(L("Nouveau"))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.red))
            }
        }
    }
}

/// Un point de l'historique, avec « Essayer » quand il correspond à un écran de l'app.
private struct ChangeRow: View {
    let item: ChangeEntry.Item
    let search: String
    let isNew: Bool

    var body: some View {
        let kind = ChangeKind.of(item.texte)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.ui(size: 13))
                .foregroundColor(kind.color)
                .frame(width: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 5) {
                Text(highlighted).font(.ui(size: 15)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let time = item.time {
                        Text(ChangeEntry.clock(time)).font(.ui(size: 11).monospacedDigit()).foregroundColor(.secondary)
                    }
                    if isNew { Circle().fill(Color.red).frame(width: 7, height: 7).accessibilityLabel(L("Nouveau")) }
                    Spacer(minLength: 0)
                    if let place = item.ouvrir.flatMap(ChangeDestination.init(rawValue:)) {
                        Button { place.open() } label: {
                            Label(L("Essayer"), systemImage: "arrow.up.forward")
                                .font(.ui(size: 13, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// Le mot cherché ressort dans le texte.
    private var highlighted: AttributedString {
        var text = AttributedString(item.text)
        if !search.isEmpty, let range = text.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].backgroundColor = Color.yellow.opacity(0.45)
        }
        return text
    }
}

/// Réglages › Historique des nouveautés : une journée par accordéon, avec recherche et filtres.
struct ChangelogView: View {
    @ObservedObject private var updater = Updater.shared
    @State private var upcoming: [ChangeEntry] = []
    @State private var opened: Set<String> = []
    @State private var search = ""
    @State private var filter: ChangeKind?
    /// Heure du point le plus récent déjà vu lors d'une visite précédente (0 : première visite).
    @State private var seen: Double = 0
    @State private var prepared = false

    private var query: String { search.trimmingCharacters(in: .whitespaces) }
    private var narrowed: Bool { !query.isEmpty || filter != nil }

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
            Section { filters }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if !upcoming.isEmpty {
                Section {
                    Text(L("Pas encore installé : disponible dans la prochaine mise à jour."))
                        .font(.ui(size: 13))
                        .foregroundColor(.orange)
                }
                days(upcoming, prefix: "+")
            }
            days(Changelog.bundled, prefix: "")
            if nothing {
                Text(narrowed ? L("Aucun résultat") : L("Aucun historique pour le moment.")).foregroundColor(.secondary)
            }
        }
        .dockClearance()
        .searchable(text: $search, prompt: L("Rechercher dans les nouveautés"))
        .navigationTitle(L("Historique des nouveautés"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { toggleAll() } label: {
                    Image(systemName: opened.isEmpty ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                }
                .disabled(narrowed)
                .accessibilityLabel(opened.isEmpty ? L("Tout ouvrir") : L("Tout fermer"))
            }
        }
        .onAppear(perform: prepare)
        .task {
            // « Pas encore installé » seulement s'il existe vraiment une version plus récente,
            // et seulement ses vrais nouveaux points.
            await updater.check()
            upcoming = updater.available == nil ? [] : Changelog.pending(in: await Changelog.remote())
        }
    }

    private var nothing: Bool {
        (upcoming + Changelog.bundled).allSatisfy { matching($0).isEmpty }
    }

    private func days(_ entries: [ChangeEntry], prefix: String) -> some View {
        ForEach(entries) { entry in
            let items = matching(entry)
            let key = prefix + entry.id
            if !items.isEmpty {
                ChangeDay(entry: entry, items: items, search: query, isNew: { prefix.isEmpty && isNew($0, in: entry) },
                          expanded: narrowed || opened.contains(key)) {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        if opened.contains(key) { opened.remove(key) } else { opened.insert(key) }
                    }
                }
            }
        }
    }

    /// Les points d'une journée qui correspondent au filtre et à la recherche.
    private func matching(_ entry: ChangeEntry) -> [ChangeEntry.Item] {
        guard narrowed else { return entry.phoneItems }
        return entry.phoneItems.filter { item in
            (filter == nil || ChangeKind.of(item.texte) == filter)
                && (query.isEmpty || item.text.localizedStandardContains(query))
        }
    }

    private func isNew(_ item: ChangeEntry.Item, in entry: ChangeEntry) -> Bool {
        seen > 0 && (item.time ?? entry.time).timeIntervalSince1970 > seen
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(L("Tout"), symbol: nil, color: .accentColor, selected: filter == nil) { filter = nil }
                ForEach(ChangeKind.allCases) { kind in
                    chip(kind.title, symbol: kind.symbol, color: kind.color, selected: filter == kind) {
                        filter = filter == kind ? nil : kind
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func chip(_ title: String, symbol: String?, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { action() }
        } label: {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(.ui(size: 14, weight: .semibold))
            }
            .foregroundColor(selected ? .white : color)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? color : color.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggleAll() {
        withAnimation(.easeInOut(duration: 0.22)) {
            opened = opened.isEmpty
                ? Set(Changelog.bundled.map { $0.id } + upcoming.map { "+" + $0.id })
                : []
        }
    }

    /// À l'ouverture : la dernière journée est dépliée, avec celles qui ont des points pas encore vus.
    private func prepare() {
        guard !prepared else { return }
        prepared = true
        let entries = Changelog.bundled
        seen = UserDefaults.standard.double(forKey: "changelogSeen")
        var first = Set(entries.prefix(1).map { $0.id })
        for entry in entries where entry.phoneItems.contains(where: { isNew($0, in: entry) }) { first.insert(entry.id) }
        opened = first
        let latest = entries.flatMap { entry in entry.phoneItems.map { ($0.time ?? entry.time).timeIntervalSince1970 } }.max() ?? 0
        if latest > 0 { UserDefaults.standard.set(latest, forKey: "changelogSeen") }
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
        // « Essayer » touché depuis l'historique : cette fenêtre se ferme pour montrer l'écran.
        .onReceive(NotificationCenter.default.publisher(for: ChangeDestination.opened)) { _ in dismiss() }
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
            for item in entry.phoneItems {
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
