import PhotosUI
import SwiftUI
import UIKit

/// Un bloc de « Découvertes », calculé par le moteur commun (insights.py) : l'app ne fait que le dessiner.
struct InsightBlock: Identifiable {
    struct Item: Identifiable {
        let id: Int
        let path: String
        let title: String
        let detail: String
        let emoji: String
        let video: Bool
        let done: Bool
        let value: Double
        /// « Ma TV » : le programme est commencé depuis tant de secondes.
        let at: Double
    }

    let id: String
    let kind: String
    let icon: String
    let title: String
    let text: String
    let big: String
    let note: String
    let value: Double
    let goal: Int
    let choices: [Int]
    let labels: [String]
    let values: [Double]
    let peak: Int
    let cells: [Int]
    let items: [Item]
    let playAll: Bool

    init?(_ any: Any) {
        guard let raw = any as? [String: Any], let id = jsonString(raw["id"]), let kind = jsonString(raw["kind"]) else { return nil }
        self.id = id
        self.kind = kind
        icon = jsonString(raw["icon"]) ?? ""
        title = jsonString(raw["title"]) ?? ""
        text = jsonString(raw["text"]) ?? ""
        big = jsonString(raw["big"]) ?? ""
        note = jsonString(raw["note"]) ?? ""
        value = min(1, max(0, jsonDouble(raw["value"]) ?? 0))
        goal = Int(jsonDouble(raw["goal"]) ?? 30)
        choices = (raw["choices"] as? [Any] ?? []).compactMap { jsonDouble($0).map { Int($0) } }
        labels = raw["labels"] as? [String] ?? []
        values = (raw["values"] as? [Any] ?? []).map { jsonDouble($0) ?? 0 }
        peak = Int(jsonDouble(raw["peak"]) ?? -1)
        cells = (raw["cells"] as? [Any] ?? []).map { Int(jsonDouble($0) ?? 0) }
        playAll = jsonBool(raw["playall"])
        let list = raw["items"] as? [[String: Any]] ?? raw["pages"] as? [[String: Any]] ?? []
        items = list.enumerated().map { index, item in
            Item(id: index, path: jsonString(item["path"]) ?? "",
                 title: jsonString(item["title"]) ?? jsonString(item["label"]) ?? jsonString(item["big"]) ?? "",
                 detail: jsonString(item["detail"]) ?? jsonString(item["text"]) ?? jsonString(item["small"]) ?? (item["label"] == nil ? "" : jsonString(item["value"]) ?? ""),
                 emoji: jsonString(item["emoji"]) ?? "", video: jsonBool(item["video"]), done: jsonBool(item["done"]),
                 value: item["label"] == nil ? jsonDouble(item["value"]) ?? 0 : 0, at: jsonDouble(item["at"]) ?? 0)
        }
    }

    var symbol: String {
        switch icon {
        case "flag": return "flag.checkered"
        case "medal": return "medal.fill"
        case "person": return "person.fill.viewfinder"
        case "sparkles": return "sparkles"
        case "star": return "star.circle.fill"
        case "target": return "target"
        case "heart": return "heart.fill"
        case "history": return "clock.arrow.circlepath"
        case "link": return "link"
        case "calendar": return "calendar"
        case "trophy": return "trophy.fill"
        default: return "clock.fill"
        }
    }
}

/// Garde le dernier calcul : la page s'ouvre tout de suite, puis se met à jour.
final class InsightCenter: ObservableObject {
    static let shared = InsightCenter()
    @Published private(set) var blocks: [InsightBlock] = []
    @Published private(set) var level = 0
    @Published private(set) var progress = 0.0
    @Published private(set) var levelName = ""
    private var running = false
    private var again = false

