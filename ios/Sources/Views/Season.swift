import SwiftUI

/// Vœux des fêtes : trouvés avec la date de l'iPhone, sans réseau, et de retour chaque année.
struct Season: Equatable {
    enum Kind: String { case noel, fetes, reveillon, nouvelAn }

    let kind: Kind
    let year: Int

    var key: String { kind.rawValue + "-" + String(year) }

    /// Ce que la croix range : la fête, pour aujourd'hui seulement.
    var today: String { key + "-" + String(Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)) }

    static let switchKey = "seasonWishes"

    /// La fête du jour, s'il y en a une. En russe, Noël est le 7 janvier.
    static func at(_ date: Date, russian: Bool) -> Season? {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        if month == 12 && day == 31 { return Season(kind: .reveillon, year: year + 1) }
        if month == 1 && day <= 10 {
            return russian && (6...8).contains(day) ? Season(kind: .noel, year: year) : Season(kind: .nouvelAn, year: year)
        }
        guard month == 12 && day >= 24 else { return nil }
        // Du 27 au 30 : les fêtes continuent, on souhaite déjà l'année suivante.
        return !russian && day <= 26 ? Season(kind: .noel, year: year) : Season(kind: .fetes, year: year + 1)
    }

    static var current: Season? {
        guard UserDefaults.standard.object(forKey: switchKey) as? Bool ?? true else { return nil }
        return at(Date(), russian: Lang.locale.identifier.hasPrefix("ru"))
    }

    /// Remplace « Bonjour » sur l'accueil.
    var hello: String {
        switch kind {
        case .noel: return L("Joyeux Noël")
        case .fetes: return L("Joyeuses fêtes")
        case .reveillon: return L("Joyeux réveillon")
        case .nouvelAn: return L("Bonne année")
        }
    }

    var title: String {
        kind == .nouvelAn ? L("Bonne année {year}", ["year": String(year)]) : hello
    }

    /// Le message du moment : assemblé tout seul à partir du livre de vœux, un nouveau toutes les 5 minutes.
    func message(_ slot: Int) -> String {
        Wishes.text(self, slot: slot)
            ?? L("Santé, joie et réussite, pour vous et pour vos proches. Merci de faire partie de l'aventure {app}.",
                 ["app": FaxelApps.me])
    }

    /// Avec le nom choisi dans « Mon espace », s'il y en a un.
    var titleWithName: String {
        let name = (UserDefaults.standard.string(forKey: "faxelProfileName") ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? title : title + ", " + name
    }

    var signature: String { L("{app} vous souhaite le meilleur", ["app": FaxelApps.me]) }

    var icon: String {
        switch kind {
        case .noel: return "gift.fill"
        case .fetes: return "snowflake"
        case .reveillon: return "moon.stars.fill"
        case .nouvelAn: return "sparkles"
        }
    }

    /// Le médaillon illustré, dans la langue de l'app.
    var emblem: String {
        let code = ["fr", "en", "es", "de", "ru"].contains(Lang.code) ? Lang.code : "en"
        return "fete_" + (kind == .nouvelAn ? "an" : kind.rawValue) + "_" + code
    }

    var colors: [Color] {
        kind == .noel || kind == .fetes
            ? [Color(red: 0.05, green: 0.36, blue: 0.24), Color(red: 0.72, green: 0.13, blue: 0.18)]
            : [Color(red: 0.16, green: 0.13, blue: 0.42), Color(red: 0.55, green: 0.20, blue: 0.78)]
    }
}

/// Le livre de vœux (voeux.json, le même sur iPhone, Android et Windows) : une accroche, un souhait et une fin.
/// Les trois listes ont 8, 25 et 11 phrases : 2 200 messages différents avant qu'un seul ne revienne.
enum Wishes {
    static let period: TimeInterval = 300

    private struct Book: Decodable {
        let debut: [String: [String]]
        let propre: [String: [String]]
        let souhait: [String]
        let fin: [String]
    }

    private static var open: (code: String, book: Book)?

    static func slot(_ date: Date = Date()) -> Int { Int(date.timeIntervalSince1970 / period) }

