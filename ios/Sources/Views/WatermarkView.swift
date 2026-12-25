import AVFoundation
import SwiftUI

/// Ouvre l'outil « Retirer un filigrane » depuis la bibliothèque (menu d'une vidéo).
final class WatermarkCenter: ObservableObject {
    static let shared = WatermarkCenter()
    @Published var track: Track?
}

struct WatermarkPresenter: ViewModifier {
    @ObservedObject private var center = WatermarkCenter.shared
    let model: AppModel

    func body(content: Content) -> some View {
        content.sheet(item: $center.track) { track in
            WatermarkView(track: track)
                .environmentObject(model)
        }
    }
}

extension View {
    func watermarkEditor(_ model: AppModel) -> some View { modifier(WatermarkPresenter(model: model)) }
}

// MARK: - Modèle

/// Une zone à traiter, en proportions de l'image (0…1, origine en haut à gauche).
struct WatermarkZone: Identifiable, Equatable {
    let id: UUID
    var rect: CGRect

    init(id: UUID = UUID(), rect: CGRect) {
        self.id = id
        self.rect = rect
    }

    init(box: [Double]) { self.init(rect: CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1])) }

    /// Gauche, haut, droite, bas.
    var box: [Double] { [Double(rect.minX), Double(rect.minY), Double(rect.maxX), Double(rect.maxY)] }
}

/// Les zones de la dernière copie créée, pour enchaîner plusieurs vidéos d'une même source.
enum WatermarkMemory {
    private static let key = "watermarkLastZones"

    static func remember(_ zones: [WatermarkZone]) {
        let values = zones.prefix(8).map { [Double($0.rect.minX), Double($0.rect.minY), Double($0.rect.width), Double($0.rect.height)] }
        UserDefaults.standard.set(values, forKey: key)
    }

    static func last() -> [CGRect] {
        let values = UserDefaults.standard.array(forKey: key) as? [[Double]] ?? []
        return values.compactMap { v in v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : nil }
    }
}

// MARK: - Zones types par plateforme

/// Endroits où chaque plateforme pose son logo ou son pseudo.
/// Ce sont des points de départ : les zones restent modifiables.
struct WatermarkPreset: Identifiable {
    let id: String
    let name: String
    let rects: [CGRect]

    static var all: [WatermarkPreset] {
        [
            WatermarkPreset(id: "tiktok", name: "TikTok", rects: [
                CGRect(x: 0.03, y: 0.04, width: 0.42, height: 0.11),
                CGRect(x: 0.55, y: 0.83, width: 0.42, height: 0.11),
            ]),
            WatermarkPreset(id: "instagram", name: "Instagram", rects: [
                CGRect(x: 0.02, y: 0.03, width: 0.46, height: 0.08),
                CGRect(x: 0.02, y: 0.80, width: 0.52, height: 0.08),
            ]),
            WatermarkPreset(id: "facebook", name: "Facebook", rects: [
                CGRect(x: 0.60, y: 0.02, width: 0.38, height: 0.09),
                CGRect(x: 0.02, y: 0.86, width: 0.48, height: 0.09),
            ]),
            WatermarkPreset(id: "shorts", name: "YouTube Shorts", rects: [
                CGRect(x: 0.02, y: 0.80, width: 0.52, height: 0.08),
            ]),
            WatermarkPreset(id: "snapchat", name: "Snapchat", rects: [
                CGRect(x: 0.72, y: 0.03, width: 0.26, height: 0.12),
            ]),
            WatermarkPreset(id: "capcut", name: "CapCut", rects: [
                CGRect(x: 0.28, y: 0.86, width: 0.44, height: 0.10),
            ]),
            WatermarkPreset(id: "kwai", name: "Kwai / Likee", rects: [
                CGRect(x: 0.58, y: 0.84, width: 0.40, height: 0.11),
                CGRect(x: 0.03, y: 0.03, width: 0.34, height: 0.10),
            ]),
            WatermarkPreset(id: "triller", name: "Triller / Zoomerang", rects: [
                CGRect(x: 0.60, y: 0.03, width: 0.37, height: 0.10),
            ]),
            WatermarkPreset(id: "pinterest", name: "Pinterest", rects: [
                CGRect(x: 0.02, y: 0.02, width: 0.36, height: 0.09),
            ]),
            WatermarkPreset(id: "news", name: L("Chaîne TV / bandeau"), rects: [
                CGRect(x: 0.72, y: 0.04, width: 0.26, height: 0.12),
                CGRect(x: 0.0, y: 0.80, width: 1.0, height: 0.20),
            ]),
            WatermarkPreset(id: "stock", name: L("Banque d'images (centre)"), rects: [
                CGRect(x: 0.18, y: 0.40, width: 0.64, height: 0.20),
            ]),
        ]
    }

