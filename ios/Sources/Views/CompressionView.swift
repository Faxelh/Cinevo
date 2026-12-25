import AVFoundation
import Photos
import SwiftUI
import UIKit

// MARK: - Source et réglages

/// Ce qu'on compresse : une vidéo de l'app ou une vidéo de la photothèque.
private enum CompressionSource: Identifiable {
    case app(Track)
    case photo(PHAsset)

    var id: String {
        switch self {
        case .app(let track): return "app-" + track.path
        case .photo(let asset): return "photo-" + asset.localIdentifier
        }
    }
}

/// Informations affichées avant de compresser.
private struct VideoFacts {
    var name = ""
    var source = CompressionPlan.Source()

    var resolution: String {
        guard source.width > 0, source.height > 0 else { return "—" }
        return "\(source.width)×\(source.height)"
    }
}

private extension CompressionPlan.Level {
    var title: String {
        switch self {
        case .light: return L("Très compacte")
        case .balanced: return L("Équilibrée")
        case .high: return L("Haute qualité")
        case .same: return L("Même définition")
        }
    }

    var detail: String {
        switch self {
        case .light: return L("480p · fichier minuscule")
        case .balanced: return L("720p · idéale pour partager")
        case .high: return L("1080p · proche de l'original")
        case .same: return L("Garde la résolution, fichier bien plus léger")
        }
    }

    var icon: String {
        switch self {
        case .light: return "arrow.down.right.and.arrow.up.left"
        case .balanced: return "scale.3d"
        case .high: return "sparkles.tv"
        case .same: return "wand.and.stars"
        }
    }
}

// MARK: - Travail de compression

/// Compresse une ou plusieurs vidéos à la suite ; les résultats sont écrits dans un dossier temporaire.
private final class CompressionJob: ObservableObject {
    enum Phase: Equatable { case idle, running, done }

    struct Result: Identifiable {
        let source: CompressionSource
        let name: String
        let before: Double
        /// Copie obtenue, s'il y en a une.
        var output: URL?
        var after = 0.0
        var note: String?
        var id: String { source.id }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress = 0.0
    @Published private(set) var current = 0
    @Published private(set) var results: [Result] = []
    private(set) var total = 0
    private var pipe: VideoPipe?
    private let longTask = LongTask()

    var made: [Result] { results.filter { $0.output != nil } }

    func start(_ items: [(source: CompressionSource, facts: VideoFacts)], choice: CompressionChoice, hevc: Bool) {
        guard phase != .running, !items.isEmpty else { return }
        discard()
        let pipe = VideoPipe()
        self.pipe = pipe
        total = items.count
        phase = .running
        longTask.begin("compression")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for (k, item) in items.enumerated() {
                if pipe.isStopped { break }
                DispatchQueue.main.async {
                    self?.current = k
                    self?.progress = 0
                }
                var result = Result(source: item.source, name: item.facts.name, before: item.facts.source.bytes)
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let base = (item.facts.name as NSString).deletingPathExtension
                let url = folder.appendingPathComponent((base.isEmpty ? "video" : base) + ".mp4")
                do {
                    guard let asset = compressionAsset(item.source, download: true) else { throw VideoPipeError.unreadable }
                    let outcome = try CompressionWork.run(asset, bytes: result.before, choice: choice, hevc: hevc, to: url, pipe: pipe) { value in
                        DispatchQueue.main.async { self?.progress = value }
                    }
                    switch outcome {
                    case .done(let size):
                        result.output = url
                        result.after = size
                    case .alreadyLight:
                        result.note = L("Déjà aussi légère que possible : l'original est gardé.")
                    case .tooLong:
                        result.note = L("Trop longue pour cette taille.")
                    }
                } catch VideoPipeError.cancelled {
                    try? FileManager.default.removeItem(at: folder)
                    break
                } catch {
                    result.note = error.localizedDescription
                }
                if result.output == nil { try? FileManager.default.removeItem(at: folder) }
                let final = result
                DispatchQueue.main.async { self?.results.append(final) }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pipe = nil
                self.longTask.end()
                self.phase = self.results.isEmpty ? .idle : .done
            }
        }
    }