    static func start(of slot: Int) -> Date { Date(timeIntervalSince1970: Double(slot) * period) }

    static func text(_ season: Season, slot: Int) -> String? {
        guard let book = book(), let first = book.debut[season.kind.rawValue], !first.isEmpty, !book.fin.isEmpty else { return nil }
        let middle = (book.propre[season.kind.rawValue] ?? []) + book.souhait
        guard !middle.isEmpty else { return nil }
        return [first[slot % first.count], middle[slot % middle.count], book.fin[slot % book.fin.count]].joined(separator: " ")
            .replacingOccurrences(of: "{year}", with: String(season.year))
            .replacingOccurrences(of: "{app}", with: FaxelApps.me)
    }

    /// Lu une seule fois, et seulement pendant les fêtes.
    private static func book() -> Book? {
        let code = Lang.code
        if let open, open.code == code { return open.book }
        guard let url = Bundle.main.url(forResource: "voeux", withExtension: "json"), let data = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([String: Book].self, from: data), let book = all[code] ?? all["en"] else { return nil }
        open = (code, book)
        return book
    }
}

final class SeasonCenter: ObservableObject {
    static let shared = SeasonCenter()

    /// Messages passés à la main (« Un autre message »).
    @Published private(set) var turned = 0
    /// Le bandeau qui passe quelques secondes quand la carte de l'accueil n'est pas à l'écran.
    @Published private(set) var passing: Season?
    var cardVisible = false

    func slot(_ date: Date = Date()) -> Int { Wishes.slot(date) + turned }

    func another() { withAnimation(.easeInOut(duration: 0.25)) { turned += 1 } }

    /// Toutes les 5 minutes, tant que l'app est ouverte : un nouveau message passe, sans rien bloquer.
    @MainActor
    func pass() async {
        while !Task.isCancelled {
            let next = Wishes.start(of: Wishes.slot() + 1).timeIntervalSinceNow
            try? await Task.sleep(nanoseconds: UInt64(max(1, next) * 1_000_000_000))
            guard !Task.isCancelled, let season = Season.current, hidden != season.today, shown == nil, !cardVisible else { continue }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { passing = season }
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            stopPassing()
        }
    }

    func stopPassing() {
        guard passing != nil else { return }
        withAnimation(.easeOut(duration: 0.3)) { passing = nil }
    }

    @Published private(set) var shown: Season?
    @Published private(set) var hidden = UserDefaults.standard.string(forKey: "seasonHidden") ?? ""

    /// Au premier passage pendant la fête : les vœux s'affichent, une seule fois.
    func offer() {
        guard let season = Season.current, UserDefaults.standard.string(forKey: "seasonSeen") != season.key else { return }
        UserDefaults.standard.set(season.key, forKey: "seasonSeen")
        show(season)
    }

    func show(_ season: Season) {
        passing = nil
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { shown = season }
    }

    func close() {
        withAnimation(.easeOut(duration: 0.25)) { shown = nil }
    }

    /// Vœux rallumés dans les Réglages : la carte revient, et un message s'affiche tout de suite.
    func turnedOn() {
        UserDefaults.standard.removeObject(forKey: "seasonHidden")
        hidden = ""
        if let season = Season.current { show(season) }
    }

    /// La carte de l'accueil est rangée jusqu'à demain.
    func hide(_ season: Season) {
        UserDefaults.standard.set(season.today, forKey: "seasonHidden")
        withAnimation(.easeOut(duration: 0.25)) { hidden = season.today }
    }
}

/// Neige à Noël, confettis au Nouvel An. S'arrête au bout de quelques secondes : l'iPhone ne chauffe pas.
private struct SeasonParticles: View {
    let snow: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var still = false

    private struct Flake {
        let x, y, size, speed, phase, hue: Double
    }