    /// Positions simples, utiles quand aucune plateforme ne correspond.
    static var corners: [WatermarkPreset] {
        [
            WatermarkPreset(id: "tl", name: L("Haut gauche"), rects: [CGRect(x: 0.02, y: 0.03, width: 0.3, height: 0.12)]),
            WatermarkPreset(id: "tr", name: L("Haut droit"), rects: [CGRect(x: 0.68, y: 0.03, width: 0.3, height: 0.12)]),
            WatermarkPreset(id: "bl", name: L("Bas gauche"), rects: [CGRect(x: 0.02, y: 0.85, width: 0.3, height: 0.12)]),
            WatermarkPreset(id: "br", name: L("Bas droit"), rects: [CGRect(x: 0.68, y: 0.85, width: 0.3, height: 0.12)]),
            WatermarkPreset(id: "top", name: L("Bandeau du haut"), rects: [CGRect(x: 0.0, y: 0.0, width: 1.0, height: 0.14)]),
            WatermarkPreset(id: "bottom", name: L("Bandeau du bas"), rects: [CGRect(x: 0.0, y: 0.86, width: 1.0, height: 0.14)]),
            WatermarkPreset(id: "center", name: L("Centre"), rects: [CGRect(x: 0.2, y: 0.42, width: 0.6, height: 0.16)]),
            WatermarkPreset(id: "four", name: L("Les quatre coins"), rects: [
                CGRect(x: 0.02, y: 0.03, width: 0.3, height: 0.11),
                CGRect(x: 0.68, y: 0.03, width: 0.3, height: 0.11),
                CGRect(x: 0.02, y: 0.86, width: 0.3, height: 0.11),
                CGRect(x: 0.68, y: 0.86, width: 0.3, height: 0.11),
            ]),
        ]
    }
}

// MARK: - Travail de l'écran

/// Cherche le logo dès l'ouverture, l'apprend, et prépare les images avant et après.
/// Un seul calcul à la fois : le plus récent remplace les autres, le téléphone ne chauffe pas pour rien.
final class WatermarkStudio: ObservableObject {
    enum Phase { case searching, learning, ready, unreadable }

    static let maxZones = 8

    @Published private(set) var phase: Phase = .searching
    @Published private(set) var before: UIImage?
    @Published private(set) var after: UIImage?
    @Published private(set) var cleaner: WatermarkCleaner?
    @Published private(set) var duration = 0.0
    @Published private(set) var proposed = false
    @Published var time = 0.0
    @Published var zones: [WatermarkZone] = [] { didSet { if zones != oldValue { learn(wait: true) } } }
    @Published var mode: WatermarkMode = .erase { didSet { if mode != oldValue { learn(wait: false) } } }
    @Published var strength = 0.5 { didSet { if mode != .erase, strength != oldValue { learn(wait: true) } } }

    private(set) var look: WatermarkLook?
    private let queue = DispatchQueue(label: "cinevo.filigrane", qos: .userInitiated)
    private let lock = NSLock()
    private var turn = 0
    private var opened = false

    private func next() -> Int { lock.lock(); defer { lock.unlock() }; turn += 1; return turn }
    private func isLast(_ value: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return turn == value }

    func open(_ url: URL) {
        guard !opened else { return }
        opened = true
        search(url)
    }

    func close() { _ = next() }