    func cancel() { pipe?.cancel() }

    /// Supprime les fichiers temporaires et revient à l'état initial.
    func discard() {
        guard phase != .running else { return }
        for result in results { if let output = result.output { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) } }
        results = []
        progress = 0
        current = 0
        phase = .idle
    }
}

/// La vidéo choisie, prête à être lue. Hors du fil principal ; `download` : va la chercher sur iCloud si besoin.
private func compressionAsset(_ source: CompressionSource, download: Bool) -> AVAsset? {
    switch source {
    case .app(let track): return AVURLAsset(url: track.fileURL)
    case .photo(let photo):
        final class Box: @unchecked Sendable { var asset: AVAsset? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = download
        options.version = .current
        PHImageManager.default().requestAVAsset(forVideo: photo, options: options) { asset, _, _ in
            box.asset = asset
            done.signal()
        }
        _ = done.wait(timeout: .now() + (download ? 600 : 10))
        return box.asset
    }
}

private func compressionFacts(_ source: CompressionSource) -> VideoFacts {
    switch source {
    case .app(let track):
        return VideoFacts(name: track.title, source: .init(AVURLAsset(url: track.fileURL), bytes: fileSize(track.path)))
    case .photo(let photo):
        let bytes = photoAssetSize(photo)
        var facts = VideoFacts(name: photoAssetName(photo))
        if let asset = compressionAsset(source, download: false) { facts.source = .init(asset, bytes: bytes) }
        if facts.source.width == 0 {      // encore sur iCloud : on part de ce que Photos sait déjà
            let sound = 128.0, rate = photo.duration > 0 ? bytes * 8 / 1000 / photo.duration : 0
            facts.source = .init(width: photo.pixelWidth, height: photo.pixelHeight, fps: 30, duration: photo.duration, bytes: bytes,
                                 video: max(60, rate - sound), audio: sound, hevc: true)
        }
        return facts
    }
}

// MARK: - Vignettes

private func compressionFrame(url: URL, maxSide: CGFloat) -> UIImage? {
    let asset = AVURLAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxSide, height: maxSide)
    generator.requestedTimeToleranceBefore = .positiveInfinity
    generator.requestedTimeToleranceAfter = .positiveInfinity
    let total = max(CMTimeGetSeconds(asset.duration), 1)
    for moment in [total * 0.1, 1.0, 0.0] {
        let time = CMTime(seconds: min(max(moment, 0), max(total - 0.2, 0)), preferredTimescale: 600)
        if let image = try? generator.copyCGImage(at: time, actualTime: nil) { return UIImage(cgImage: image) }
    }
    return nil
}

/// Vraie image de la vidéo (jamais un simple pictogramme).
private struct CompressionThumb: View {
    let source: CompressionSource
    var maxSide: CGFloat = 480
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "film").font(.ui(size: 22)).foregroundStyle(.secondary)
            }
        }
        .task(id: source.id) { await load() }
    }

    private func load() async {
        switch source {
        case .app(let track):
            if let text = MediaLibrary.shared.artwork(track), let url = URL(string: text), url.isFileURL,
               let saved = UIImage(contentsOfFile: url.path) {
                image = saved
                return
            }
            let url = track.fileURL
            let side = maxSide
            image = await Task.detached { compressionFrame(url: url, maxSide: side) }.value
        case .photo(let asset):
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            let side = maxSide
            let result: UIImage? = await withCheckedContinuation { continuation in
                var answered = false
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                      contentMode: .aspectFill, options: options) { value, _ in
                    guard !answered else { return }
                    answered = true
                    continuation.resume(returning: value)
                }
            }
            image = result
        }
    }
}

// MARK: - Choix de la vidéo