    private static let flakes: [Flake] = (0..<48).map { index in
        func part(_ step: Double) -> Double { (Double(index + 1) * step).truncatingRemainder(dividingBy: 1) }
        return Flake(x: part(0.618034), y: part(0.414214), size: 4 + part(0.732051) * 6,
                     speed: 0.05 + part(0.236068) * 0.09, phase: part(0.302776) * 6.28, hue: part(0.541381))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still || reduceMotion)) { moment in
            let time = reduceMotion ? 0 : moment.date.timeIntervalSince(start)
            Canvas { context, size in
                for flake in Self.flakes {
                    let fall = (flake.y + time * flake.speed).truncatingRemainder(dividingBy: 1.1) - 0.05
                    let x = (flake.x + sin(time * 0.9 + flake.phase) * 0.025) * size.width
                    let y = fall * size.height
                    if snow {
                        let dot = CGRect(x: x, y: y, width: flake.size, height: flake.size)
                        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.45 + flake.hue * 0.45)))
                    } else {
                        var piece = context
                        piece.translateBy(x: x, y: y)
                        piece.rotate(by: .radians(time * 2 + flake.phase))
                        let paper = CGRect(x: -flake.size / 2, y: -flake.size / 4, width: flake.size * 1.3, height: flake.size * 0.6)
                        piece.fill(Path(paper), with: .color(Color(hue: flake.hue, saturation: 0.8, brightness: 1)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            still = true
        }
    }
}