    func refresh() {
        if running { again = true; return }
        running = true
        let space = MySpace.shared
        let events = space.journal.events.map { ["path": $0.path, "title": $0.title, "video": $0.video, "start": $0.start, "seconds": $0.seconds] as [String: Any] }
        let days = space.journal.days.mapValues { ["video": $0.video, "audio": $0.audio] }
        let reviews = space.reviews.values.map { ["stars": $0.stars, "date": $0.date] as [String: Any] }
        let goal = UserDefaults.standard.object(forKey: "dailyGoal") as? Int ?? 30
        let yearGoal = UserDefaults.standard.object(forKey: "yearGoal") as? Int ?? 100
        let months = (space.journal.ledger?.months ?? [:]).mapValues { list in
            list.mapValues { ["title": $0.title, "video": $0.video, "seconds": $0.seconds, "plays": $0.plays] as [String: Any] }
        }
        PythonEngine.shared.run("insights", ["events": events, "days": days, "reviews": reviews, "goal": goal, "yearGoal": yearGoal, "months": months, "lang": Lang.code,
                                             "total": space.journal.video + space.journal.audio]) { [weak self] result in
            guard let self else { return }
            self.running = false
            if let list = result["blocks"] as? [Any] {
                self.blocks = list.compactMap { InsightBlock($0) }
                let head = result["level"] as? [String: Any] ?? [:]
                self.level = Int(jsonDouble(head["level"]) ?? 0)
                self.progress = min(1, max(0, jsonDouble(head["value"]) ?? 0))
                self.levelName = [jsonString(head["name"]), jsonString(head["rank"])].compactMap { $0 }.joined(separator: " · ")
            }
            if self.again {
                self.again = false
                self.refresh()
            }
        }
    }
}

/// « Idées du moment » (ideas.py) : quoi lancer selon le temps libre. `seed` change à chaque « Autres idées ».
final class IdeaCenter: ObservableObject {
    @Published private(set) var blocks: [InsightBlock] = []
    @Published private(set) var times: [(minutes: Int, label: String)] = []
    @Published var minutes = UserDefaults.standard.object(forKey: "ideaMinutes") as? Int ?? 30
    private var seed = Int.random(in: 1...1_000_000)
    var tv = false
    var club = false
    private var asked = 0

    func refresh(_ model: AppModel, again: Bool = false) {
        if again { seed += 1 }
        UserDefaults.standard.set(minutes, forKey: "ideaMinutes")
        asked += 1
        let turn = asked
        func described(_ list: [Track]) -> [[String: Any]] {
            list.filter { $0.exists && !$0.isFolder }.map {
                ["path": $0.path, "title": $0.title, "duration": MediaLibrary.shared.duration($0) ?? 0, "uploader": $0.uploader, "date": $0.date,
                 "position": $0.isAudio ? 0 : VideoPlayerModel.savedPosition(forPath: $0.path) ?? 0, "watched": !$0.isAudio && SeriesStore.shared.isWatched($0)]
            }
        }
        // Le journal garde un chemin court : le même que celui de la bibliothèque une fois développé.
        let events = MySpace.shared.journal.events.map {
            ["path": MySpace.path($0.path), "title": $0.title, "video": $0.video, "start": $0.start, "seconds": $0.seconds] as [String: Any]
        }
        let days = MySpace.shared.journal.days.mapValues { ["video": $0.video, "audio": $0.audio] }
        let rated = MySpace.shared.reviews.values.filter { $0.stars > 0 }.map(\.date)
        PythonEngine.shared.run("ideas", ["videos": described(model.videos), "songs": described(model.songs), "events": events,
                                          "minutes": minutes, "seed": seed, "do": tv ? "tv" : club ? "club" : "ideas", "days": days, "rated": rated, "lang": Lang.code]) { [weak self] result in
            guard let self, turn == self.asked, let list = result["blocks"] as? [Any] else { return }
            self.blocks = list.compactMap { InsightBlock($0) }
            self.times = (result["times"] as? [[String: Any]] ?? []).compactMap { item in
                jsonDouble(item["minutes"]).map { (Int($0), jsonString(item["label"]) ?? "") }
            }
        }
    }
}