    func search(_ url: URL) {
        let token = next()
        phase = .searching
        let known = look
        queue.async { [weak self] in
            guard let look = known ?? WatermarkLook(url: url, go: { self?.isLast(token) == true }) else {
                DispatchQueue.main.async { if self?.isLast(token) == true { self?.phase = .unreadable } }
                return
            }
            let first = WatermarkPreview.image(look, at: min(1, look.duration / 2), cleaner: nil)
            DispatchQueue.main.async {
                guard let self, self.isLast(token) else { return }
                self.look = look
                self.duration = look.duration
                if self.before == nil { self.before = first.map { UIImage(cgImage: $0) } }
            }
            let found = look.detect()
            DispatchQueue.main.async {
                guard let self, self.isLast(token) else { return }
                self.proposed = !found.isEmpty
                // L'image montrée est une image où le logo est bien là.
                if let on = found.first?.on, let k = on.indices.filter({ on[$0] }).dropFirst(2).first {
                    let spans = look.spans, each = max(1, on.count / spans.count), part = min(k / each, spans.count - 1)
                    self.time = min(look.duration, spans[part].start + Double(k - part * each) / WatermarkLook.rate)
                } else {
                    self.time = min(1, look.duration / 2)
                }
                if !found.isEmpty {
                    self.zones = found.map { WatermarkZone(box: $0.box) }
                } else {
                    self.learn(wait: false)      // les zones déjà tracées, ou aucune
                }
            }
        }
    }

    private func learn(wait: Bool) {
        guard let look else { return }
        let token = next()
        cleaner = nil
        guard !zones.isEmpty else {
            after = nil
            phase = .ready
            show()
            return
        }
        phase = .learning
        let boxes = zones.map(\.box), mode = mode, strength = strength
        queue.asyncAfter(deadline: .now() + (wait ? 0.35 : 0)) { [weak self] in
            guard self?.isLast(token) == true,
                  let cleaner = WatermarkCleaner(look, boxes: boxes, mode: mode, strength: strength, go: { self?.isLast(token) == true }) else { return }
            DispatchQueue.main.async {
                guard let self, self.isLast(token) else { return }
                self.cleaner = cleaner
                self.phase = .ready
                self.show()
            }
        }
    }

    private var shown = 0

    /// Prépare les deux images de l'instant choisi.
    func show() {
        guard let look else { return }
        shown += 1
        let mine = shown, at = time, cleaner = cleaner
        queue.async { [weak self] in
            var last = true
            DispatchQueue.main.sync { last = self?.shown == mine }
            guard last else { return }
            let before = WatermarkPreview.image(look, at: at, cleaner: nil)
            let after = cleaner.flatMap { WatermarkPreview.image(look, at: at, cleaner: $0) }
            DispatchQueue.main.async {
                guard let self, self.shown == mine else { return }
                if let before { self.before = UIImage(cgImage: before) }
                self.after = after.map { UIImage(cgImage: $0) }
            }
        }
    }
}

// MARK: - Écran

struct WatermarkView: View {
    let track: Track
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var studio = WatermarkStudio()
    @StateObject private var exporter = WatermarkExporter()

    @State private var selectedID: UUID?
    @State private var drawing: CGRect?
    @State private var dragOrigin: CGRect?
    @State private var showBefore = false
    @State private var advanced = false
    @State private var note: String?

    private var selectedZone: WatermarkZone? { studio.zones.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    previewArea
                    if studio.phase != .searching && studio.phase != .unreadable {
                        HStack(spacing: 12) {
                            Picker("", selection: $showBefore) {
                                Text(L("Avant")).tag(true)
                                Text(L("Après")).tag(false)
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 200)
                            Spacer(minLength: 0)
                            if let zone = selectedZone {
                                Button(role: .destructive) {
                                    studio.zones.removeAll { $0.id == zone.id }
                                    selectedID = nil
                                } label: {
                                    Label(L("Retirer cette zone"), systemImage: "trash").font(.ui(size: 13, weight: .semibold))
                                }
                            }
                        }
                        if studio.duration > 1 { timeline }
                    }
                    statusCard
                    if let note { Text(note).font(.ui(.footnote)).foregroundColor(.secondary) }
                    if studio.phase != .searching && studio.phase != .unreadable { advancedSection }
                }
                .padding()
                .disabled(exporter.running)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .navigationTitle(L("Retirer un filigrane"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) {
                        exporter.cancel()
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: exporter.result) { result in
            if result != nil {
                WatermarkMemory.remember(studio.zones)
                model.rescan(force: true)
            }
        }
        .onAppear { studio.open(track.fileURL) }
        .onDisappear {
            studio.close()
            exporter.cancel()
        }
    }