/// Les vœux à garder ou à envoyer en image : même carte, sans les boutons.
private struct SeasonPicture: View {
    let season: Season
    let name: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(season.emblem).resizable().scaledToFit().frame(width: 240, height: 240)
            Text(name.isEmpty ? season.title : season.title + ", " + name)
                .font(.system(size: 32, weight: .heavy, design: .rounded))
            Text(message).font(.system(size: 18))
            Text(season.signature).font(.system(size: 14, weight: .semibold)).opacity(0.85)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundColor(.white)
        .padding(30)
        .frame(width: 400)
        .background(LinearGradient(colors: season.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// Les vœux en plein écran, au premier passage ou en touchant la carte de l'accueil.
private struct SeasonCard: View {
    let season: Season
    @ObservedObject private var center = SeasonCenter.shared
    /// Le message ne change pas sous les yeux de qui le lit : seulement avec « Un autre message ».
    @State private var opened = Date()
    @AppStorage("faxelProfileName") private var name = ""
    @State private var typed = ""
    @State private var saving = false
    @State private var notice: String?
    @State private var asking = (UserDefaults.standard.string(forKey: "faxelProfileName") ?? "").isEmpty

    private func keepName() {
        let clean = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        guard !clean.isEmpty else { return }
        withAnimation { name = clean; asking = false }
    }

    private var message: String { season.message(center.slot(opened)) }

    /// La carte en image, sans les boutons, dans l'app Photos.
    @MainActor private func savePicture() {
        let renderer = ImageRenderer(content: SeasonPicture(season: season, name: name, message: message))
        renderer.scale = 3
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Voeux-Cinevo-\(Int(Date().timeIntervalSince1970)).png")
        guard let data = renderer.uiImage?.pngData(), (try? data.write(to: file)) != nil else {
            notice = L("L'image n'a pas pu être enregistrée.")
            return
        }
        saving = true
        PhotoSaver.save(video: nil, images: [file]) { ok, _ in
            DispatchQueue.main.async {
                try? FileManager.default.removeItem(at: file)
                saving = false
                notice = ok ? L("Image enregistrée dans Photos.") : L("Autorisez Cinevo à ajouter des photos dans les Réglages de l'iPhone.")
                if ok { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { notice = nil }
            }
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { SeasonCenter.shared.close() }
            SeasonParticles(snow: season.kind == .noel || season.kind == .fetes)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Image(season.emblem).resizable().scaledToFit().frame(width: 196, height: 196).accessibilityHidden(true)
                Text(name.isEmpty ? season.title : season.title + ", " + name)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                // Pas encore de nom : on le demande ici, une fois, pour des vœux à son nom.
                if asking {
                    HStack(spacing: 8) {
                        TextField("", text: $typed, prompt: Text(L("Votre prénom")).foregroundColor(.white.opacity(0.7)))
                            .textContentType(.givenName)
                            .submitLabel(.done)
                            .onSubmit(keepName)
                        Button(L("OK"), action: keepName).font(.ui(size: 15, weight: .bold))
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                Text(message)
                    .font(.ui(size: 16))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(message)
                    .transition(.opacity)
                Button { center.another() } label: {
                    Label(L("Un autre message"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.ui(size: 14, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                        .contentShape(Capsule())
                }
                Text(season.signature)
                    .font(.ui(size: 13, weight: .semibold))
                    .opacity(0.8)
                Button { SeasonCenter.shared.close() } label: {
                    Text(L("Merci !"))
                        .font(.ui(size: 17, weight: .bold))
                        .foregroundColor(season.colors[0])
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(Color.white))
                }
                .padding(.top, 6)
                Button(action: savePicture) {
                    Label(notice ?? L("Enregistrer en image"), systemImage: notice == nil ? "photo.badge.arrow.down" : "info.circle")
                        .font(.ui(size: 15, weight: .semibold))
                        .frame(height: 36)
                }
                .disabled(saving)
                ShareLink(item: season.title + " !\n" + message) {
                    Label(L("Partager mes vœux"), systemImage: "square.and.arrow.up")
                        .font(.ui(size: 15, weight: .semibold))
                        .frame(height: 36)
                }
            }
            .foregroundColor(.white)
            .padding(24)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(colors: season.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
            .padding(24)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Carte discrète de l'accueil pendant les fêtes : la toucher rouvre les vœux, la croix la range.
struct SeasonBanner: View {
    @ObservedObject private var center = SeasonCenter.shared
    @AppStorage(Season.switchKey) private var enabled = true

    var body: some View {
        if enabled, let season = Season.current, center.hidden != season.today {
            HStack(spacing: 12) {
                Button { center.show(season) } label: {
                    HStack(spacing: 12) {
                        Image(season.emblem).resizable().scaledToFit().frame(width: 104, height: 104).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(season.titleWithName).font(.ui(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                            // Un nouveau message toutes les 5 minutes, seulement quand la carte est à l'écran.
                            TimelineView(.periodic(from: Wishes.start(of: Wishes.slot()), by: Wishes.period)) { moment in
                                let text = season.message(center.slot(moment.date))
                                Text(text).font(.ui(size: 13)).opacity(0.9).lineLimit(3).multilineTextAlignment(.leading)
                                    .id(text)
                                    .transition(.opacity)
                                    .animation(.easeInOut(duration: 0.4), value: text)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                Button { center.hide(season) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(L("Fermer"))
            }
            .buttonStyle(.plain)
            .foregroundColor(.white)
            .padding(.leading, 8)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            // La neige ne tombe que quelques secondes à chaque passage sur l'accueil : l'iPhone ne chauffe pas.
            .background(SeasonParticles(snow: season.kind == .noel || season.kind == .fetes))
            .background(LinearGradient(colors: season.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16)
            .onAppear { center.cardVisible = true }
            .onDisappear { center.cardVisible = false }
        }
    }
}

/// Le message qui passe en haut de l'écran : le toucher ouvre les vœux, le glisser vers le haut le range.
private struct SeasonPassing: View {
    let season: Season
    @ObservedObject private var center = SeasonCenter.shared
    @State private var date = Date()

    var body: some View {
        Button { center.show(season) } label: {
            HStack(spacing: 10) {
                Image(systemName: season.icon).font(.system(size: 17, weight: .semibold))
                Text(season.message(center.slot(date)))
                    .font(.ui(size: 13, weight: .medium))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: season.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 520)
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { move in
            if move.translation.height < -8 { center.stopPassing() }
        })
    }
}

private struct SeasonWishes: ViewModifier {
    /// Vidéo en lecture, app verrouillée : les vœux attendent.
    let busy: Bool
    @ObservedObject private var center = SeasonCenter.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay {
                if let season = center.shown {
                    SeasonCard(season: season).transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if let season = center.passing, center.shown == nil, !busy {
                    SeasonPassing(season: season).transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task(id: scenePhase == .active && !busy) {
                guard scenePhase == .active && !busy else { return center.stopPassing() }
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                guard !Task.isCancelled else { return }
                center.offer()
                await center.pass()
            }
    }
}

extension View {
    func seasonWishes(busy: Bool = false) -> some View { modifier(SeasonWishes(busy: busy)) }
}