/// « Découvertes » : bilan, niveau, objectif, défi, succès, horloge, souvenirs… Et, avec les mêmes cartes, « Idées du moment ».
struct DiscoveriesView: View {
    var ideas = false
    /// « Ma TV » (channels.py) : des chaînes qui tournent en continu.
    var tv = false
    /// « Jeux et tops » (club.py) : classements, quiz, bingo, cassette…
    var club = false
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    @StateObject private var maker = IdeaCenter()
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var center = InsightCenter.shared
    @State private var story: InsightBlock?
    @State private var badge: InsightBlock.Item?
    /// Réponses données au quiz : bloc → rang choisi.
    @State private var answers: [String: Int] = [:]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if ideas { ideaBar }
                if tv { tvHint }
                if club { clubBar }
                if blocks.isEmpty { ProgressView().padding(.vertical, 80) }
                ForEach(blocks) { block in
                    if block.kind == "story" { storyCard(block) } else { card(block) }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .dockClearance()
        .navigationTitle(tv ? L("Ma TV") : club ? L("Jeux et tops") : ideas ? L("Idées du moment") : L("Découvertes"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            maker.tv = tv
            maker.club = club
            if ideas || tv || club { maker.refresh(model) } else { center.refresh() }
        }
        .onReceive(tick) { _ in if tv { maker.refresh(model) } }
        .fullScreenCover(item: $story) { StoryView(pages: $0.items) }
        .alert(badge.map { $0.emoji + " " + $0.title } ?? "", isPresented: Binding(get: { badge != nil }, set: { if !$0 { badge = nil } })) {
            Button(L("OK")) { badge = nil }
        } message: { Text((badge?.detail ?? "") + " · \(Int((badge?.value ?? 0) * 100)) %") }
    }

    private var blocks: [InsightBlock] { ideas || tv || club ? maker.blocks : center.blocks }

    private var tvHint: some View {
        Text(L("Vos chaînes tournent en continu : lancez-en une, vous arrivez en plein programme. Touchez un titre pour le voir depuis le début."))
            .font(.ui(size: 14)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var clubBar: some View {
        HStack(spacing: 12) {
            Text(L("Classements, quiz, bingo et cassette, faits avec votre bibliothèque."))
                .font(.ui(size: 14)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                answers = [:]
                maker.refresh(model, again: true)
            } label: {
                Label(L("Nouveau tirage"), systemImage: "arrow.triangle.2.circlepath").font(.ui(size: 15, weight: .semibold))
            }
        }
    }

    /// Une réponse, puis la bonne s'allume.
    private func quiz(_ block: InsightBlock) -> some View {
        let chosen = answers[block.id]
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(block.items) { item in
                let shown = chosen != nil && (item.done || chosen == item.id)
                Button { answers[block.id] = item.id } label: {
                    HStack {
                        Text(item.title).font(.ui(size: 15, weight: .medium)).multilineTextAlignment(.leading).lineLimit(2)
                        Spacer(minLength: 8)
                        if shown { Image(systemName: item.done ? "checkmark.circle.fill" : "xmark.circle.fill") }
                    }
                    .foregroundColor(shown ? .white : .primary)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(shown ? (item.done ? Color.green : Color.red) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(chosen != nil)
            }
            if let chosen, block.labels.count == 2, block.items.indices.contains(chosen) {
                Text(block.labels[block.items[chosen].done ? 0 : 1]).font(.ui(size: 15, weight: .bold))
            }
        }
    }

    /// Le temps libre, puis « Autres idées ».
    private var ideaBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Combien de temps avez-vous ?")).font(.ui(size: 17, weight: .bold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(maker.times, id: \.minutes) { time in
                        let on = time.minutes == maker.minutes
                        Button {
                            maker.minutes = time.minutes
                            maker.refresh(model)
                        } label: {
                            Text(time.label).font(.ui(size: 14, weight: .semibold)).foregroundColor(on ? .white : .primary)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(on ? Color.brand : Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button { maker.refresh(model, again: true) } label: { Label(L("Autres idées"), systemImage: "arrow.triangle.2.circlepath").font(.ui(size: 15, weight: .semibold)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func storyCard(_ block: InsightBlock) -> some View {
        Button { story = block } label: {
            HStack(spacing: 14) {
                Image(systemName: block.symbol).font(.system(size: 30, weight: .bold))
                VStack(alignment: .leading, spacing: 3) {
                    Text(block.title).font(.ui(size: 21, weight: .heavy))
                    Text(block.text).font(.ui(size: 14)).opacity(0.9)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.system(size: 34))
            }
            .foregroundColor(.white)
            .padding(20)
            .background(LinearGradient(colors: [.brand, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func card(_ block: InsightBlock) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: block.symbol).font(.ui(size: 16, weight: .semibold)).foregroundColor(.brand)
                    .frame(width: 34, height: 34).background(Color.brand.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(block.title).font(.ui(size: 17, weight: .bold))
                Spacer(minLength: 4)
                if block.playAll {
                    Button { playAll(block) } label: { Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundColor(.brand) }
                        .buttonStyle(.plain).accessibilityLabel(L("Tout lire"))
                }
            }
            if !block.big.isEmpty { Text(block.big).font(.ui(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true) }
            content(block)
            if !block.text.isEmpty { Text(block.text).font(.ui(size: 14)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !block.note.isEmpty { Text(block.note).font(.ui(size: 12)).foregroundColor(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func content(_ block: InsightBlock) -> some View {
        switch block.kind {
        case "meter":
            ProgressView(value: block.value).tint(.brand)
        case "goal":
            ProgressView(value: block.value).tint(.brand)
            HStack(spacing: 6) {
                ForEach(Array(block.choices.enumerated()), id: \.element) { index, minutes in
                    let on = minutes == block.goal
                    Button {
                        UserDefaults.standard.set(minutes, forKey: block.id == "year" ? "yearGoal" : "dailyGoal")
                        center.refresh()
                    } label: {
                        Text(block.labels.indices.contains(index) ? block.labels[index] : "\(minutes)")
                            .font(.ui(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundColor(on ? .white : .primary)
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(on ? Color.brand : Color(.tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        case "badges":
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
                ForEach(block.items) { item in badgeCell(item) }
            }
        case "quiz":
            quiz(block)
        case "bars":
            bars(block)
        case "grid":
            calendar(block.cells)
        case "rows":
            ForEach(block.items) { item in
                HStack(alignment: .top) {
                    Text(item.title).font(.ui(size: 15)).lineLimit(3)
                    Spacer(minLength: 12)
                    Text(item.detail).font(.ui(size: 15, weight: .semibold)).multilineTextAlignment(.trailing)
                }
            }
        case "live":
            ProgressView(value: block.value).tint(.red)
            ForEach(block.items) { item in titleRow(item) }
        case "titles":
            ForEach(block.items) { item in titleRow(item) }
        default:
            EmptyView()
        }
    }

    private func badgeCell(_ item: InsightBlock.Item) -> some View {
        Button { badge = item } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 4)
                    Circle().trim(from: 0, to: item.value).stroke(Color.brand, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(item.emoji).font(.system(size: 24)).grayscale(item.done ? 0 : 1).opacity(item.done ? 1 : 0.45)
                }
                .frame(width: 54, height: 54)
                Text(item.title).font(.ui(size: 11, weight: .medium)).foregroundColor(item.done ? .primary : .secondary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(height: 30, alignment: .top)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title + ", \(Int(item.value * 100)) %")
    }

    private func bars(_ block: InsightBlock) -> some View {
        let most = max(1, block.values.max() ?? 1)
        return VStack(spacing: 5) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(block.values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(index == block.peak ? Color.brand : Color.brand.opacity(value > 0 ? 0.45 : 0.12))
                        .frame(height: max(4, 80 * value / most)).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 84, alignment: .bottom)
            HStack(spacing: 0) {
                ForEach(block.labels, id: \.self) { Text($0).font(.ui(size: 11)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(block.text)
    }

    /// Une colonne par semaine, du lundi au dimanche.
    private func calendar(_ cells: [Int]) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<(cells.count / 7), id: \.self) { week in
                VStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { day in
                        let level = cells[week * 7 + day]
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(level < 0 ? Color.clear : level == 0 ? Color(.tertiarySystemFill) : Color.brand.opacity(0.25 + 0.1875 * Double(level)))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func titleRow(_ item: InsightBlock.Item) -> some View {
        let track = model.track(path: MySpace.path(item.path))
        return Button {
            if let track { play([track], from: 0, live: tv) } else { model.show(L("Ce fichier n'est plus dans la bibliothèque."), .info) }
        } label: {
            HStack(spacing: 12) {
                if let track {
                    TrackArtwork(track: track, width: item.video ? 74 : 44, height: 44)
                } else {
                    Artwork(url: nil, seed: item.path, icon: item.video ? "film" : "music.note", width: item.video ? 74 : 44, height: 44, radius: 8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.ui(size: 15, weight: .medium)).foregroundColor(track == nil ? .secondary : .primary).lineLimit(2)
                    Text(item.detail).font(.ui(size: 12)).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func playAll(_ block: InsightBlock) {
        let tracks = block.items.compactMap { model.track(path: MySpace.path($0.path)) }
        if tracks.isEmpty { model.show(L("Ce fichier n'est plus dans la bibliothèque."), .info) } else { play(tracks, from: tracks.first?.path == MySpace.path(block.items[0].path) ? block.items[0].at : 0, live: tv) }
    }

    /// « Ma TV » : en direct, ou depuis le début ; jamais à l'endroit où la vidéo avait été laissée.
    private func play(_ tracks: [Track], from: Double, live: Bool) {
        guard live, let first = tracks.first else { return model.play(tracks, start: 0) }
        if !first.isAudio { VideoPlayerModel.pendingStart = (first.path, from) }
        model.play(tracks, start: 0)
        if first.isAudio, from > 5 { model.seekSong(to: from) }
    }
}

/// Le bilan de l'année, une page à la fois.
struct StoryView: View {
    let pages: [InsightBlock.Item]
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private let colors: [[Color]] = [[.brand, .indigo], [.orange, .pink], [.purple, .blue], [.teal, .green], [.red, .purple], [.blue, .black]]

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: colors[page % colors.count], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.4), value: page)
            TabView(selection: $page) {
                ForEach(pages) { item in
                    VStack(spacing: 20) {
                        Text(item.emoji).font(.system(size: 88))
                        Text(item.title).font(.system(size: 36, weight: .heavy, design: .rounded)).minimumScaleFactor(0.5).lineLimit(5)
                        Text(item.detail).font(.system(size: 19, weight: .medium)).opacity(0.9)
                    }
                    .multilineTextAlignment(.center)
                    .foregroundColor(.white)
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { if page < pages.count - 1 { withAnimation { page += 1 } } else { dismiss() } }
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(Color.black.opacity(0.25), in: Circle())
            }
            .padding(16)
            .accessibilityLabel(L("Fermer"))
        }
    }
}

// MARK: - Profil vivant

/// La photo de profil réagit : un toucher propose de l'agrandir, de la changer ou de la retirer.
struct EditablePhoto: View {
    let size: CGFloat
    var progress: Double?
    @AppStorage("faxelProfilePhotoPath") private var path = ""
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var large = false

    var body: some View {
        Menu {
            if !path.isEmpty { Button { large = true } label: { Label(L("Agrandir la photo"), systemImage: "arrow.up.left.and.arrow.down.right") } }
            Button { picking = true } label: { Label(L("Choisir une photo"), systemImage: "photo") }
            if !path.isEmpty { Button(role: .destructive) { path = "" } label: { Label(L("Retirer la photo de profil"), systemImage: "trash") } }
        } label: {
            ProfilePhoto(size: size)
                .overlay {
                    ZStack {
                        Circle().stroke(progress == nil ? Color.brand : Color.brand.opacity(0.22), lineWidth: 3.5)
                        if let progress {
                            Circle().trim(from: 0, to: max(0.02, progress))
                                .stroke(Color.brand, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill").font(.system(size: max(10, size * 0.13), weight: .bold)).foregroundColor(.white)
                        .padding(size * 0.07).background(Color.brand, in: Circle())
                }
                .contentShape(Circle())
        }
        .accessibilityLabel(L("Modifier la photo de profil"))
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { item in savePhoto(item, key: "faxelProfilePhotoPath", side: 600) { picked = nil } }
        .fullScreenCover(isPresented: $large) {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = storedPhoto(path) { Image(uiImage: image).resizable().scaledToFit() }
            }
            .contentShape(Rectangle())
            .onTapGesture { large = false }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("Fermer"))
        }
    }
}

/// En haut de « Mon espace » : la photo, le nom, le @pseudo et le niveau se touchent.
struct LiveProfileHeader: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var center = InsightCenter.shared
    @AppStorage("faxelProfileName") private var name = ""
    @AppStorage("profilePseudo") private var pseudo = ""
    @AppStorage("profileBio") private var bio = ""

    var body: some View {
        HStack(spacing: 16) {
            EditablePhoto(size: 78, progress: center.level > 0 ? center.progress : nil)
            VStack(alignment: .leading, spacing: 4) {
                Button { SettingsNavigator.shared.open(.profile) } label: {
                    HStack(spacing: 6) {
                        Text(name.isEmpty ? L("Votre nom") : name).font(.ui(size: 21, weight: .bold)).lineLimit(1)
                        Image(systemName: "pencil").font(.ui(size: 13, weight: .semibold)).foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityHint(L("Modifier le profil"))
                if !pseudo.isEmpty {
                    Button {
                        UIPasteboard.general.string = "@" + pseudo
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        model.show(L("Nom d'utilisateur copié."), .ok)
                    } label: { Text("@" + pseudo).font(.ui(size: 14, weight: .medium)).foregroundColor(.brand).lineLimit(1).contentShape(Rectangle()) }
                }
                if !bio.isEmpty { Text(bio).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(3) }
                if center.level > 0 {
                    Button { SettingsNavigator.shared.open(.discover) } label: {
                        Label(center.levelName, systemImage: "star.circle.fill")
                            .font(.ui(size: 12, weight: .semibold)).foregroundColor(.brand).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Color.brand.opacity(0.13), in: Capsule())
                    }
                }
            }
            .buttonStyle(.borderless)
            .foregroundColor(.primary)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Entre amis (visible seulement si le serveur le propose)

let reactionKinds: [(id: String, emoji: String)] = [("love", "❤️"), ("fire", "🔥"), ("clap", "👏"), ("laugh", "😂"), ("wow", "😮")]
private let moodChoices = ["🎧", "😍", "🔥", "🎬", "🕺", "😴", "😢", "💪"]

struct ReactionBar: View {
    @ObservedObject private var store = AccountStore.shared
    let post: String
    @Binding var error: String?

    var body: some View {
        if store.social {
            let known = store.reactions[post]
            HStack(spacing: 6) {
                ForEach(reactionKinds, id: \.id) { kind in
                    let count = known?.counts[kind.id] ?? 0, mine = known?.mine == kind.id
                    Button { store.react(post, mine ? "" : kind.id) { error = $0 } } label: {
                        Text(count > 0 ? "\(kind.emoji) \(count)" : kind.emoji).font(.system(size: 13))
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(mine ? Color.brand.opacity(0.28) : Color(.tertiarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 3)
        }
    }
}

/// Humeur, conseils reçus et classement, en haut du fil.
struct SocialSections: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = AccountStore.shared
    @Binding var error: String?
    @State private var text = ""

    var body: some View {
        if store.social {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(moodChoices, id: \.self) { emoji in
                            Button { store.setMood(emoji, text) { error = $0 } } label: {
                                Text(emoji).font(.system(size: 26)).frame(width: 46, height: 46)
                                    .background(mine?.emoji == emoji ? Color.brand.opacity(0.3) : Color(.tertiarySystemFill), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                TextField(L("Quelques mots (facultatif)"), text: $text).submitLabel(.done)
                    .onChange(of: text) { value in if value.count > 60 { text = String(value.prefix(60)) } }
                    .onSubmit { if let mine { store.setMood(mine.emoji, text) { error = $0 } } }
                if mine != nil { Button(L("Retirer mon humeur"), role: .destructive) { text = ""; store.setMood("", "") { error = $0 } } }
            } header: { Text(L("Mon humeur")) } footer: { Text(L("Vos amis la voient pendant 24 heures.")) }
            .onAppear { text = mine?.text ?? "" }
            if !store.inbox.isEmpty {
                Section(L("Conseils de mes amis")) { ForEach(store.inbox) { item in advice(item) } }
            }
            if store.ranking.count > 1 {
                Section(L("Classement de la semaine")) {
                    ForEach(Array(store.ranking.enumerated()), id: \.element.id) { index, person in
                        HStack(spacing: 12) {
                            Text(["🥇", "🥈", "🥉"].indices.contains(index) ? ["🥇", "🥈", "🥉"][index] : "\(index + 1)").frame(width: 30)
                            Text(person.mine ? L("Vous") : person.name).font(.ui(size: 15, weight: person.mine ? .bold : .medium)).lineLimit(1)
                            Spacer()
                            Text(Fmt.spent(person.seconds)).font(.ui(size: 14)).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var mine: FriendMood? { store.profile.flatMap { store.moods[$0.id] } }

    private func advice(_ item: Advice) -> some View {
        HStack(spacing: 12) {
            MemberPhoto(member: item.author, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("{name} vous conseille", ["name": item.author.name])).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                Text(item.title).font(.ui(size: 15, weight: .semibold)).lineLimit(2)
                if !item.note.isEmpty { Text(item.note).font(.ui(size: 13)).foregroundColor(.secondary) }
            }
            Spacer(minLength: 4)
            Button {
                UserDefaults.standard.set(item.title, forKey: "searchQuery")
                model.searchOnline(item.title)
                model.showSearch = true
            } label: { Image(systemName: "magnifyingglass").frame(width: 38, height: 38).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundColor(.brand).accessibilityLabel(L("Chercher dans Cinevo"))
        }
        .swipeActions { Button(L("Supprimer"), role: .destructive) { store.dismissAdvice(item.id) { error = $0 } } }
    }
}

/// « Conseiller un titre » : choisi dans ce qu'on a lu récemment, avec un petit mot.
struct AdviseSheet: View {
    let person: Member
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @State private var note = ""
    @State private var error: String?

    private var recent: [PlayJournal.Event] {
        var seen = Set<String>()
        return MySpace.shared.journal.events.filter { $0.seconds >= 8 && seen.insert($0.title).inserted }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(L("Un petit mot (facultatif)"), text: $note)
                        .onChange(of: note) { value in if value.count > 140 { note = String(value.prefix(140)) } }
                    if let error { Text(error).foregroundColor(.orange) }
                }
                Section {
                    ForEach(recent.prefix(60)) { event in
                        Button {
                            AccountStore.shared.advise(person.id, title: event.title, video: event.video, note: note) { message in
                                error = message
                                guard message == nil else { return }
                                model.show(L("Titre conseillé."), .ok)
                                dismiss()
                            }
                        } label: { Label(event.title, systemImage: event.video ? "film" : "music.note").foregroundColor(.primary).lineLimit(2) }
                    }
                }
            }
            .navigationTitle(L("Conseiller un titre"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } } }
        }
    }
}