    // MARK: - Aperçu et zones

    private var previewArea: some View {
        let image = showBefore ? studio.before : (studio.after ?? studio.before)
        let ratio = image.map { $0.size.width / max($0.size.height, 1) } ?? 16 / 9
        return GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    Color.black
                }
                Color.clear
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(drawGesture(size: size))
                    .simultaneousGesture(SpatialTapGesture().onEnded { value in tap(value.location, size: size) })
                ForEach(studio.zones) { zone in
                    zoneOverlay(zone, size: size)
                }
                if let drawing {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.yellow, lineWidth: 2)
                        .frame(width: drawing.width * size.width, height: drawing.height * size.height)
                        .offset(x: drawing.minX * size.width, y: drawing.minY * size.height)
                        .allowsHitTesting(false)
                }
                if let selected = selectedZone {
                    handles(selected, size: size)
                }
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .frame(maxHeight: UIScreen.main.bounds.height * 0.52)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if studio.phase == .searching || studio.phase == .learning {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text(studio.phase == .searching ? L("Recherche du filigrane…") : L("Effacement en préparation…"))
                        .font(.ui(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.ultraThinMaterial, in: Capsule())
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func zoneOverlay(_ zone: WatermarkZone, size: CGSize) -> some View {
        let selected = zone.id == selectedID
        let rect = zone.rect
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .stroke(selected ? Color.brand : Color.white.opacity(0.75),
                    style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected ? [] : [5, 4]))
            .background(Color.white.opacity(0.001))
            .frame(width: max(rect.width * size.width, 8), height: max(rect.height * size.height, 8))
            .contentShape(Rectangle())
            .offset(x: rect.minX * size.width, y: rect.minY * size.height)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragOrigin == nil {
                            dragOrigin = zone.rect
                            selectedID = zone.id
                        }
                        guard let origin = dragOrigin, abs(value.translation.width) + abs(value.translation.height) > 3 else { return }
                        let dx = value.translation.width / max(size.width, 1)
                        let dy = value.translation.height / max(size.height, 1)
                        let x = min(max(origin.minX + dx, 0), 1 - origin.width)
                        let y = min(max(origin.minY + dy, 0), 1 - origin.height)
                        update(zone.id) { $0.rect = CGRect(x: x, y: y, width: origin.width, height: origin.height) }
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
    }

    private func handles(_ zone: WatermarkZone, size: CGSize) -> some View {
        let r = zone.rect
        let corners: [(Int, CGPoint)] = [
            (0, CGPoint(x: r.minX, y: r.minY)),
            (1, CGPoint(x: r.maxX, y: r.minY)),
            (2, CGPoint(x: r.minX, y: r.maxY)),
            (3, CGPoint(x: r.maxX, y: r.maxY))
        ]
        return ForEach(corners, id: \.0) { corner in
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(Color.brand, lineWidth: 2))
                .frame(width: 20, height: 20)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .position(x: corner.1.x * size.width, y: corner.1.y * size.height)
                .gesture(resizeGesture(zone: zone, corner: corner.0, size: size))
        }
    }

    private func resizeGesture(zone: WatermarkZone, corner: Int, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragOrigin == nil { dragOrigin = zone.rect }
                guard let o = dragOrigin else { return }
                let dx = value.translation.width / max(size.width, 1)
                let dy = value.translation.height / max(size.height, 1)
                var minX = o.minX
                var maxX = o.maxX
                var minY = o.minY
                var maxY = o.maxY
                if corner == 0 || corner == 2 {
                    minX = min(max(o.minX + dx, 0), maxX - 0.03)
                } else {
                    maxX = max(min(o.maxX + dx, 1), minX + 0.03)
                }
                if corner == 0 || corner == 1 {
                    minY = min(max(o.minY + dy, 0), maxY - 0.03)
                } else {
                    maxY = max(min(o.maxY + dy, 1), minY + 0.03)
                }
                update(zone.id) { $0.rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) }
            }
            .onEnded { _ in dragOrigin = nil }
    }

    private func drawGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                drawing = normalized(value.startLocation, value.location, size: size)
            }
            .onEnded { value in
                let rect = normalized(value.startLocation, value.location, size: size)
                drawing = nil
                guard rect.width > 0.03, rect.height > 0.015 else { return }
                add([WatermarkZone(rect: rect)])
            }
    }

    private func normalized(_ a: CGPoint, _ b: CGPoint, size: CGSize) -> CGRect {
        let x0 = min(max(0, min(a.x, b.x) / max(size.width, 1)), 1)
        let y0 = min(max(0, min(a.y, b.y) / max(size.height, 1)), 1)
        let x1 = min(max(0, max(a.x, b.x) / max(size.width, 1)), 1)
        let y1 = min(max(0, max(a.y, b.y) / max(size.height, 1)), 1)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Un toucher sur le logo suffit : seul ce qui ne bouge pas dans la zone sera effacé.
    private func tap(_ point: CGPoint, size: CGSize) {
        if selectedID != nil { selectedID = nil; return }
        guard studio.phase != .searching, size.width > 1, size.height > 1 else { return }
        let x = min(max(point.x / size.width, 0), 1), y = min(max(point.y / size.height, 0), 1)
        let tall = size.height > size.width
        let w: CGFloat = tall ? 0.44 : 0.26, h: CGFloat = tall ? 0.11 : 0.16
        add([WatermarkZone(rect: CGRect(x: min(max(x - w / 2, 0), 1 - w), y: min(max(y - h / 2, 0), 1 - h), width: w, height: h))])
    }

    private func update(_ id: UUID, _ change: (inout WatermarkZone) -> Void) {
        guard let index = studio.zones.firstIndex(where: { $0.id == id }) else { return }
        change(&studio.zones[index])
    }

    private func add(_ new: [WatermarkZone]) {
        let room = WatermarkStudio.maxZones - studio.zones.count
        guard room > 0 else {
            note = L("Maximum 8 zones.")
            return
        }
        note = nil
        showBefore = false
        let added = Array(new.prefix(room))
        studio.zones.append(contentsOf: added)
        selectedID = added.last?.id
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 2) {
            Slider(value: $studio.time, in: 0...max(studio.duration, 0.1), onEditingChanged: { editing in
                if !editing { studio.show() }
            })
            Text(Fmt.clock(studio.time)).font(.ui(.caption).monospacedDigit()).foregroundColor(.secondary)
        }
    }

    // MARK: - État

    @ViewBuilder
    private var statusCard: some View {
        switch studio.phase {
        case .searching:
            status("sparkle.magnifyingglass", L("Cinevo cherche tout seul"), L("Il regarde ce qui ne bouge pas pendant que l'image change."), .brand)
        case .unreadable:
            status("exclamationmark.triangle", L("Cette vidéo ne peut pas être lue."), "", .orange)
        case .learning, .ready:
            if studio.zones.isEmpty {
                status("hand.tap", L("Aucun filigrane trouvé tout seul"), L("Touchez le logo sur l'image : Cinevo reconnaît sa forme et n'efface que lui."), .orange)
            } else if let cleaner = studio.cleaner, cleaner.unsure > 0 {
                status("exclamationmark.circle", L("Une zone est à vérifier"), L("Rien de fixe n'y a été reconnu : elle sera remplie avec ce qui l'entoure."), .orange)
            } else if studio.zones.count > 1 {
                status("checkmark.seal.fill", L("{count} emplacements effacés", ["count": "\(studio.zones.count)"]), L("Un logo qui change de coin est suivi image par image."), .green)
            } else {
                status("checkmark.seal.fill", L("Filigrane effacé"), L("Comparez avec Avant et Après, puis créez la copie."), .green)
            }
        }
    }

    private func status(_ icon: String, _ title: String, _ detail: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.ui(size: 19, weight: .semibold)).foregroundColor(color).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.ui(size: 15, weight: .semibold))
                if !detail.isEmpty { Text(detail).font(.ui(size: 13)).foregroundColor(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Réglages facultatifs

    private var advancedSection: some View {
        DisclosureGroup(isExpanded: $advanced) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $studio.mode) {
                    ForEach(WatermarkMode.allCases) { item in Text(item.title).tag(item) }
                }
                .pickerStyle(.segmented)
                if studio.mode != .erase {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Intensité")).font(.ui(.subheadline).weight(.semibold))
                        Slider(value: $studio.strength, in: 0...1)
                    }
                }
                HStack(spacing: 10) {
                    Menu {
                        Menu(L("Plateformes")) {
                            ForEach(WatermarkPreset.all) { preset in
                                Button(preset.name) { add(preset.rects.map { WatermarkZone(rect: $0) }) }
                            }
                        }
                        Menu(L("Positions")) {
                            ForEach(WatermarkPreset.corners) { preset in
                                Button(preset.name) { add(preset.rects.map { WatermarkZone(rect: $0) }) }
                            }
                        }
                        if !WatermarkMemory.last().isEmpty {
                            Button {
                                add(WatermarkMemory.last().map { WatermarkZone(rect: $0) })
                            } label: {
                                Label(L("Zones de la dernière fois"), systemImage: "clock.arrow.circlepath")
                            }
                        }
                    } label: {
                        Label(L("Zones rapides"), systemImage: "square.dashed").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        selectedID = nil
                        studio.search(track.fileURL)
                    } label: {
                        Label(L("Chercher à nouveau"), systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                if !studio.zones.isEmpty {
                    Button(role: .destructive) {
                        studio.zones.removeAll()
                        selectedID = nil
                    } label: {
                        Label(L("Tout effacer"), systemImage: "trash").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 12)
        } label: {
            Text(L("Réglages avancés")).font(.ui(size: 14, weight: .semibold))
        }
        .tint(.secondary)
        .padding(13)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Copie

    @ViewBuilder
    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if exporter.running {
                HStack {
                    Text(L("Création de la copie… {percent} %", ["percent": "\(Int(exporter.progress * 100))"]))
                        .font(.ui(size: 14, weight: .semibold).monospacedDigit())
                    Spacer()
                    Button(L("Annuler"), role: .destructive) { exporter.cancel() }
                }
                ProgressView(value: exporter.progress).tint(Color.brand)
            } else if let result = exporter.result {
                Label(L("Copie créée : {name}", ["name": result.lastPathComponent]), systemImage: "checkmark.circle.fill")
                    .font(.ui(size: 14, weight: .semibold))
                    .foregroundColor(.green)
                HStack(spacing: 10) {
                    ShareLink(item: result) {
                        Label(L("Partager"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        PhotoSaver.save(video: result, images: []) { ok, reason in
                            if ok {
                                model.show(L("Ajouté à l'app Photos."), .ok)
                            } else {
                                model.show(reason ?? L("Impossible d'ajouter à l'app Photos."), .warn)
                            }
                        }
                    } label: {
                        Label(L("Ajouter à l'app Photos"), systemImage: "photo.on.rectangle").lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button(L("Terminé")) { dismiss() }.buttonStyle(.borderedProminent)
                }
            } else {
                if let failed = exporter.failed {
                    Label(failed, systemImage: "exclamationmark.triangle").font(.ui(.footnote)).foregroundColor(.orange)
                }
                Button {
                    guard let look = studio.look, let cleaner = studio.cleaner else { return }
                    selectedID = nil
                    exporter.export(source: track.fileURL, look: look, cleaner: cleaner)
                } label: {
                    Label(L("Créer la copie sans filigrane"), systemImage: "wand.and.stars")
                        .font(.ui(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                }
                .buttonStyle(.borderedProminent)
                .disabled(studio.cleaner == nil)
                Text(L("L'original est conservé. La copie apparaît dans la bibliothèque, à côté de la vidéo."))
                    .font(.ui(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