/// Choisit une vidéo (photothèque ou bibliothèque de l'app), puis ouvre l'écran de réglage.
struct CompressionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var sourceTab = 0
    @State private var photoVideos: [PHAsset] = []
    @State private var photosAuthorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var chosen: [CompressionSource] = []
    @State private var selecting = false
    @State private var showDetail = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    init(startOnApp: Bool = false) {
        _sourceTab = State(initialValue: startOnApp ? 1 : 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker(L("Source"), selection: $sourceTab) {
                        Text(L("Photos")).tag(0)
                        Text(L("Vidéos de l'app")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    Text(selecting ? L("Touchez les vidéos à compresser ensemble.") : L("Touchez une vidéo pour choisir la qualité et voir la taille obtenue."))
                        .font(.ui(size: 13))
                        .foregroundStyle(.secondary)
                    if sourceTab == 0 { photosGrid } else { appGrid }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting && !chosen.isEmpty {
                    Button { showDetail = true } label: {
                        Text(L("Compresser {count} vidéo(s)", ["count": "\(chosen.count)"]))
                            .font(.ui(size: 16, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Color.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.bar)
                }
            }
            .navigationTitle(L("Compresser une vidéo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selecting ? L("Annuler") : L("Sélectionner")) {
                        selecting.toggle()
                        chosen = []
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Fermer")) { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showDetail) {
                CompressionDetailView(sources: chosen)
                    .environmentObject(model)
            }
        }
        .presentationDetents([.large])
        .onAppear { loadPhotos() }
        .onChange(of: showDetail) { open in
            guard !open else { return }
            selecting = false
            chosen = []
            refresh()   // retour de l'écran de compression : liste à jour
        }
    }

    // MARK: Vidéos de l'app

    @ViewBuilder
    private var appGrid: some View {
        if model.videos.isEmpty {
            EmptyState(icon: "film", title: L("Aucune vidéo à compresser"), subtitle: "")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 50)
        } else {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(model.videos) { track in
                    Button {
                        choose(.app(track))
                    } label: {
                        card(source: .app(track), title: track.title,
                             duration: MediaLibrary.shared.duration(track) ?? 0, bytes: fileSize(track.path))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Photothèque

    @ViewBuilder
    private var photosGrid: some View {
        switch photosAuthorization {
        case .authorized, .limited:
            if photoVideos.isEmpty {
                EmptyState(icon: "film", title: L("Aucune vidéo à compresser"),
                           subtitle: L("Votre photothèque ne contient pas de vidéo."))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(photoVideos, id: \.localIdentifier) { asset in
                        Button {
                            choose(.photo(asset))
                        } label: {
                            card(source: .photo(asset), title: photoAssetName(asset),
                                 duration: asset.duration, bytes: photoAssetSize(asset))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        case .notDetermined:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
        default:
            VStack(spacing: 12) {
                Label(L("Accès aux Photos refusé"), systemImage: "lock.circle")
                Text(L("Autorisez Cinevo à accéder à vos photos dans les Réglages pour compresser vos vidéos."))
                    .font(.ui(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(L("Ouvrir les Réglages")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        }
    }

    private func choose(_ source: CompressionSource) {
        if !selecting {
            chosen = [source]
            showDetail = true
        } else if let index = chosen.firstIndex(where: { $0.id == source.id }) {
            chosen.remove(at: index)
        } else {
            chosen.append(source)
        }
    }

    private func card(source: CompressionSource, title: String, duration: Double, bytes: Double) -> some View {
        let picked = selecting && chosen.contains { $0.id == source.id }
        return VStack(alignment: .leading, spacing: 8) {
            CompressionThumb(source: source, maxSide: 420)
                .frame(height: 112)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if duration > 0 { pill(Fmt.clock(duration)) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if bytes > 0 { pill(Fmt.size(bytes)) }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.white, picked ? Color.brand : Color.black.opacity(0.35))
                            .shadow(radius: 2)
                            .padding(7)
                    }
                }
            Text(title)
                .font(.ui(size: 13, weight: .semibold))
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
        }
        .padding(8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(picked ? Color.brand : Color.clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.62)))
            .padding(6)
    }

    /// Recharge la liste (vidéos de l'app et Photos), par exemple après une compression.
    private func refresh() {
        model.rescan(force: true) {}
        loadPhotos()
    }

    private func loadPhotos() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { updated in
                DispatchQueue.main.async {
                    photosAuthorization = updated
                    if updated == .authorized || updated == .limited { loadPhotos() }
                }
            }
            return
        }
        photosAuthorization = status
        guard status == .authorized || status == .limited else { return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .video, options: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        photoVideos = assets
    }
}

// MARK: - Réglage et résultat

private struct CompressionDetailView: View {
    let sources: [CompressionSource]
    @EnvironmentObject private var model: AppModel
    @StateObject private var job = CompressionJob()
    @AppStorage("compressionHEVC") private var hevc = true
    @AppStorage("compressionLimit") private var limit = 16.0
    @State private var facts: [VideoFacts] = []
    @State private var choice: CompressionChoice = .level(.balanced)
    @State private var message: String?
    @State private var messageIsError = false
    @State private var confirmReplace = false
    @State private var finished = false

    /// Tailles proposées, en Mo.
    private static let limits = [8.0, 16, 25, 50, 100]

    private var ready: Bool { facts.count == sources.count && !facts.isEmpty }
    private var before: Double { facts.reduce(0) { $0 + $1.source.bytes } }
    private var fromPhotos: Bool { if case .photo = sources.first { return true } else { return false } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                switch job.phase {
                case .running: progressCard
                case .done: resultCard
                case .idle:
                    if ready { options } else { ProgressView().padding(.vertical, 40) }
                }
                if let message { note(message, error: messageIsError) }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("Compression"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(job.phase == .running)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .confirmationDialog(L("Remplacer l'original ?"), isPresented: $confirmReplace, titleVisibility: .visible) {
            Button(L("Remplacer l'original"), role: .destructive) { replaceOriginals() }
            Button(L("Annuler"), role: .cancel) {}
        } message: {
            Text(L("La vidéo d'origine sera supprimée définitivement."))
        }
        .task { await loadFacts() }
        .onDisappear {
            job.cancel()
            job.discard()
        }
    }

    /// Taille annoncée pour toutes les vidéos ; celles qui n'y gagnent rien gardent la leur.
    private func estimate(_ choice: CompressionChoice) -> (size: Double, useful: Bool, possible: Bool, plan: CompressionPlan?) {
        var size = 0.0, useful = false, possible = false, first: CompressionPlan?
        for one in facts {
            let plan = choice.plan(one.source, hevc: hevc)
            if first == nil { first = plan }
            size += plan.useful ? plan.bytes : one.source.bytes
            useful = useful || plan.useful
            possible = possible || plan.possible
        }
        return (size, useful, possible, first)
    }

    // MARK: Parties de l'écran

    private var header: some View {
        HStack(spacing: 14) {
            if let first = sources.first {
                CompressionThumb(source: first, maxSide: 360)
                    .frame(width: 128, height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(sources.count > 1 ? L("{count} vidéos", ["count": "\(sources.count)"]) : (facts.first?.name ?? "…"))
                    .font(.ui(size: 15, weight: .semibold))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if before > 0 { chip(Fmt.size(before)) }
                    if sources.count == 1, let one = facts.first, one.source.duration > 0 { chip(Fmt.clock(one.source.duration)) }
                }
                if sources.count == 1, let one = facts.first, one.source.width > 0 { chip(one.resolution) }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.ui(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
    }

    private var options: some View {
        VStack(spacing: 10) {
            heading(L("Qualité"))
            ForEach(CompressionPlan.Level.allCases, id: \.self) { level in
                row(.level(level), title: level.title, detail: level.detail, icon: level.icon, recommended: level == .balanced)
            }
            heading(L("Ou une taille à ne pas dépasser")).padding(.top, 6)
            row(.limit(limit * 1_000_000), title: L("{size} Mo au plus", ["size": "\(Int(limit))"]),
                detail: L("La meilleure image possible pour un e-mail ou une messagerie"), icon: "ruler", recommended: false)
            HStack(spacing: 8) {
                ForEach(Self.limits, id: \.self) { value in
                    Button {
                        limit = value
                        choice = .limit(value * 1_000_000)
                    } label: {
                        Text("\(Int(value))")
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .foregroundStyle(limit == value ? Color.white : Color.primary)
                            .background(limit == value ? Color.brand : Color(.secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("{size} Mo au plus", ["size": "\(Int(value))"]))
                }
            }
            Toggle(isOn: $hevc) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Format HEVC, plus léger")).font(.ui(size: 15, weight: .semibold))
                    Text(L("Lu par les appareils récents. Désactivez-le pour un ancien ordinateur ou une vieille télé."))
                        .font(.ui(size: 12)).foregroundStyle(.secondary)
                }
            }
            .tint(Color.brand)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.top, 6)
        }
    }

    private func row(_ value: CompressionChoice, title: String, detail: String, icon: String, recommended: Bool) -> some View {
        let isSelected = value == choice
        let found = estimate(value)
        let gain = before > 0 ? 1 - found.size / before : 0
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            choice = value
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.ui(size: 17, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.brand)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(isSelected ? Color.brand : Color.brand.opacity(0.12)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.ui(size: 15, weight: .semibold))
                        if recommended {
                            Text(L("Recommandé"))
                                .font(.ui(size: 10, weight: .bold))
                                .foregroundStyle(Color.brand)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.brand.opacity(0.14)))
                        }
                    }
                    Text(detail).font(.ui(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    if isSelected, sources.count == 1, found.useful, let plan = found.plan {
                        Text("\(plan.width)×\(plan.height) · \(plan.video) kb/s").font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.brand)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    if found.useful {
                        Text("≈ " + Fmt.size(found.size)).font(.system(size: 14, weight: .semibold).monospacedDigit())
                        Text("−\(Int((gain * 100).rounded())) %").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.green)
                    } else {
                        Text(found.possible ? L("Aucun gain") : L("Impossible")).font(.ui(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(isSelected ? Color.brand : Color.clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var progressCard: some View {
        VStack(spacing: 14) {
            if job.total > 1 {
                Text(L("Vidéo {n} sur {total}", ["n": "\(job.current + 1)", "total": "\(job.total)"]))
                    .font(.ui(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Text("\(Int((job.progress * 100).rounded())) %")
                .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            ProgressView(value: job.progress).tint(Color.brand)
            Text(L("L'écran reste allumé pendant la compression."))
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var resultCard: some View {
        let old = job.made.reduce(0) { $0 + $1.before }, new = job.made.reduce(0) { $0 + $1.after }
        return VStack(spacing: 14) {
            if !job.made.isEmpty {
                HStack(spacing: 0) {
                    VStack(spacing: 4) {
                        Text(L("Avant")).font(.ui(size: 12)).foregroundStyle(.secondary)
                        Text(Fmt.size(old)).font(.system(size: 18, weight: .semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    VStack(spacing: 4) {
                        Text(L("Après")).font(.ui(size: 12)).foregroundStyle(.secondary)
                        Text(Fmt.size(new)).font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(Color.brand)
                    }
                    .frame(maxWidth: .infinity)
                }
                Text(L("Vous économisez {size} (−{percent} %)",
                       ["size": Fmt.size(old - new), "percent": "\(Int(((1 - new / max(old, 1)) * 100).rounded()))"]))
                    .font(.ui(size: 14, weight: .semibold))
                    .foregroundStyle(Color.green)
            }
            ForEach(job.results.filter { $0.note != nil }) { result in
                VStack(alignment: .leading, spacing: 2) {
                    if job.total > 1 { Text(result.name).font(.ui(size: 13, weight: .semibold)).lineLimit(1) }
                    Text(result.note ?? "").font(.ui(size: 13)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func note(_ text: String, error: Bool) -> some View {
        Label(text, systemImage: error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.ui(size: 13, weight: .medium))
            .foregroundStyle(error ? Color.red : Color.green)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Barre du bas

    private var bottomBar: some View {
        VStack(spacing: 10) {
            switch job.phase {
            case .running:
                barButton(L("Annuler"), icon: "xmark", primary: false) { job.cancel() }
            case .done:
                if !job.made.isEmpty { doneActions }
                Button(L("Nouvelle compression")) {
                    job.discard()
                    message = nil
                    finished = false
                }
                .font(.ui(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            case .idle:
                let useful = ready && estimate(choice).useful
                barButton(sources.count > 1 ? L("Compresser {count} vidéo(s)", ["count": "\(sources.count)"]) : L("Compresser la vidéo"),
                          icon: "arrow.down.right.and.arrow.up.left", primary: true) { start() }
                    .disabled(!useful)
                    .opacity(useful ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    @ViewBuilder
    private var doneActions: some View {
        if fromPhotos {
            barButton(finished ? L("Enregistrée dans Photos.") : L("Enregistrer dans Photos"),
                      icon: finished ? "checkmark" : "photo.badge.plus", primary: true) { saveToPhotos() }
                .disabled(finished)
        } else {
            barButton(finished ? L("Ajoutée à la bibliothèque.") : L("Ajouter à la bibliothèque"),
                      icon: finished ? "checkmark" : "plus.rectangle.on.folder", primary: true) { addToLibrary() }
                .disabled(finished)
        }
        HStack(spacing: 10) {
            ShareLink(items: job.made.compactMap(\.output)) {
                smallButton(L("Partager ou enregistrer dans Fichiers"), "square.and.arrow.up", Color.primary, Color(.tertiarySystemFill))
            }
            if !fromPhotos, !finished {
                Button { confirmReplace = true } label: {
                    smallButton(L("Remplacer l'original"), "arrow.triangle.swap", Color.red, Color.red.opacity(0.1))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func smallButton(_ title: String, _ icon: String, _ color: Color, _ back: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.ui(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .foregroundStyle(color)
            .background(back, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func barButton(_ title: String, icon: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.ui(size: 16, weight: .semibold))
            .foregroundStyle(primary ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(primary ? Color.brand : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    private func loadFacts() async {
        guard facts.isEmpty else { return }
        let list = sources
        facts = await Task.detached(priority: .userInitiated) { list.map(compressionFacts) }.value
        // On propose d'emblée le premier choix qui fait vraiment gagner de la place.
        if !estimate(choice).useful, let better = [CompressionPlan.Level.same, .light].first(where: { estimate(.level($0)).useful }) {
            choice = .level(better)
        }
    }

    private func start() {
        message = nil
        finished = false
        job.start(Array(zip(sources, facts)).map { (source: $0.0, facts: $0.1) }, choice: choice, hevc: hevc)
    }

    private func saveToPhotos() {
        PhotoSaver.saveMany(videos: job.made.compactMap(\.output), images: []) { ok, text in
            finished = ok
            messageIsError = !ok
            message = ok ? L("Enregistrée dans Photos.") : text
        }
    }

    private func libraryTarget(for original: URL) -> URL {
        let base = original.deletingLastPathComponent()
            .appendingPathComponent(original.deletingPathExtension().lastPathComponent + " (compressée)")
        var target = base.appendingPathExtension("mp4")
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = URL(fileURLWithPath: base.path + " \(number).mp4")
            number += 1
        }
        return target
    }

    private func addToLibrary() {
        do {
            for result in job.made {
                guard case .app(let track) = result.source, let output = result.output else { continue }
                try FileManager.default.copyItem(at: output, to: libraryTarget(for: track.fileURL))
            }
            finished = true
            messageIsError = false
            message = L("Ajoutée à la bibliothèque.")
        } catch {
            messageIsError = true
            message = error.localizedDescription
        }
        model.rescan(force: true) {}
    }

    private func replaceOriginals() {
        do {
            for result in job.made {
                guard case .app(let track) = result.source, let output = result.output else { continue }
                let original = track.fileURL
                let target = original.deletingPathExtension().appendingPathExtension("mp4")
                if target == original {
                    _ = try FileManager.default.replaceItemAt(original, withItemAt: output)
                } else {
                    let free = FileManager.default.fileExists(atPath: target.path) ? libraryTarget(for: original) : target
                    try FileManager.default.copyItem(at: output, to: free)
                    try FileManager.default.removeItem(at: original)
                }
            }
            finished = true
            messageIsError = false
            message = L("Original remplacé.")
        } catch {
            messageIsError = true
            message = error.localizedDescription
        }
        model.rescan(force: true) {}
    }
}

/// Extrait toute la piste sonore ou un passage choisi d'une vidéo locale.
struct VideoAudioConversionView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let track: Track
    @State private var trim = false
    @State private var duration = 1.0
    @State private var start = 0.0
    @State private var end = 1.0
    @State private var exporting = false
    @State private var progress = 0.0
    @State private var error: String?
    @State private var currentExport: AVAssetExportSession?

    var body: some View {
        NavigationStack {
            Form {
                Section(L("Vidéo source")) {
                    Text(track.title).font(.ui(.headline))
                    Text(L("Le son sera enregistré en M4A (AAC, audio MP4), à côté de la vidéo."))
                        .font(.ui(.footnote)).foregroundStyle(.secondary)
                }
                Section(L("Extrait")) {
                    Toggle(L("Couper un extrait"), isOn: $trim)
                    if trim {
                        Text(L("Début : {time}", ["time": Fmt.clock(start)]))
                        Slider(value: $start, in: 0...max(0.1, duration - 0.1))
                            .onChange(of: start) { value in if end <= value { end = min(duration, value + 0.1) } }
                        Text(L("Fin : {time}", ["time": Fmt.clock(end)]))
                        Slider(value: $end, in: min(duration, start + 0.1)...max(duration, start + 0.1))
                    }
                    if exporting {
                        ProgressView(value: progress)
                        Button(L("Annuler"), role: .destructive) { currentExport?.cancelExport() }
                    } else {
                        Button { convert() } label: { Label(L("Convertir en audio"), systemImage: "waveform") }
                    }
                    if let error { Text(error).foregroundStyle(.red).font(.ui(.footnote)) }
                }
            }
            .navigationTitle(L("Vidéo vers audio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button(exporting ? L("Annuler") : L("Fermer")) {
                    if exporting { currentExport?.cancelExport() } else { dismiss() }
                }
            } }
            .interactiveDismissDisabled(exporting)
        }
        .onAppear {
            duration = max(MediaLibrary.shared.duration(track) ?? 1, 1)
            end = duration
        }
    }

    private func convert() {
        let source = track.fileURL
        let base = source.deletingLastPathComponent().appendingPathComponent(source.deletingPathExtension().lastPathComponent + " (audio)")
        var target = base.appendingPathExtension("m4a")
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = URL(fileURLWithPath: base.path + " \(suffix).m4a")
            suffix += 1
        }
        exporting = true
        progress = 0
        error = nil
        MediaCompressor.extractAudio(source: source, target: target, start: trim ? start : 0, end: trim ? end : nil,
                                     progress: { progress = $0 }, exportSession: { currentExport = $0 }) { result in
            exporting = false
            currentExport = nil
            switch result {
            case .success:
                model.rescan(force: true) {
                    model.show(L("Audio créé : {name}", ["name": target.lastPathComponent]), .ok)
                    dismiss()
                }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }
}

private func photoAssetName(_ asset: PHAsset) -> String {
    PHAssetResource.assetResources(for: asset).first?.originalFilename ?? L("Vidéo")
}

private func photoAssetSize(_ asset: PHAsset) -> Double {
    let resource = PHAssetResource.assetResources(for: asset).first { $0.type == .video || $0.type == .fullSizeVideo }
    return (resource?.value(forKey: "fileSize") as? NSNumber)?.doubleValue ?? 0
}

