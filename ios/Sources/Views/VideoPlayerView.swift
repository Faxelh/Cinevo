import AVKit
import SwiftUI
import Translation
import UniformTypeIdentifiers

/// Toujours visible quand le micro écoute, même commandes cachées ; le toucher coupe le micro.
private struct MicMark: View {
    @ObservedObject private var hands = HandsFree.shared

    var body: some View {
        if hands.listening {
            VStack {
                HStack {
                    Button { hands.stop() } label: {
                        Label("« \(VoiceOrders.wake[HandsFree.language] ?? "")… »", systemImage: "mic.fill")
                            .font(.ui(size: 12, weight: .semibold)).foregroundColor(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color.red.opacity(0.75)))
                    }
                    .accessibilityLabel(L("Couper le micro"))
                    Spacer()
                }
                Spacer()
            }
            .padding(.leading, 20).padding(.top, 64)
        }
    }
}

/// Image assombrie pendant un passage qui clignote, et avertissement au premier trouvé.
private struct FlashShade: View {
    @ObservedObject var clock: VideoClock
    @ObservedObject private var flashes = FlashGuard.shared
    @State private var warned = false

    var body: some View {
        let flashing = flashes.isFlashing(clock.time)
        ZStack(alignment: .top) {
            if flashing { Color.black.opacity(0.72) }
            if warned || flashing {
                Label(L("Flashs dans cette vidéo : image assombrie."), systemImage: "bolt.trianglebadge.exclamationmark.fill")
                    .font(.ui(size: 14, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(.black.opacity(0.75)))
                    .padding(.top, 90)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: flashes.spans.isEmpty) { none in
            guard !none else { return }
            warned = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { warned = false }
        }
    }
}

private enum PlayerPanel: String, Identifiable {
    case subtitles, options, episodes, translation, speed, ai, dubbing
    case watermark, chapters, clip, marks, search, party, cast
    var id: String { rawValue }
}

/// Lecteur vidéo plein écran : portrait / paysage, sous-titres, vitesse,
/// pistes audio, gestes (double-toucher pour avancer, glisser pour la
/// luminosité et le volume, pincer pour remplir l'écran), verrou.
/// Réplique touchée : la revoir, la copier ou la traduire (traduction d'iOS, sinon Google Traduction).
private struct CueActions: ViewModifier {
    @Binding var text: String?
    let video: VideoPlayerModel
    @State private var translating = false
    @State private var translated = ""
    @State private var wasPlaying = false

    func body(content: Content) -> some View {
        content
            .onChange(of: text) { value in
                guard value != nil else { return }
                wasPlaying = video.isPlaying
                if wasPlaying { video.pause() }
            }
            .confirmationDialog(L("Réplique"), isPresented: Binding(get: { text != nil }, set: { if !$0 { close() } }),
                                titleVisibility: .visible, presenting: text) { line in
                Button(L("Revoir la réplique")) {
                    video.replayCue()
                    text = nil
                }
                Button(L("Copier")) {
                    UIPasteboard.general.string = line
                    close()
                }
                Button(L("Traduire")) {
                    translated = line
                    text = nil
                    translating = true
                }
                Button(L("Annuler"), role: .cancel) { close() }
            } message: { line in
                Text(line)
            }
            .modifier(CueTranslation(text: translated, isPresented: $translating, onDone: {
                if wasPlaying { video.play() }
            }))
    }

    private func close() {
        text = nil
        if wasPlaying { video.play() }
        wasPlaying = false
    }
}

/// Traduction d'une réplique : fenêtre de traduction d'iOS (17.4 et plus), sinon Google Traduction.
private struct CueTranslation: ViewModifier {
    let text: String
    @Binding var isPresented: Bool
    let onDone: () -> Void
    @Environment(\.openURL) private var openURL

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.4, *) {
            content
                .translationPresentation(isPresented: $isPresented, text: text)
                .onChange(of: isPresented) { on in if !on { onDone() } }
        } else {
            content.onChange(of: isPresented) { on in
                guard on else { return }
                isPresented = false
                let target = Locale.current.language.languageCode?.identifier ?? "fr"
                var parts = URLComponents(string: "https://translate.google.com/")
                parts?.queryItems = [URLQueryItem(name: "sl", value: "auto"), URLQueryItem(name: "tl", value: target),
                                     URLQueryItem(name: "text", value: text), URLQueryItem(name: "op", value: "translate")]
                if let url = parts?.url { openURL(url) }
            }
        }
    }
}

struct VideoPlayerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var video: VideoPlayerModel
    @ObservedObject private var library = MediaLibrary.shared
    let session: VideoSession
    /// Paysage sur iPhone : place libre en haut pour des boutons directs.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @AppStorage("subtitlePoints") private var subtitlePoints = 15.0
    @AppStorage("subtitleBackground") private var subtitleBackground = true
    @AppStorage("subtitlePosition") private var subtitlePosition = "bottom"
    @AppStorage("subtitleMargin") private var subtitleMargin = 0.0
    @AppStorage("subtitleColor") private var subtitleColor = "white"
    @AppStorage("videoSpeechLanguage") private var videoSpeechLanguage = "fr-FR"
    @AppStorage("subtitleTargetLanguage") private var subtitleTargetLanguage = "fr"
    @AppStorage("autoLandscape") private var autoLandscape = true
    @AppStorage("autoSubtitles") private var autoSubtitles = true
    @AppStorage("autoNextVideo") private var autoNextVideo = true
    @AppStorage(SystemSurface.settingKey) private var playerChoice = "cinevo"
    @ObservedObject private var cast = CastCenter.shared
    @AppStorage(VoiceTap.settingKey) private var clearVoice = false
    @AppStorage("videoNightLevel") private var nightLevel: Double = 0
    @AppStorage("subtitlesOnline") private var subtitlesOnline = false
    @AppStorage("subtitleWhisper") private var subtitleWhisper = false
    @AppStorage("subtitleReview") private var subtitleReview = false
    @State private var openAIKeyText = ""
    @State private var hasOpenAIKey = CloudVoice.apiKey != nil
    @AppStorage("subtitleSounds") private var subtitleSounds = true

    @State private var controlsVisible = true
    @State private var hideWork: DispatchWorkItem?
    /// Les commandes viennent de s'effacer toutes seules : un doigt déjà parti vers un bouton le touche encore.
    @State private var keysLinger = false
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var touchLocked = false
    @State private var rotationLocked = false
    @Environment(\.scenePhase) private var scenePhase
    /// Orientation affichée avant de quitter l'app, pour la retrouver au retour.
    @State private var orientationBefore: UIInterfaceOrientationMask?
    @State private var seekFlash: (forward: Bool, amount: Int)?
    @State private var seekFlashWork: DispatchWorkItem?
    @State private var hud: (icon: String, value: Double, left: Bool)?
    @State private var scrubStart: Double = 0
    @State private var scrubPreview: Double?
    @StateObject private var preview = FramePreview()
    @ObservedObject private var scenes = SceneScan.shared
    @ObservedObject private var marks = Bookmarks.shared
    @State private var searchText = ""
    @State private var newMarkName = ""
    @State private var snapshotImage: UIImage?
    @State private var dragStart: CGFloat = 0
    @State private var dragKind = 0
    @State private var pinchHandled = false
    /// Agrandissement de l'image (1 = normal) et déplacement quand elle est agrandie.
    @State private var zoom: CGFloat = 1
    /// Début de l'intro en cours de repérage (−1 : rien de commencé).
    @State private var introStart: Double = -1
    @State private var zoomStart: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize = .zero
    @State private var importingSubtitle = false
    @State private var noticeText: String?
    /// Réplique touchée (actions : revoir, copier, traduire).
    @State private var cueActionsFor: String?
    @State private var recognizeMusic = false
    @State private var translateCue = false
    @State private var subtitleGenerationError: String?
    @State private var generatingSubtitles = false
    @State private var detectingLanguage = false
    @State private var playerPanel: PlayerPanel?
    /// Dernier toucher sur l'image (double toucher = ±10 s, sans retarder le toucher simple).
    @State private var lastTap: (time: Date, forward: Bool, visibleBefore: Bool)?
    @State private var seekingUntil = Date.distantPast
    @State private var confirmRepair = false
    @State private var sleepChoice = 0

    private static let speeds: [Float] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5]

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                if systemPlayer {
                    SystemSurface(video: video).ignoresSafeArea()
                } else {
                    VideoSurface(video: video, fill: video.fill)
                        .scaleEffect(zoom)
                        .offset(pan)
                        .ignoresSafeArea()
                        .animation(.easeOut(duration: 0.15), value: zoom)
                }
                // Mode nuit : assombrit l'image au-delà du minimum de l'iPhone.
                FlashShade(clock: video.clock)
                MicMark()
                if nightLevel > 0.01 {
                    Color.black
                        .opacity(min(0.85, nightLevel))
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                HiddenVolumeView()
                    .frame(width: 2, height: 2)
                    .allowsHitTesting(false)

                if systemPlayer {
                    // Les commandes sont celles d'iOS : rien ne doit arrêter le doigt par-dessus.
                    subtitleLayer(landscape: landscape, size: geometry.size).allowsHitTesting(false)
                } else {
                    gestureLayer(size: geometry.size)
                    subtitleLayer(landscape: landscape, size: geometry.size)
                }

                if video.isBuffering && !scrubbing {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.4)
                        .allowsHitTesting(false)
                }

                if let flash = seekFlash {
                    seekBubble(flash.forward, flash.amount)
                        .frame(maxWidth: .infinity, alignment: flash.forward ? .trailing : .leading)
                        .padding(.horizontal, landscape ? 90 : 40)
                        .allowsHitTesting(false)
                }

                if let hud = hud {
                    hudView(hud.icon, hud.value)
                        .frame(maxWidth: .infinity, alignment: hud.left ? .leading : .trailing)
                        .padding(.horizontal, landscape ? 70 : 28)
                        .allowsHitTesting(false)
                }

                if let target = scrubPreview {
                    scrubBubble(target)
                        .allowsHitTesting(false)
                }

                if video.boosted {
                    VStack {
                        Label(L("Vitesse ×2"), systemImage: "forward.fill")
                            .font(.ui(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.black.opacity(0.65)))
                            .padding(.top, landscape ? 24 : 70)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // « Passer le récapitulatif » puis « Passer l'intro », comme sur Netflix.
                // Suit l'horloge du lecteur : seul ce bouton est recalculé quand le temps avance.
                VideoClockReader(clock: video.clock) { _ in
                if let skip = skipAction {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                switch skip.target {
                                case -1: video.endRecall()
                                case -2: video.startRecall()
                                default: video.seek(to: skip.target)
                                }
                            } label: {
                                Text(skip.label)
                                    .font(.ui(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 11)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(Color.black.opacity(0.72))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .stroke(Color.white.opacity(0.6), lineWidth: 1)
                                            )
                                    )
                            }
                            .padding(.trailing, landscape ? 40 : 22)
                            .padding(.bottom, landscape ? 90 : 130)
                        }
                    }
                }
                }

                if showNextCard {
                    nextEpisodeCard(landscape: landscape)
                }

                if cast.active { castCover }

                if systemPlayer {
                    systemBar
                } else if touchLocked {
                    lockedOverlay
                } else if controlsVisible || keysLinger {
                    controls(landscape: landscape)
                        .opacity(controlsVisible ? 1 : 0.02)
                        .transition(.opacity)
                }

                if let text = noticeText {
                    VStack {
                        Text(text)
                            .font(.ui(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(Color.black.opacity(0.7)))
                            .padding(.horizontal, 24)
                            .padding(.top, landscape ? 60 : 110)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
        }
        .statusBarHidden(!controlsVisible || touchLocked)
        .modifier(CueActions(text: $cueActionsFor, video: video))
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear(perform: start)
        .onChange(of: video.current?.id) { _ in prepareScan() }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                // Au retour (Centre de contrôle, autre app, sélecteur), l'écran peut être
                // revenu en portrait : on remet la vidéo comme elle était.
                Orientation.allow(.allButUpsideDown)
                if let before = orientationBefore {
                    orientationBefore = nil
                    let wasLandscape = before == .landscapeLeft || before == .landscapeRight
                    if wasLandscape != Orientation.isLandscape {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            Orientation.rotate(to: before)
                        }
                    }
                }
            default:
                if orientationBefore == nil { orientationBefore = Orientation.current }
            }
        }
        .onChange(of: session.id) { _ in start() }
        .onDisappear(perform: finish)
        .onChange(of: video.notice) { text in
            guard let text = text else { return }
            showNotice(text)
            video.notice = nil
        }
        .onChange(of: video.isPlaying) { playing in
            if playing { scheduleHide() } else { showControls(autoHide: false) }
        }
        .onChange(of: playerPanel) { panel in
            if panel == nil {
                scheduleHide()
            } else {
                hideWork?.cancel()
                controlsVisible = true
            }
        }
        .onChange(of: video.index) { _ in
            autoRotate()
        }
        .onChange(of: library.metas[video.current?.path ?? ""]) { _ in
            autoRotate()
        }
        .sheet(item: $playerPanel) { panel in
            Group {
                switch panel {
                case .subtitles: subtitleOptionsSheet
                case .ai: aiPanel
                case .dubbing: DubbingView().environmentObject(video).environmentObject(model)
                case .options: moreOptionsPanel
                case .episodes: episodeListPanel
                case .speed: speedOptionsPanel
                case .translation:
                    if #available(iOS 18.0, *), let subtitle = video.selectedExternal {
                        SubtitleTranslationView(sourceURL: subtitle, initialSourceLanguage: subtitleSpeechLanguageCode,
                                                initialTargetLanguage: subtitleTargetLanguage == "none" ? "fr" : subtitleTargetLanguage) { translated in
                            let target = translated.deletingPathExtension().pathExtension
                            video.importSubtitle(translated, tag: (target.isEmpty ? "fr" : target) + ".ia")
                            try? FileManager.default.removeItem(at: translated)
                            playerPanel = nil
                            showNotice(L("Sous-titres traduits et ajoutés au lecteur."))
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "translate").font(.ui(size: 34)).foregroundStyle(Color.brand)
                            Text(L("iOS 18 requis")).font(.ui(.headline))
                            Text(L("La traduction locale des sous-titres nécessite iOS 18 ou une version ultérieure."))
                                .font(.ui(.footnote)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button(L("Fermer")) { playerPanel = nil }
                                .buttonStyle(.borderedProminent)
                        }.padding()
                    }
                case .watermark:
                    if let track = video.current { WatermarkView(track: track).environmentObject(model) }
                case .chapters:
                    chaptersPage
                case .party:
                    PartyPanel(video: video)
                case .cast:
                    CastPanel(video: video)
                case .marks:
                    marksPage
                case .search:
                    searchPage
                case .clip:
                    if let track = video.current {
                        ClipView(track: track, start: video.currentTime)
                            .environmentObject(model)
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fileImporter(isPresented: $importingSubtitle, allowedContentTypes: subtitleTypes,
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                video.importSubtitle(url)
            }
        }
        // Les panneaux du lecteur restent ouverts pendant les gestes et le
        // défilement; fermeture uniquement via leur bouton dédié ou une action.
        .interactiveDismissDisabled(playerPanel != nil)
        .alert(L("Sous-titres"), isPresented: Binding(
            get: { subtitleGenerationError != nil },
            set: { if !$0 { subtitleGenerationError = nil } }
        )) {
            Button(L("Fermer"), role: .cancel) { subtitleGenerationError = nil }
        } message: {
            Text(subtitleGenerationError ?? "")
        }
    }

    private var subtitleTypes: [UTType] {
        var types: [UTType] = []
        if let srt = UTType(filenameExtension: "srt") { types.append(srt) }
        if let vtt = UTType(filenameExtension: "vtt") { types.append(vtt) }
        if let ass = UTType(filenameExtension: "ass") { types.append(ass) }
        if let ssa = UTType(filenameExtension: "ssa") { types.append(ssa) }
        types.append(.plainText)
        types.append(.data)
        return types
    }

    // MARK: - Ouverture / fermeture

    private func start() {
        Orientation.allow(.allButUpsideDown)
        // Retour depuis l'Image dans l'image : même file déjà en cours, on ne relance pas.
        let sameContent = video.current != nil
            && video.items.map { $0.id } == session.items.map { $0.id }
            && video.index == session.start
        if !sameContent {
            video.open(session.items, start: session.start)
        }
        autoRotate()
        scheduleHide()
        prepareScan()
    }

    /// Garde l'image agrandie dans l'écran : on ne peut pas la pousser hors du cadre.
    private func clampPan() {
        guard zoom > 1.01 else {
            pan = .zero
            return
        }
        let size = UIScreen.main.bounds.size
        let maxX = size.width * (zoom - 1) / 2
        let maxY = size.height * (zoom - 1) / 2
        pan = CGSize(width: min(maxX, max(-maxX, pan.width)),
                     height: min(maxY, max(-maxY, pan.height)))
    }

    /// Le nom de la série de la vidéo en cours, s'il y en a une.
    private var seriesName: String? {
        guard let track = video.current else { return nil }
        return SeriesStore.shared.seriesName(forFileNamed: track.fileURL.deletingPathExtension().lastPathComponent)
    }

    /// Le générique de la vidéo : celui de l'épisode s'il a été trouvé, sinon celui de la
    /// série (quand ses épisodes n'ont pas de récapitulatif), ou celui marqué pour un film.
    private var introRange: (start: Double, end: Double)? {
        guard let track = video.current else { return nil }
        if seriesName != nil { return SeriesStore.shared.opening(for: track, series: seriesName).intro }
        guard let name = introKey else { return nil }
        return SeriesStore.shared.intro(for: name)
    }

    private var recapRange: (start: Double, end: Double)? {
        guard let track = video.current, seriesName != nil else { return nil }
        return SeriesStore.shared.opening(for: track, series: seriesName).recap
    }

    /// Le bouton à montrer maintenant, ou nil.
    /// 1. Pendant le récapitulatif : « Passer le récapitulatif » (jusqu'au début de l'intro).
    /// 2. Pendant l'intro : « Passer l'intro » (jusqu'à sa fin).
    /// 3. Intro pas (encore) trouvée : « Passer l'intro » au début, qui avance de 85 s.
    private var skipAction: (label: String, target: Double)? {
        if let step = video.recallStep {
            return (L("Passer le rappel ({n} sur {total})", ["n": "\(step + 1)", "total": "\(video.recallClips.count)"]), -1)
        }
        if video.recallOffered { return (L("Où en étais-je ? Rappel de {n} s", ["n": "\(Int(Recall.clip) * video.recallClips.count)"]), -2) }
        let now = video.currentTime
        if let recap = recapRange, now >= max(1, recap.start), now < recap.end - 1 {
            return (L("Passer le récapitulatif"), recap.end)
        }
        if let range = introRange {
            return now >= range.start && now < range.end - 1 ? (L("Passer l'intro"), range.end) : nil
        }
        guard seriesName != nil, video.duration > 600, now >= 5, now <= 150 else { return nil }
        return (L("Passer l'intro"), min(now + 85, video.duration - 5))
    }

    /// Clé du générique : la série, ou pour un film (ou toute vidéo seule) la vidéo elle-même.
    private var introKey: String? {
        if let seriesName { return seriesName }
        guard let track = video.current else { return nil }
        return "film " + track.fileURL.deletingPathExtension().lastPathComponent
    }

    /// Épisodes déjà analysés pendant cette session.
    private static var introTried: Set<String> = []

    /// Analyse automatique, en arrière-plan, à l'ouverture d'un épisode :
    /// on compare son début à celui d'épisodes voisins pour trouver SON intro (qui peut
    /// commencer plus ou moins tard à cause d'un récapitulatif), puis on regarde comment
    /// s'ouvre le premier épisode pour savoir si ce qui précède l'intro est un récapitulatif
    /// (absent du premier épisode) ou une scène d'ouverture à ne pas sauter.
    private func autoFindIntro() {
        guard let name = seriesName, let track = video.current else { return }
        let store = SeriesStore.shared
        let episodes = store.groups(from: model.videos).first { $0.episodes.contains { $0.track.path == track.path } }?.episodes ?? []
        guard episodes.count >= 2 else { return }
        let position = episodes.firstIndex { $0.track.path == track.path } ?? 0
        // Les épisodes suivants d'abord : leurs récapitulatifs ne reprennent pas celui-ci.
        let neighbours = (Array(episodes[(position + 1)...].prefix(2)) + Array(episodes[..<position].suffix(2).reversed()))
            .map(\.track.fileURL)
        let needEpisode = store.episodeIntro(path: track.path) == nil && !Self.introTried.contains(track.path)
        let first = episodes[0].track
        let needOpening = store.opening(series: name) == nil && !Self.introTried.contains("opening " + name)
        // Avant l'intro : récapitulatif (extraits de l'épisode précédent) ou scène d'ouverture ?
        let needRecap = position > 0 && store.recapEnd(path: track.path) == nil && !Self.introTried.contains("recap " + track.path)
        guard needEpisode || needOpening || needRecap else { return }
        if needRecap { Self.introTried.insert("recap " + track.path) }
        let previous = position > 0 ? episodes[position - 1].track.fileURL : nil
        let knownIntro = store.episodeIntro(path: track.path)
        if needEpisode { Self.introTried.insert(track.path) }
        if needOpening { Self.introTried.insert("opening " + name) }
        let current = track
        let second = episodes[1].track.fileURL
        let firstKnown = store.episodeIntro(path: first.path).map { ($0.start, $0.end) }
        DispatchQueue.global(qos: .utility).async {
            var currentFound: (Double, Double)?
            if needEpisode {
                for other in neighbours {
                    if let found = IntroFinder.common(between: current.fileURL, and: other) {
                        currentFound = (found.start, found.end)
                        DispatchQueue.main.async {
                            store.setEpisodeIntro(path: current.path, start: found.start, end: found.end)
                            showNotice(L("Générique repéré : « Passer l'intro » est prêt."))
                        }
                        break
                    }
                }
            }
            if needRecap, let previous, let intro = currentFound.map({ (start: $0.0, end: $0.1) }) ?? knownIntro, intro.start >= 15 {
                if let recap = RecapFinder.isRecap(episode: current.fileURL, introStart: intro.start, previous: previous) {
                    DispatchQueue.main.async {
                        store.setRecapEnd(path: current.path, end: recap ? intro.start : 0)
                    }
                }
            }
            if needOpening {
                // Premier épisode : intro tout de suite → ce qui précède l'intro ailleurs est un
                // récapitulatif. Scène avant l'intro dès le premier épisode → scène d'ouverture.
                let found = firstKnown ?? (first.path == current.path ? currentFound : nil)
                let firstIntro = found ?? IntroFinder.common(between: first.fileURL, and: second).map { ($0.start, $0.end) }
                if let firstIntro {
                    DispatchQueue.main.async {
                        store.setEpisodeIntro(path: first.path, start: firstIntro.0, end: firstIntro.1)
                        store.setOpening(series: name, firstIntro.0 >= 25 ? "cold" : "recap")
                    }
                }
            }
        }
    }

    private func prepareScan() {
        autoFindIntro()
        zoom = 1
        zoomStart = 1
        pan = .zero
        guard let url = video.current?.fileURL else { return }
        preview.prepare(url)
        scenes.load(url)
    }

    private func finish() {
        // L'Image dans l'image vient de démarrer : l'écran se referme pour laisser
        // voir le reste de l'app, mais la lecture continue dans la mini-fenêtre.
        if !video.pipActive {
            video.close()
        }
        rotationLocked = false
        Orientation.allow(.portrait)
        Orientation.rotate(to: .portrait)
    }

    private func close() {
        video.close()
        model.videoSession = nil
    }

    /// Vidéo horizontale : passe en paysage (réglable).
    private func autoRotate() {
        guard autoLandscape, !rotationLocked, let track = video.current,
              let meta = library.meta(track), meta.width != nil else { return }
        if meta.isLandscape && !Orientation.isLandscape {
            Orientation.rotate(to: .landscapeRight)
        } else if !meta.isLandscape && Orientation.isLandscape {
            Orientation.rotate(to: .portrait)
        }
    }

    private func toggleRotation() {
        rotationLocked = false
        if Orientation.isLandscape {
            Orientation.allow(.allButUpsideDown)
            Orientation.rotate(to: .portrait)
        } else {
            Orientation.allow(.allButUpsideDown)
            Orientation.rotate(to: .landscapeRight)
        }
        scheduleHide()
    }

    private func toggleRotationLock() {
        rotationLocked.toggle()
        if rotationLocked {
            Orientation.lockCurrent()
            showNotice(L("Rotation verrouillée"))
        } else {
            Orientation.allow(.allButUpsideDown)
            showNotice(L("Rotation automatique"))
        }
        scheduleHide()
    }

    // MARK: - Affichage des commandes

    private func showControls(autoHide: Bool = true) {
        withAnimation(.easeOut(duration: 0.2)) { controlsVisible = true }
        if autoHide { scheduleHide() } else { hideWork?.cancel() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        guard playerPanel == nil else { return }
        let work = DispatchWorkItem {
            if video.isPlaying && !scrubbing && playerPanel == nil {
                keysLinger = true
                withAnimation(.easeOut(duration: 0.3)) { controlsVisible = false }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { keysLinger = false }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// Écoute un extrait pour trouver la langue parlée, puis règle le choix tout seul.
    private func detectSpokenLanguage() {
        guard let track = video.current, !detectingLanguage else { return }
        detectingLanguage = true
        showNotice(L("Écoute d'un extrait pour trouver la langue…"))
        let candidates = ["fr-FR", "en-US", "es-ES", "de-DE", "pt-BR", "it-IT", "ru-RU", "ar-SA", "zh-CN"]
        AISubtitleGenerator.detectLanguage(in: track.fileURL, candidates: candidates) { found in
            detectingLanguage = false
            if let found = found {
                videoSpeechLanguage = found
                showNotice(L("Langue trouvée : {language}", ["language": speechLanguageName]))
            } else {
                showNotice(L("Langue non reconnue. Choisissez-la à la main."))
            }
        }
    }

    private func generateSubtitles() {
        guard let track = video.current else { return }
        let spoken = subtitleSpeechLanguageCode
        generatingSubtitles = true
        showControls(autoHide: false)
        showNotice(L("Analyse du son, puis transcription sur cet iPhone…"))
        AISubtitleGenerator.generate(from: track.fileURL, localeIdentifier: videoSpeechLanguage, progress: { index, count in
            if index < 0 {
                noticeText = L("Sous-titres : ajout des sons de la scène…")
                return
            }
            // Pourcentage plutôt que « 12/190 » : plus parlant sur un film de deux heures.
            let percent = Int(Double(index + 1) / Double(max(count, 1)) * 100)
            noticeText = L("Sous-titres : {percent} % du film", ["percent": "\(percent)"])
        }) { result in
            generatingSubtitles = false
            switch result {
            case .success(let url):
                // Un autre épisode a pu commencer : les sous-titres vont à la vidéo pour qui ils ont été faits.
                video.importSubtitle(url, tag: spoken + ".ia", video: track)
                guard video.current?.path == track.path else {
                    showNotice(L("Sous-titres prêts pour « {title} ».", ["title": track.title]))
                    break
                }
                showNotice(L("Sous-titres IA ajoutés à cette vidéo."))
                if #available(iOS 18.0, *), subtitleTargetLanguage != "none",
                   subtitleSpeechLanguageCode != subtitleTargetLanguage {
                    playerPanel = .translation
                }
            case .failure(let error):
                playerPanel = nil
                subtitleGenerationError = error.localizedDescription
            }
            scheduleHide()
        }
    }

    private func showNotice(_ text: String) {
        withAnimation { noticeText = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if noticeText == text {
                withAnimation { noticeText = nil }
            }
        }
    }

    // MARK: - Gestes

    private func handleTap(at location: CGPoint, width: CGFloat) {
        if touchLocked {
            showControls()
            return
        }
        let now = Date()
        let forward = location.x > width / 2
        if let last = lastTap, last.forward == forward,
           now.timeIntervalSince(last.time) < 0.3 || now < seekingUntil {
            let firstSeek = now >= seekingUntil
            video.skip(by: forward ? 10 : -10)
            flashSeek(forward)
            // Les commandes reviennent comme avant le premier toucher.
            if firstSeek {
                if last.visibleBefore { showControls() } else { withAnimation(.easeOut(duration: 0.2)) { controlsVisible = false } }
            }
            seekingUntil = now.addingTimeInterval(0.65)
            lastTap = (now, forward, last.visibleBefore)
            return
        }
        lastTap = (now, forward, controlsVisible)
        if controlsVisible {
            withAnimation(.easeOut(duration: 0.2)) { controlsVisible = false }
        } else {
            showControls()
        }
    }

    private func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            // Un toucher agit tout de suite (plus d'attente pour savoir si un 2e suit) ;
            // deux touchers rapprochés du même côté : ±10 s, et chaque toucher suivant ajoute 10 s.
            .onTapGesture { location in
                handleTap(at: location, width: size.width)
            }
            // Appui long : vitesse ×2 tant que le doigt reste posé (comme YouTube).
            .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 12, perform: {
                guard !touchLocked, video.isPlaying else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                video.setBoost(true)
            }, onPressingChanged: { pressing in
                if !pressing { video.setBoost(false) }
            })
            .gesture(
                DragGesture(minimumDistance: 14)
                    .onChanged { value in
                        guard !touchLocked else { return }
                        // Image agrandie : le glissement la déplace au lieu de changer le son ou l'avance.
                        if zoom > 1.01 {
                            if dragKind != 4 {
                                dragKind = 4
                                panStart = pan
                            }
                            pan = CGSize(width: panStart.width + value.translation.width,
                                         height: panStart.height + value.translation.height)
                            return
                        }
                        if dragKind == 0 {
                            let vertical = abs(value.translation.height) > abs(value.translation.width)
                            guard vertical else {
                                // Glisser à l'horizontale : avancer ou reculer dans la vidéo.
                                dragKind = 3
                                scrubStart = video.currentTime
                                showControls(autoHide: false)
                                return
                            }
                            if value.startLocation.x < size.width / 2 {
                                dragKind = 1
                                dragStart = DeviceControls.brightness
                            } else {
                                dragKind = 2
                                dragStart = CGFloat(DeviceControls.volume)
                            }
                        }
                        if dragKind == 3 {
                            let span = min(max(video.duration, 1), 180)
                            let offset = Double(value.translation.width / max(size.width, 1)) * span
                            let target = min(max(0, scrubStart + offset), max(video.duration, 0))
                            scrubPreview = target
                            preview.request(target)
                            return
                        }
                        let delta = -value.translation.height / max(220, size.height * 0.6)
                        let level = min(1, max(0, dragStart + delta))
                        if dragKind == 1 {
                            DeviceControls.brightness = level
                            hud = ("sun.max.fill", Double(level), true)
                        } else if dragKind == 2 {
                            DeviceControls.volume = Float(level)
                            hud = (level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", Double(level), false)
                        }
                    }
                    .onEnded { _ in
                        if dragKind == 4 {
                            clampPan()
                            dragKind = 0
                            return
                        }
                        if dragKind == 2 { DeviceControls.endVolumeGesture() }
                        if dragKind == 3, let target = scrubPreview {
                            video.seek(to: target)
                            preview.clear()
                            scheduleHide()
                        }
                        scrubPreview = nil
                        dragKind = 0
                        withAnimation(.easeOut(duration: 0.4).delay(0.4)) { hud = nil }
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { scale in
                        guard !touchLocked else { return }
                        // Écarter les doigts agrandit l'image ; les rapprocher sous 1 revient au normal.
                        let wanted = min(4, max(1, zoomStart * scale))
                        if zoom == 1 && zoomStart == 1 && scale < 0.87 && video.fill {
                            if !pinchHandled {
                                pinchHandled = true
                                withAnimation { video.fill = false }
                                showNotice(L("Image entière"))
                            }
                            return
                        }
                        zoom = wanted
                        if wanted <= 1.01 { pan = .zero }
                    }
                    .onEnded { _ in
                        pinchHandled = false
                        zoomStart = zoom
                        if zoom <= 1.01 {
                            zoom = 1
                            zoomStart = 1
                            pan = .zero
                        } else {
                            showNotice(L("Agrandissement ×{value}", ["value": String(format: "%.1f", Double(zoom))]))
                        }
                        clampPan()
                    }
            )
    }

    private func flashSeek(_ forward: Bool) {
        let amount = (seekFlash?.forward == forward ? (seekFlash?.amount ?? 0) : 0) + 10
        withAnimation(.easeOut(duration: 0.15)) { seekFlash = (forward, amount) }
        seekFlashWork?.cancel()
        let work = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.3)) { seekFlash = nil }
        }
        seekFlashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func seekBubble(_ forward: Bool, _ amount: Int) -> some View {
        VStack(spacing: 6) {
            Image(systemName: forward ? "goforward" : "gobackward")
                .font(.ui(size: 30, weight: .semibold))
            Text(forward ? "+\(amount) s" : "−\(amount) s")
                .font(.ui(size: 14, weight: .bold))
        }
        .foregroundColor(.white)
        .frame(width: 110, height: 110)
        .background(Circle().fill(Color.white.opacity(0.18)))
    }

    /// Barre verticale : luminosité à gauche, volume à droite.
    private func hudView(_ icon: String, _ value: Double) -> some View {
        VStack(spacing: 10) {
            Text("\(Int(value * 100))")
                .font(.system(size: 13, weight: .bold).monospacedDigit())
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(Color.white)
                    .frame(height: max(6, 150 * CGFloat(value)))
            }
            .frame(width: 8, height: 150)
            Image(systemName: icon)
                .font(.ui(size: 17, weight: .semibold))
        }
        .foregroundColor(.white)
        .padding(.vertical, 14)
        .frame(width: 52)
        .background(Capsule().fill(Color.black.opacity(0.6)))
    }

    /// Petits traits sur la barre : le début de chaque chapitre.
    private var chapterMarks: some View {
        GeometryReader { proxy in
            let total = max(video.duration, 1)
            ZStack(alignment: .leading) {
                ForEach(scenes.chapters.dropFirst()) { chapter in
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 2, height: 10)
                        .offset(x: proxy.size.width * CGFloat(min(1, chapter.start / total)))
                }
            }
            .frame(height: proxy.size.height, alignment: .center)
        }
        .allowsHitTesting(false)
    }

    /// Les chapitres trouvés dans la vidéo, pour sauter d'une scène à l'autre.
    private var chaptersPage: some View {
        let url = video.current?.fileURL
        return NavigationStack {
            List {
                Section {
                    if scenes.scanning {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: scenes.progress)
                            HStack {
                                Text(L("Repérage des scènes… {percent} %", ["percent": "\(Int(scenes.progress * 100))"]))
                                    .font(.ui(.footnote)).foregroundStyle(.secondary)
                                Spacer()
                                Button(L("Arrêter")) { scenes.cancel() }
                                    .font(.ui(.footnote).weight(.semibold))
                            }
                        }
                    } else if scenes.chapters.isEmpty {
                        Button {
                            if let url = url { scenes.scan(url, duration: video.duration) }
                        } label: {
                            Label(L("Trouver les chapitres"), systemImage: "wand.and.stars")
                        }
                        .disabled(url == nil || video.duration <= 60)
                    } else {
                        Button {
                            if let url = url {
                                scenes.forget(url)
                                scenes.scan(url, duration: video.duration)
                            }
                        } label: {
                            Label(L("Refaire la recherche"), systemImage: "arrow.clockwise")
                        }
                    }
                }
                if !scenes.chapters.isEmpty {
                    Section(L("Chapitres")) {
                        ForEach(Array(scenes.chapters.enumerated()), id: \.element.id) { offset, chapter in
                            Button {
                                video.seek(to: chapter.start)
                                playerPanel = nil
                            } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(L("Scène {n}", ["n": "\(offset + 1)"]))
                                            .fontWeight(.semibold)
                                        // Première réplique de la scène : un titre qui dit
                                        // vraiment de quoi il s'agit, au lieu d'un numéro.
                                        if let line = firstLine(after: chapter.start) {
                                            Text(line)
                                                .font(.ui(size: 13))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    Text(Fmt.clock(chapter.start))
                                        .font(.system(size: 14).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Chapitres"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    /// La première réplique prononcée après cet instant, pour nommer un chapitre.
    private func firstLine(after time: Double) -> String? {
        guard let cue = video.currentCues.first(where: { $0.start >= time - 0.5 && $0.start < time + 45 }) else { return nil }
        let text = cue.text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-– "))
        return text.isEmpty ? nil : text
    }

    /// Marque-pages : poser un repère et y revenir.
    private var marksPage: some View {
        let path = video.current?.path ?? ""
        let list = marks.marks(for: path)
        return NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(L("Nom du repère (facultatif)"), text: $newMarkName)
                        Button {
                            let name = newMarkName.trimmingCharacters(in: .whitespaces)
                            marks.add(VideoMark(time: video.currentTime,
                                                name: name.isEmpty ? Fmt.clock(video.currentTime) : name),
                                      for: path)
                            newMarkName = ""
                        } label: {
                            Label(L("Poser"), systemImage: "bookmark.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(path.isEmpty)
                    }
                }
                if list.isEmpty {
                    Text(L("Aucun repère dans cette vidéo."))
                        .font(.ui(.footnote))
                        .foregroundStyle(.secondary)
                } else {
                    Section(L("Repères")) {
                        ForEach(list) { mark in
                            Button {
                                video.seek(to: mark.time)
                                playerPanel = nil
                            } label: {
                                HStack {
                                    Image(systemName: "bookmark.fill").foregroundStyle(Color.brand)
                                    Text(mark.name).lineLimit(1)
                                    Spacer()
                                    Text(Fmt.clock(mark.time))
                                        .font(.system(size: 14).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    marks.remove(mark, for: path)
                                } label: { Label(L("Supprimer"), systemImage: "trash") }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Marque-pages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    /// Chercher une phrase dans les sous-titres et sauter à l'endroit où elle est dite.
    private var searchPage: some View {
        let needle = searchText.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let found = needle.count < 2 ? [] : video.currentCues.filter { cue in
            cue.text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(needle)
        }
        return NavigationStack {
            List {
                Section {
                    TextField(L("Une phrase ou quelques mots…"), text: $searchText)
                        .autocorrectionDisabled(true)
                }
                if !found.isEmpty {
                    Section(L("{count} passage(s) trouvé(s)", ["count": "\(found.count)"])) {
                        ForEach(Array(found.prefix(100).enumerated()), id: \.offset) { _, cue in
                            Button {
                                video.seek(to: max(0, cue.start - 0.3))
                                playerPanel = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(cue.text)
                                        .font(.ui(size: 14))
                                        .lineLimit(3)
                                    Text(Fmt.clock(cue.start))
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Color.brand)
                                }
                            }
                        }
                    }
                } else if needle.count >= 2 && !video.currentCues.isEmpty {
                    Text(L("Rien trouvé."))
                        .font(.ui(.footnote))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(L("Chercher une phrase"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    private func scrubBubble(_ target: Double) -> some View {
        let delta = target - scrubStart
        return VStack(spacing: 4) {
            if let image = preview.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 190, maxHeight: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))
                    .padding(.bottom, 2)
            }
            Text(Fmt.clock(target))
                .font(.system(size: 30, weight: .bold).monospacedDigit())
            Text((delta >= 0 ? "+" : "−") + Fmt.clock(abs(delta)))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundColor(.white.opacity(0.75))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.65)))
    }

    // MARK: - Épisode suivant

    private var showNextCard: Bool {
        !touchLocked && video.nextCountdown != nil
    }

    private func nextEpisodeCard(landscape: Bool) -> some View {
        let remaining = video.nextCountdown ?? 0
        let next = video.items.indices.contains(video.index + 1) ? video.items[video.index + 1] : nil
        return VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Épisode suivant dans {n} s", ["n": "\(remaining)"]))
                        .font(.ui(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.75))
                        .contentTransition(.numericText())
                        .animation(.easeInOut(duration: 0.25), value: remaining)
                    if let next = next {
                        Text(next.title)
                            .font(.ui(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                    }
                    HStack(spacing: 10) {
                        Button {
                            video.next()
                        } label: {
                            Label(L("Lire"), systemImage: "play.fill")
                                .font(.ui(size: 14, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.white))
                        }
                        Button {
                            video.cancelAutoNext = true
                        } label: {
                            Text(L("Annuler"))
                                .font(.ui(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(Color.white.opacity(0.18)))
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: 300, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.75)))
            }
            .padding(.horizontal, landscape ? 60 : 16)
            .padding(.bottom, landscape ? 90 : 140)
        }
        .transition(.opacity)
    }

    // MARK: - Sous-titres

    private var subtitleFont: CGFloat { CGFloat(min(max(subtitlePoints, 10), 36)) }

    /// Couleur de la deuxième langue : jaune doux, pour la distinguer d'un coup d'œil.
    private static let secondLanguageColor = Color(red: 1.0, green: 0.86, blue: 0.45)

    private func subtitleBlock(landscape: Bool) -> some View {
        // La taille choisie est respectée (dès 10) ; un peu plus grand en paysage.
        let main = landscape ? subtitleFont + 3 : subtitleFont
        return VStack(spacing: 5) {
            if let text = video.subtitleText {
                subtitleLine(text, size: main, weight: .semibold, color: SubtitleColors.color(subtitleColor), italic: false, word: video.spokenWord)
                    // Toucher la réplique : la revoir, la copier ou la traduire.
                    .onTapGesture { cueActionsFor = text }
                    .id(text)
                    .transition(.opacity)
            }
            if let other = video.secondSubtitleText {
                subtitleLine(other, size: max(10, main * 0.86), weight: .medium,
                             color: ["yellow", "orange"].contains(subtitleColor) ? .white : Self.secondLanguageColor, italic: true)
                    .onTapGesture { cueActionsFor = other }
                    .id("2:" + other)
                    .transition(.opacity)
            }
        }
        // Fondu doux d'une réplique à l'autre, comme au cinéma (au lieu d'un changement sec).
        .animation(.easeInOut(duration: 0.18), value: video.subtitleText)
        .animation(.easeInOut(duration: 0.18), value: video.secondSubtitleText)
        // En paysage, des lignes moins longues se lisent d'un coup d'œil.
        .frame(maxWidth: landscape ? 760 : .infinity)
        .padding(.horizontal, landscape ? 60 : 16)
    }

    private func subtitleLine(_ text: String, size: CGFloat, weight: Font.Weight, color: Color, italic: Bool, word: Range<Int>? = nil) -> some View {
        // Style choisi dans « Style des sous-titres » ; la deuxième langue garde sa couleur.
        SubtitleText(text: text, size: size, italic: italic, colorOverride: italic ? color : nil,
                     boost: video.brightBehindSubtitles, word: word)
    }

    /// Bas de l'image dans l'écran (mode « Ajuster »), ou nil si on ne le connaît pas.
    private func pictureBottom(in size: CGSize) -> CGFloat? {
        guard video.videoAspect > 0, !video.fill, zoom <= 1.01, size.width > 0 else { return nil }
        let height = min(size.height, size.width / video.videoAspect)
        return (size.height + height) / 2
    }

    /// Marge sous les sous-titres : commandes visibles ou non, marge choisie, position « plus haut ».
    private func subtitleBottomPadding(landscape: Bool) -> CGFloat {
        let withControls: CGFloat = landscape ? 96 : 150
        let without: CGFloat = landscape ? 26 : 60
        var value: CGFloat = (controlsVisible && !touchLocked) ? withControls : without
        value += CGFloat(subtitleMargin)
        if subtitlePosition == "raised" {
            let raise: CGFloat = landscape ? 40 : 90
            value += raise
        }
        return value
    }

    @ViewBuilder
    private func subtitleLayer(landscape: Bool, size: CGSize) -> some View {
        let hasText = video.subtitleText != nil || video.secondSubtitleText != nil
        // Portrait avec une bande noire sous l'image : les sous-titres se posent juste sous
        // l'image, à une place fixe, au lieu de flotter tout en bas de l'écran.
        if subtitlePosition == "top" {
            VStack(spacing: 0) {
                if hasText { subtitleBlock(landscape: landscape) }
                Spacer(minLength: 0)
            }
            .padding(.top, CGFloat(landscape ? 24 : 90) + CGFloat(subtitleMargin))
            .allowsHitTesting(!touchLocked)
        } else if !landscape, subtitlePosition == "bottom", let bottom = pictureBottom(in: size), size.height - bottom > 110 {
            VStack(spacing: 0) {
                if hasText { subtitleBlock(landscape: false) }
                Spacer(minLength: 0)
            }
            .padding(.top, bottom + 10)
            .allowsHitTesting(!touchLocked)
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if hasText { subtitleBlock(landscape: landscape) }
            }
            .padding(.bottom, subtitleBottomPadding(landscape: landscape))
            .animation(.easeOut(duration: 0.2), value: controlsVisible)
            .allowsHitTesting(!touchLocked)
        }
    }

    // MARK: - Commandes

    private var lockedOverlay: some View {
        VStack {
            Spacer()
            if controlsVisible {
                Button {
                    touchLocked = false
                    showControls()
                } label: {
                    Label(L("Déverrouiller l'écran"), systemImage: "lock.open.fill")
                        .font(.ui(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
                .padding(.bottom, 50)
            }
        }
    }

    private func controls(landscape: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
                Spacer()
                LinearGradient(colors: [.clear, Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 200)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                centerButtons(landscape: landscape)
                Spacer()
                bottomBar
            }
            .padding(.horizontal, landscape ? 24 : 12)
            .padding(.vertical, landscape ? 8 : 4)
        }
    }

    private var systemPlayer: Bool { playerChoice == "system" }

    /// Lecteur système : fermer, revenir au lecteur de Cinevo, sous-titres. Tout le reste est dans les commandes d'iOS.
    private var systemBar: some View {
        VStack {
            HStack(spacing: 4) {
                systemKey("xmark", L("Fermer"), action: close)
                systemKey("captions.bubble", L("Sous-titres")) { playerPanel = .subtitles }
                systemKey("tv", L("Regarder sur la TV")) { playerPanel = .cast }
                systemKey("play.rectangle.on.rectangle", L("Revenir au lecteur Cinevo")) { playerChoice = "cinevo" }
            }
            .foregroundColor(.white)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .padding(.top, 54)
            Spacer()
        }
    }

    private func systemKey(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.ui(size: 16, weight: .semibold)).frame(width: 46, height: 40).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    /// Pendant la diffusion, l'image est sur la TV : ici, on rappelle où elle est et on ouvre la télécommande.
    private var castCover: some View {
        ZStack {
            Color.black.opacity(0.88).ignoresSafeArea()
            Button { playerPanel = .cast } label: {
                VStack(spacing: 12) {
                    Image(systemName: "tv").font(.ui(size: 46))
                    Text(cast.casting ? L("Sur {name}", ["name": cast.state.name]) : L("Connexion à {name}…", ["name": cast.state.name])).font(.ui(.headline))
                    Text(L("Toucher pour la télécommande")).font(.ui(.footnote)).opacity(0.7)
                }
                .foregroundColor(.white).padding(30).contentShape(Rectangle())
            }
            .padding(.top, 120)
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.ui(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(video.current.map { library.title($0) } ?? "")
                    .font(.ui(size: 15, weight: .semibold))
                    .lineLimit(1)
                if video.items.count > 1 {
                    Text(L("{index} sur {count}", ["index": "\(video.index + 1)", "count": "\(video.items.count)"]))
                        .font(.ui(size: 12))
                        .opacity(0.7)
                }
            }
            Spacer(minLength: 4)
            AirPlayButton(tint: .white, video: true)
                .frame(width: 36, height: 40)
            if video.pipPossible {
                Button {
                    video.togglePictureInPicture()
                } label: {
                    Image(systemName: video.pipActive ? "pip.exit" : "pip.enter")
                        .font(.ui(size: 18, weight: .semibold))
                        .frame(width: 38, height: 40)
                }
            }
            if video.items.count > 1 {
                Button {
                    hideWork?.cancel()
                    playerPanel = .episodes
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.ui(size: 18, weight: .semibold))
                        .frame(width: 42, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Épisodes"))
            }
            if cast.active || verticalSizeClass == .compact || video.items.count < 2 {
                Button {
                    hideWork?.cancel()
                    playerPanel = .cast
                } label: {
                    Image(systemName: "tv").font(.ui(size: 17, weight: .semibold)).frame(width: 36, height: 40)
                        .foregroundColor(cast.active ? .brand : .white)
                }
                .accessibilityLabel(L("Regarder sur la TV"))
            }
            if verticalSizeClass == .compact { quickButtons }
            aiMenu
            subtitleMenu
            moreMenu
        }
        .foregroundColor(.white)
    }

    /// Paysage : les réglages les plus utilisés en boutons directs, au lieu de tout ranger
    /// dans le menu ⋯ (qui garde la liste complète).
    @ViewBuilder
    private var quickButtons: some View {
        quickButton("speedometer", L("Vitesse de lecture"), active: video.rate != 1) {
            playerPanel = .speed
        }
        Menu {
            Button(L("Désactivée")) { video.setSleep(minutes: 0) }
            Button(L("Fin de la vidéo")) {
                video.setSleep(minutes: -1)
                showNotice(L("Arrêt à la fin de la vidéo"))
            }
            ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                Button(L("{n} min", ["n": "\(minutes)"])) {
                    video.setSleep(minutes: minutes)
                    showNotice(L("Arrêt dans {n} min", ["n": "\(minutes)"]))
                }
            }
        } label: {
            Image(systemName: "moon.zzz")
                .font(.ui(size: 18, weight: .semibold))
                .frame(width: 40, height: 48)
                .contentShape(Rectangle())
        }
        .simultaneousGesture(TapGesture().onEnded { hideWork?.cancel() })
        .accessibilityLabel(L("Minuterie"))
        quickButton("list.bullet.indent", L("Chapitres")) { playerPanel = .chapters }
        quickButton("text.magnifyingglass", L("Chercher une phrase…")) { playerPanel = .search }
        quickButton("camera", L("Enregistrer l'image affichée")) {
            guard let url = video.current?.fileURL else { return }
            FrameCapture.save(url: url, at: video.currentTime) { ok, message in
                noticeText = ok ? L("Image enregistrée dans Photos.") : (message ?? L("Image impossible à enregistrer."))
            }
        }
        if video.current != nil {
            quickButton("scissors", L("Couper un extrait…")) {
                video.pause()
                playerPanel = .clip
            }
        }
    }

    private func quickButton(_ icon: String, _ label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            hideWork?.cancel()
            action()
        } label: {
            Image(systemName: icon)
                .font(.ui(size: 18, weight: .semibold))
                .foregroundColor(active ? .brand : .white)
                .frame(width: 40, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Doublage : écouter la vidéo en français (transcription, traduction puis voix de synthèse).
    private var aiMenu: some View {
        Button {
            hideWork?.cancel()
            playerPanel = .dubbing
            controlsVisible = true
        } label: {
            Image(systemName: generatingSubtitles ? "hourglass" : (video.dubber.isActive ? "person.wave.2.fill" : "person.wave.2"))
                .font(.ui(size: 18, weight: .semibold))
                .foregroundColor(video.dubber.isActive ? Color.brand : .white)
                .frame(width: 42, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Doublage"))
    }

    private var subtitleMenu: some View {
        Button {
            hideWork?.cancel()
            playerPanel = .subtitles
            controlsVisible = true
        } label: {
            Image(systemName: video.hasSubtitles ? "captions.bubble.fill" : "captions.bubble")
                .font(.ui(size: 18, weight: .semibold))
                .frame(width: 42, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Sous-titres"))
    }

    private var currentSubtitleName: String {
        if let url = video.selectedExternal { return SubtitleParser.displayName(url) }
        if let option = video.selectedEmbedded { return VideoPlayerModel.optionName(option) }
        return L("Désactivés")
    }

    private func checkRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
            }
            .contentShape(Rectangle())
            .frame(minHeight: 36)
        }
        .buttonStyle(.plain)
    }

    private var subtitleOptionsSheet: some View {
        NavigationStack {
            Form {
                Section(L("Sous-titres")) {
                    checkRow(L("Désactivés"), selected: video.selectedExternal == nil && video.selectedEmbedded == nil) {
                        video.subtitlesOff()
                    }
                    if video.externalSubtitles.isEmpty && video.embeddedSubtitles.isEmpty {
                        Text(L("Aucun sous-titre détecté dans cette vidéo."))
                            .font(.ui(.footnote))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(video.externalSubtitles, id: \.self) { url in
                        checkRow(SubtitleParser.displayName(url), selected: video.selectedExternal == url) {
                            video.selectExternal(url)
                        }
                    }
                    ForEach(video.embeddedSubtitles, id: \.self) { option in
                        checkRow(VideoPlayerModel.optionName(option), selected: video.selectedEmbedded == option) {
                            video.selectEmbedded(option)
                        }
                    }
                    Button {
                        playerPanel = nil
                        importingSubtitle = true
                    } label: { Label(L("Charger un fichier de sous-titres…"), systemImage: "doc.badge.plus") }
                }
                Section {
                    Toggle(L("Afficher automatiquement"), isOn: $autoSubtitles)
                }
                Section {
                    Button {
                        playerPanel = .ai
                    } label: { Label(L("Générer des sous-titres avec l'IA…"), systemImage: "sparkles") }
                    NavigationLink {
                        SubtitleLibraryView { url in
                            video.importSubtitle(url)
                        }
                    } label: { Label(L("Mes sous-titres"), systemImage: "folder") }
                }
                if video.externalSubtitles.count > 1 {
                    Section {
                        checkRow(L("Aucune"), selected: video.secondSubtitle == nil) {
                            video.selectSecondSubtitle(nil)
                        }
                        ForEach(video.externalSubtitles.filter { $0 != video.selectedExternal }, id: \.self) { url in
                            checkRow(SubtitleParser.displayName(url), selected: video.secondSubtitle == url) {
                                video.selectSecondSubtitle(url)
                            }
                        }
                    } header: {
                        Text(L("Deuxième langue (sous-titres bilingues)"))
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(L("Assombrir l'image"), systemImage: "moon.fill")
                            Spacer()
                            Text(nightLevel < 0.02 ? L("Désactivé") : L("{percent} %", ["percent": "\(Int(nightLevel * 100))"]))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $nightLevel, in: 0...0.8, step: 0.05)
                    }
                } header: {
                    Text(L("Mode nuit"))
                }
                SubtitleLookSettings()
                Section {
                    WordFollowToggle()
                } footer: {
                    Text(L("Le mot en cours s'illumine pendant la réplique. Pour les fichiers de sous-titres, le rythme est estimé d'après le texte."))
                }
                Section {
                    PauseAfterCueToggle()
                } footer: {
                    Text(L("Pour apprendre une langue : la vidéo s'arrête à la fin de chaque réplique, le temps de lire ou de répéter."))
                }
                Section(L("Synchronisation")) {
                    if video.selectedExternal != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L("Décalage : {value} s", ["value": delayText(video.subtitleDelay)]))
                                Spacer()
                                Button("−0,5") { video.subtitleDelay -= 0.5 }
                                    .buttonStyle(.bordered).controlSize(.small)
                                Button("0") { video.subtitleDelay = 0 }
                                    .buttonStyle(.bordered).controlSize(.small)
                                Button("+0,5") { video.subtitleDelay += 0.5 }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            Slider(value: $video.subtitleDelay, in: -10...10, step: 0.1)
                            Text(L("Négatif : les sous-titres passent plus tôt. Positif : plus tard. Le réglage est gardé pour cette vidéo."))
                                .font(.ui(.caption2))
                                .foregroundStyle(.secondary)
                            Button {
                                video.autoSyncSubtitles()
                            } label: {
                                HStack {
                                    if video.syncingSubtitles { ProgressView().controlSize(.small) }
                                    Label(video.syncingSubtitles ? L("Écoute de la voix…") : L("Synchroniser automatiquement"),
                                          systemImage: "waveform.badge.magnifyingglass")
                                }
                            }
                            .disabled(video.syncingSubtitles)
                            .padding(.top, 4)
                            if let message = video.syncMessage {
                                Text(message).font(.ui(.caption)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle(L("Sous-titres"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    /// Sous-titres IA : transcrire la voix, puis (au choix) traduire, comme sur une plateforme de streaming.
    private var aiPanel: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Langue parlée dans la vidéo"), selection: $videoSpeechLanguage) {
                        Text("Français").tag("fr-FR")
                        Text("English").tag("en-US")
                        Text("Русский").tag("ru-RU")
                        Text("Español").tag("es-ES")
                        Text("Deutsch").tag("de-DE")
                        Text("Português").tag("pt-BR")
                        Text("Italiano").tag("it-IT")
                        Text("العربية").tag("ar-SA")
                        Text("中文").tag("zh-CN")
                    }
                    Button { detectSpokenLanguage() } label: {
                        Label(detectingLanguage ? L("Écoute d'un extrait…") : L("Détecter la langue parlée"),
                              systemImage: "waveform.badge.magnifyingglass")
                    }
                    .disabled(detectingLanguage || generatingSubtitles)
                    Toggle(isOn: $subtitlesOnline) {
                        Label(L("Transcription plus précise (Internet)"), systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .disabled(generatingSubtitles)
                    // Whisper : la meilleure précision (clé OpenAI des voix IA du doublage).
                    Toggle(isOn: $subtitleWhisper) {
                        Label(L("Transcription studio (Whisper)"), systemImage: "sparkles")
                    }
                    .disabled(generatingSubtitles || !hasOpenAIKey)
                    Toggle(isOn: $subtitleReview) {
                        Label(L("Relecture IA (orthographe, mots mal entendus)"), systemImage: "text.badge.checkmark")
                    }
                    .disabled(generatingSubtitles || !hasOpenAIKey)
                    // Clé OpenAI directement ici (la même que pour les voix IA du doublage).
                    if !hasOpenAIKey {
                        SecureField(L("Clé OpenAI (sk-…)"), text: $openAIKeyText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(L("Enregistrer la clé")) {
                            CloudVoice.apiKey = openAIKeyText
                            openAIKeyText = ""
                            hasOpenAIKey = CloudVoice.apiKey != nil
                            if hasOpenAIKey { subtitleWhisper = true; subtitleReview = true }
                        }
                        .disabled(openAIKeyText.trimmingCharacters(in: .whitespaces).count < 20)
                        Link(L("Créer une clé sur platform.openai.com"),
                             destination: URL(string: "https://platform.openai.com/api-keys")!)
                    }
                    Toggle(isOn: $subtitleSounds) {
                        Label(L("Décrire les sons (acclamations, rires, musique…)"), systemImage: "waveform.badge.plus")
                    }
                    .disabled(generatingSubtitles)
                    if generatingSubtitles {
                        Button(role: .destructive) {
                            AISubtitleGenerator.stop()
                            showNotice(L("Arrêt demandé : les sous-titres déjà transcrits seront gardés."))
                        } label: {
                            Label(L("Arrêter et garder ce qui est fait"), systemImage: "stop.circle")
                        }
                    }
                    Button { generateSubtitles() } label: {
                        Label(generatingSubtitles ? L("Génération des sous-titres…") : L("Générer les sous-titres"), systemImage: "waveform.and.mic")
                    }
                    .disabled(generatingSubtitles)
                    if generatingSubtitles {
                        ProgressView(L("Transcription audio en cours sur l’iPhone…"))
                            .font(.ui(.footnote))
                    }
                } header: {
                    Text(L("1. Transcrire la voix"))
                }
                Section {
                    Picker(L("Traduire en"), selection: $subtitleTargetLanguage) {
                        Text(L("Ne pas traduire")).tag("none")
                        Text("Français").tag("fr")
                        Text("English").tag("en")
                        Text("Español").tag("es")
                        Text("Русский").tag("ru")
                        Text("Deutsch").tag("de")
                        Text("Português").tag("pt")
                        Text("العربية").tag("ar")
                    }
                    if #available(iOS 18.0, *) {
                        if subtitleTargetLanguage != "none" {
                            if video.selectedExternal != nil {
                                Button {
                                    playerPanel = .translation
                                } label: {
                                    Label(L("Traduire les sous-titres affichés en {language}", ["language": subtitleTargetName]), systemImage: "translate")
                                }
                            } else {
                                Text(L("Après la transcription, Cinevo propose la traduction en {language} si la langue parlée est différente.", ["language": subtitleTargetName]))
                                    .font(.ui(.footnote)).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text(L("La traduction locale des sous-titres nécessite iOS 18 ou une version ultérieure."))
                            .font(.ui(.footnote)).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("2. Traduire (facultatif)"))
                }
                Section {
                    Button {
                        playerPanel = .subtitles
                    } label: { Label(L("Retour aux sous-titres"), systemImage: "captions.bubble") }
                }
            }
            .navigationTitle(L("Sous-titres IA"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    private func speedList(closeOnPick: Bool) -> some View {
        List {
            Section(L("Vitesse de lecture")) {
                ForEach([0.5, 1, 1.5, 2, 2.5], id: \.self) { value in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        video.setRate(Float(value))
                        if closeOnPick { playerPanel = nil }
                        showControls()
                    } label: {
                        HStack {
                            Text(value == 1 ? L("Normale (1×)") : speedText(Float(value)))
                            Spacer()
                            if video.rate == Float(value) { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                        }
                        .contentShape(Rectangle())
                        .frame(minHeight: 42)
                    }
                    .buttonStyle(.plain)
                }
            }
            Section(L("Réglage précis")) {
                HStack {
                    Text("0,25×").font(.ui(.caption)).foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { Double(video.rate) },
                        set: { video.setRate(Float($0)) }
                    ), in: 0.25...2.5, step: 0.05)
                    .tint(.brand)
                    .accessibilityLabel(L("Vitesse de lecture"))
                    Text("2,5×").font(.ui(.caption)).foregroundStyle(.secondary)
                }
                HStack {
                    Text(L("Vitesse actuelle"))
                    Spacer()
                    Text(speedText(video.rate)).fontWeight(.semibold).foregroundStyle(Color.brand)
                }
                ForEach([0.25, 0.75, 1.25, 1.75], id: \.self) { value in
                    Button {
                        video.setRate(Float(value))
                        if closeOnPick { playerPanel = nil }
                        showControls()
                    } label: {
                        HStack {
                            Text(speedText(Float(value)))
                            Spacer()
                            if video.rate == Float(value) { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                        }
                        .contentShape(Rectangle())
                        .frame(minHeight: 42)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(L("Vitesse"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var speedOptionsPanel: some View {
        NavigationStack {
            speedList(closeOnPick: true)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
        }
    }

    private var episodeListPanel: some View {
        EpisodeListPanel(onPick: { index in
            video.playEpisode(at: index)
            playerPanel = nil
            showControls()
        }, onClose: { playerPanel = nil })
        .environmentObject(video)
        .environmentObject(model)
    }

    // MARK: - Options du lecteur (menu principal et sous-menus)

    private func optionRow(_ title: String, _ icon: String, _ color: Color, value: String? = nil,
                           chevron: Bool = false) -> some View {
        HStack {
            SettingsLabel(title: title, icon: icon, color: color)
            Spacer(minLength: 8)
            if let value = value, !value.isEmpty {
                Text(value).foregroundStyle(.secondary).lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.ui(.footnote).weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private var sleepValue: String {
        if video.sleepAtEnd { return L("Fin de la vidéo") }
        if let end = video.sleepEnd {
            return L("{n} min", ["n": "\(max(1, Int(ceil(end.timeIntervalSinceNow / 60))))"])
        }
        return L("Désactivée")
    }

    private func sleepSelected(_ minutes: Int) -> Bool {
        if video.sleepAtEnd { return minutes == -1 }
        if video.sleepEnd == nil { return minutes == 0 }
        return minutes == sleepChoice
    }

    private func sleepTitle(_ minutes: Int) -> String {
        switch minutes {
        case 0: return L("Désactivée")
        case -1: return L("Fin de la vidéo")
        default: return L("Arrêt dans {n} min", ["n": "\(minutes)"])
        }
    }

    private var sleepPage: some View {
        List {
            Section {
                ForEach([0, 15, 30, 45, 60, 90, -1], id: \.self) { minutes in
                    checkRow(sleepTitle(minutes), selected: sleepSelected(minutes)) {
                        sleepChoice = minutes
                        video.setSleep(minutes: minutes)
                    }
                }
            }
        }
        .navigationTitle(L("Minuterie"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var audioPage: some View {
        List {
            Section {
                ForEach(video.audioOptions, id: \.self) { option in
                    checkRow(VideoPlayerModel.optionName(option), selected: video.selectedAudio == option) {
                        video.selectAudio(option)
                    }
                }
            }
        }
        .navigationTitle(L("Piste audio"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var imagePage: some View {
        List {
            Section {
                Toggle(L("Remplir l'écran"), isOn: Binding(
                    get: { video.fill },
                    set: { value in withAnimation { video.fill = value } }
                ))
                Toggle(L("Verrouiller la rotation"), isOn: Binding(
                    get: { rotationLocked },
                    set: { _ in toggleRotationLock() }
                ))
            }
            Section {
                Button {
                    video.snapshot { image in
                        if let image = image {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                            showNotice(L("Capture enregistrée dans Photos"))
                        }
                    }
                } label: { Label(L("Capture d'écran"), systemImage: "camera") }
            }
        }
        .navigationTitle(L("Image"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var playbackPage: some View {
        List {
            Section {
                Toggle(L("Répéter cette vidéo"), isOn: $video.repeatOne)
                Toggle(L("Vidéo suivante automatique"), isOn: $autoNextVideo)
            }
            Section {
                Toggle(L("Voix claire"), isOn: $clearVoice)
                    .onChange(of: clearVoice) { _ in VoiceTap.apply(to: video.player.currentItem) }
            } footer: {
                Text(L("Dialogues renforcés, sons forts adoucis. Le fichier n'est pas modifié."))
            }
        }
        .navigationTitle(L("Lecture"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// La vidéo contient une seule voix et aucun sous-titre intégré : on peut la réécrire sans rien perdre.
    private var canRepair: Bool {
        guard let track = video.current else { return false }
        let ext = track.fileURL.pathExtension.lowercased()
        return ["mp4", "m4v", "mov"].contains(ext) && video.audioOptions.isEmpty && video.embeddedSubtitles.isEmpty
    }

    private func repairCurrentVideo() {
        guard let track = video.current else { return }
        let path = track.fileURL.path
        video.pause()
        playerPanel = nil
        showNotice(L("Réparation de la vidéo…"))
        PythonEngine.shared.run("repair", ["path": path], slow: true) { result in
            if let message = result["error"] as? String {
                showNotice(L("Réparation impossible : {error}", ["error": message]))
            } else {
                showNotice(L("Vidéo réparée : la lecture devrait être fluide."))
                video.reloadCurrent()
            }
        }
    }

    private var moreOptionsPanel: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        speedList(closeOnPick: false)
                    } label: {
                        optionRow(L("Vitesse de lecture"), "speedometer", .orange, value: speedText(video.rate))
                    }
                    if !video.audioOptions.isEmpty {
                        NavigationLink {
                            audioPage
                        } label: {
                            optionRow(L("Piste audio"), "waveform", .blue,
                                      value: video.selectedAudio.map { VideoPlayerModel.optionName($0) })
                        }
                    }
                    Button {
                        playerPanel = .subtitles
                    } label: {
                        optionRow(L("Sous-titres"), "captions.bubble", .teal, value: currentSubtitleName, chevron: true)
                    }
                    .buttonStyle(.plain)
                    Button {
                        playerPanel = .ai
                    } label: {
                        optionRow(L("Sous-titres IA"), "sparkles", .purple, chevron: true)
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        VideoQuizView(load: { video.quizCues() }, title: video.current?.title ?? "") { time in
                            video.seek(to: max(0, time - 1))
                            playerPanel = nil
                        }
                    } label: {
                        optionRow(L("Quiz de la vidéo"), "questionmark.bubble.fill", .pink)
                    }
                    Button {
                        recognizeMusic = true
                    } label: {
                        optionRow(L("Quel est ce morceau ?"), "waveform.circle.fill", .blue, chevron: true)
                    }
                    .buttonStyle(.plain)
                    .sheet(isPresented: $recognizeMusic) {
                        if let track = video.current {
                            SongRecognitionView(video: (track.fileURL, video.currentTime, MediaLibrary.shared.title(track)))
                                .environmentObject(model)
                        }
                    }
                    NavigationLink {
                        SubtitleBurnView(source: video.current?.fileURL, load: { video.quizCues() })
                            .environmentObject(model)
                    } label: {
                        optionRow(L("Incruster les sous-titres"), "captions.bubble.fill", .indigo)
                    }
                }
                Section {
                    NavigationLink {
                        imagePage
                    } label: {
                        optionRow(L("Image"), "rectangle.on.rectangle", .green,
                                  value: video.fill ? L("Remplie") : L("Entière"))
                    }
                    NavigationLink {
                        playbackPage
                    } label: {
                        optionRow(L("Lecture"), "repeat", .pink, value: video.repeatOne ? L("Répétée") : nil)
                    }
                    NavigationLink {
                        sleepPage
                    } label: {
                        optionRow(L("Minuterie"), "moon.zzz", .indigo, value: sleepValue)
                    }
                }
                if let track = video.current {
                    Section(L("Lecteur")) {
                        Button {
                            playerPanel = .cast
                        } label: { Label(L("Regarder sur la TV"), systemImage: "tv") }
                        Button {
                            playerPanel = nil
                            playerChoice = "system"
                        } label: { Label(L("Utiliser le lecteur système"), systemImage: "play.rectangle") }
                        if !track.path.contains("/.coffre/"), !model.vault.contains(where: { $0.path == track.path }) {
                            ShareLink(item: track.fileURL) { Label(L("Ouvrir dans VLC ou une autre app…"), systemImage: "arrow.up.forward.app") }
                        }
                    }
                    Section(L("Outils")) {
                        Button {
                            video.pause()
                            playerPanel = nil
                            model.compress(track)
                        } label: { Label(L("Compresser une copie"), systemImage: "arrow.down.right.and.arrow.up.left") }
                        Button {
                            video.pause()
                            playerPanel = .watermark
                        } label: { Label(L("Retirer un filigrane…"), systemImage: "wand.and.stars") }
                        Button {
                            video.pause()
                            playerPanel = .clip
                        } label: { Label(L("Couper un extrait…"), systemImage: "scissors") }
                        Button {
                            playerPanel = .chapters
                        } label: { Label(L("Chapitres"), systemImage: "list.bullet.indent") }
                        Button {
                            playerPanel = .marks
                        } label: { Label(L("Marque-pages"), systemImage: "bookmark") }
                        if UserDefaults.standard.object(forKey: WatchParty.settingKey) as? Bool ?? true {
                            Button {
                                playerPanel = .party
                            } label: { Label(L("Séance à deux"), systemImage: "person.2.fill") }
                        }
                        if let name = introKey {
                            Button {
                                if introStart < 0 {
                                    introStart = video.currentTime
                                    noticeText = L("Début de l'intro noté. Touchez à nouveau à la fin.")
                                } else {
                                    SeriesStore.shared.setIntro(series: name, start: introStart, end: video.currentTime)
                                    if let path = video.current?.path {
                                        SeriesStore.shared.setEpisodeIntro(path: path, start: introStart, end: video.currentTime)
                                    }
                                    introStart = -1
                                    noticeText = seriesName == nil ? L("Intro mémorisée pour cette vidéo.") : L("Intro mémorisée pour cette série.")
                                }
                            } label: {
                                Label(introStart < 0 ? L("L'intro commence ici") : L("L'intro se termine ici"),
                                      systemImage: "forward.end.alt")
                            }
                            // Récapitulatif marqué à la main : du début de l'épisode jusqu'ici.
                            if seriesName != nil, let path = video.current?.path {
                                Button {
                                    SeriesStore.shared.setRecapEnd(path: path, end: video.currentTime)
                                    if let series = seriesName { SeriesStore.shared.setOpening(series: series, "recap") }
                                    noticeText = L("Récapitulatif mémorisé pour cet épisode.")
                                } label: {
                                    Label(L("Le récapitulatif se termine ici"), systemImage: "backward.end.alt")
                                }
                                if let series = seriesName {
                                    Menu {
                                        Button(L("Récapitulatif puis intro")) { SeriesStore.shared.setOpening(series: series, "recap") }
                                        Button(L("Scène d'ouverture puis intro")) { SeriesStore.shared.setOpening(series: series, "cold") }
                                        Button(L("Intro seulement")) { SeriesStore.shared.setOpening(series: series, "intro") }
                                    } label: {
                                        Label(L("Début des épisodes"), systemImage: "film.stack")
                                    }
                                }
                            }
                            if SeriesStore.shared.intro(for: name) != nil || introRange != nil {
                                Button(role: .destructive) {
                                    if let path = video.current?.path {
                                        SeriesStore.shared.setRecapEnd(path: path, end: nil)
                                        SeriesStore.shared.forgetEpisodeIntro(path: path)
                                    }
                                    SeriesStore.shared.forgetIntro(series: name)
                                    noticeText = L("Intro oubliée.")
                                } label: { Label(L("Oublier l'intro"), systemImage: "xmark.circle") }
                            }
                        }
                        Button {
                            playerPanel = .search
                        } label: { Label(L("Chercher une phrase…"), systemImage: "text.magnifyingglass") }
                        Button {
                            guard let url = video.current?.fileURL else { return }
                            FrameCapture.save(url: url, at: video.currentTime) { ok, message in
                                noticeText = ok ? L("Image enregistrée dans Photos.") : (message ?? L("Image impossible à enregistrer."))
                            }
                        } label: { Label(L("Enregistrer l'image affichée"), systemImage: "camera") }
                        if canRepair {
                            Button {
                                confirmRepair = true
                            } label: { Label(L("Réparer la lecture…"), systemImage: "wrench.and.screwdriver") }
                        }
                        ShareLink(item: track.fileURL) { Label(L("Partager"), systemImage: "square.and.arrow.up") }
                    }
                }
            }
            .navigationTitle(L("Options du lecteur"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { playerPanel = nil } } }
            .alert(L("Réparer la lecture ?"), isPresented: $confirmRepair) {
                Button(L("Réparer")) { repairCurrentVideo() }
                Button(L("Annuler"), role: .cancel) {}
            } message: {
                Text(L("Cinevo réécrit le fichier avec l'image et le son entrelacés pour supprimer les blocages. Le contenu n'est pas modifié."))
            }
        }
    }

    private var speechLanguageName: String {
        switch videoSpeechLanguage {
        case "fr-FR": return "Français"
        case "en-US": return "English"
        case "ru-RU": return "Русский"
        case "es-ES": return "Español"
        case "de-DE": return "Deutsch"
        case "pt-BR": return "Português"
        case "it-IT": return "Italiano"
        case "ar-SA": return "العربية"
        case "zh-CN": return "中文"
        default: return "Français"
        }
    }

    private var subtitleTargetName: String {
        switch subtitleTargetLanguage {
        case "fr": return "Français"
        case "en": return "English"
        case "es": return "Español"
        case "ru": return "Русский"
        case "de": return "Deutsch"
        case "pt": return "Português"
        case "ar": return "العربية"
        default: return "Français"
        }
    }

    private var subtitleSpeechLanguageCode: String {
        if videoSpeechLanguage == "zh-CN" { return "zh-Hans" }
        return String(videoSpeechLanguage.split(separator: "-").first ?? "fr")
    }

    private var moreMenu: some View {
        Button {
            hideWork?.cancel()
            controlsVisible = true
            playerPanel = .options
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.ui(size: 19, weight: .semibold))
                .frame(width: 42, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Options du lecteur"))
    }

    private var legacyMoreMenu: some View {
        Menu {
            Menu {
                ForEach(VideoPlayerView.speeds, id: \.self) { value in
                    Button {
                        video.setRate(value)
                    } label: {
                        if video.rate == value {
                            Label(speedText(value), systemImage: "checkmark")
                        } else {
                            Text(speedText(value))
                        }
                    }
                }
            } label: {
                Label(L("Vitesse : {value}", ["value": speedText(video.rate)]), systemImage: "speedometer")
            }
            if !video.audioOptions.isEmpty {
                Menu {
                    ForEach(video.audioOptions, id: \.self) { option in
                        Button {
                            video.selectAudio(option)
                        } label: {
                            if video.selectedAudio == option {
                                Label(VideoPlayerModel.optionName(option), systemImage: "checkmark")
                            } else {
                                Text(VideoPlayerModel.optionName(option))
                            }
                        }
                    }
                } label: {
                    Label(L("Piste audio"), systemImage: "waveform")
                }
            }
            Button {
                video.repeatOne.toggle()
                showNotice(video.repeatOne ? L("Répétition de la vidéo activée") : L("Répétition désactivée"))
            } label: {
                Label(L("Répéter cette vidéo"), systemImage: video.repeatOne ? "checkmark" : "repeat.1")
            }
            Menu {
                Button(L("Désactivée")) { video.setSleep(minutes: 0) }
                Button(L("Fin de la vidéo")) {
                    video.setSleep(minutes: -1)
                    showNotice(L("Arrêt à la fin de la vidéo"))
                }
                ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button(L("{n} min", ["n": "\(minutes)"])) {
                        video.setSleep(minutes: minutes)
                        showNotice(L("Arrêt dans {n} min", ["n": "\(minutes)"]))
                    }
                }
            } label: {
                Label(sleepLabel, systemImage: "moon.zzz")
            }
            Button {
                video.snapshot { image in
                    guard let image = image else { return }
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                    showNotice(L("Capture enregistrée dans Photos"))
                }
            } label: {
                Label(L("Capture d'écran"), systemImage: "camera")
            }
            if let track = video.current {
                Button {
                    video.pause()
                    model.compress(track)
                } label: {
                    Label(L("Compresser une copie"), systemImage: "arrow.down.right.and.arrow.up.left")
                }
                Button {
                    video.pause()
                    playerPanel = .watermark
                } label: {
                    Label(L("Retirer un filigrane…"), systemImage: "wand.and.stars")
                }
            }
            Button {
                withAnimation { video.fill.toggle() }
            } label: {
                Label(video.fill ? L("Image entière") : L("Remplir l'écran"),
                      systemImage: video.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            Button {
                toggleRotationLock()
            } label: {
                Label(rotationLocked ? L("Déverrouiller la rotation") : L("Verrouiller la rotation"),
                      systemImage: rotationLocked ? "lock.rotation.open" : "lock.rotation")
            }
            Button {
                touchLocked = true
                controlsVisible = false
                showNotice(L("Écran verrouillé : touchez pour déverrouiller"))
            } label: {
                Label(L("Verrouiller l'écran"), systemImage: "lock.fill")
            }
            if let track = video.current {
                ShareLink(item: track.fileURL) {
                    Label(L("Partager"), systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.ui(size: 19, weight: .semibold))
                .frame(width: 40, height: 40)
        }
        .simultaneousGesture(TapGesture().onEnded { hideWork?.cancel() })
    }

    /// Cinq grandes cases côte à côte, sans vide entre elles : un doigt posé un peu à côté de l'icône
    /// touche quand même le bouton, au lieu de cacher les commandes.
    private func centerButtons(landscape: Bool) -> some View {
        HStack(spacing: 0) {
            if video.items.count > 1 {
                playerKey("backward.end.fill", size: 25, circle: 58, label: L("Vidéo précédente"), dimmed: !video.hasPrevious) {
                    changeVideo(forward: false)
                }
            }
            playerKey("gobackward.10", size: 29, circle: 62, label: L("Reculer de 10 s")) {
                video.skip(by: -10)
                flashSeek(false)
            }
            playerKey(video.isPlaying ? "pause.fill" : "play.fill", size: 42, circle: 80, label: L("Lecture / pause")) {
                video.toggle()
            }
            playerKey("goforward.10", size: 29, circle: 62, label: L("Avancer de 10 s")) {
                video.skip(by: 10)
                flashSeek(true)
            }
            if video.items.count > 1 {
                playerKey("forward.end.fill", size: 25, circle: 58, label: L("Vidéo suivante"), dimmed: !video.hasNext) {
                    changeVideo(forward: true)
                }
            }
        }
        .foregroundColor(.white)
        .frame(maxWidth: landscape ? 600 : 420)
    }

    private func playerKey(_ icon: String, size: CGFloat, circle: CGFloat, label: String, dimmed: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button {
            action()
            showControls(autoHide: video.isPlaying)
        } label: {
            Image(systemName: icon)
                .font(.ui(size: size, weight: .semibold))
                .opacity(dimmed ? 0.4 : 1)
        }
        .buttonStyle(PlayerKeyStyle(circle: circle))
        .accessibilityLabel(label)
    }

    /// Change de vidéo et le dit toujours : jamais un appui sans réponse.
    private func changeVideo(forward: Bool) {
        if forward {
            guard video.hasNext else { return showNotice(L("C'est la dernière vidéo de la liste.")) }
            video.next()
        } else {
            guard video.hasPrevious else {
                video.seek(to: 0)
                return showNotice(L("C'est la première vidéo : retour au début."))
            }
            video.goBack()
        }
        guard let track = video.current else { return }
        showNotice(L("{index} sur {count}", ["index": "\(video.index + 1)", "count": "\(video.items.count)"])
            + " · " + library.title(track))
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            // Seule cette ligne suit l'horloge du lecteur (et pas tout l'écran).
            VideoClockReader(clock: video.clock) { now in
            HStack(spacing: 10) {
                Text(Fmt.clock(scrubbing ? scrubValue : now))
                    .frame(minWidth: 44, alignment: .leading)
                Slider(value: Binding(
                    get: { scrubbing ? scrubValue : min(now, max(video.duration, 1)) },
                    set: { value in
                        scrubValue = value
                        if scrubbing {
                            video.seek(to: value)
                            scrubPreview = value
                            preview.request(value)
                        }
                    }
                ), in: 0...max(video.duration, 1), onEditingChanged: { editing in
                    if editing {
                        scrubValue = video.currentTime
                        scrubbing = true
                        scrubStart = video.currentTime
                        hideWork?.cancel()
                    } else {
                        video.seek(to: scrubValue)
                        scrubbing = false
                        scrubPreview = nil
                        preview.clear()
                        scheduleHide()
                    }
                })
                .tint(.brand)
                .overlay(alignment: .leading) { chapterMarks }
                Text("-" + Fmt.clock(max(0, video.duration - (scrubbing ? scrubValue : now))))
                    .frame(minWidth: 50, alignment: .trailing)
            }
            }
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            HStack(spacing: 0) {
                barButton(Orientation.isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate",
                          L("Pivoter")) { toggleRotation() }
                Spacer()
                barButton(rotationLocked ? "lock.rotation" : "lock.rotation.open",
                          rotationLocked ? L("Verrouillée") : L("Auto"), active: rotationLocked) { toggleRotationLock() }
                Spacer()
                barButton(video.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          video.fill ? L("Remplir") : L("Ajuster")) {
                    withAnimation { video.fill.toggle() }
                    scheduleHide()
                }
                Spacer()
                Button {
                    hideWork?.cancel()
                    playerPanel = .speed
                    controlsVisible = true
                } label: {
                    barLabel("speedometer", speedText(video.rate), active: video.rate != 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Vitesse : {value}", ["value": speedText(video.rate)]))
                Spacer()
                barButton("lock", L("Écran")) {
                    touchLocked = true
                    controlsVisible = false
                    showNotice(L("Écran verrouillé : touchez pour déverrouiller"))
                }
            }
            .padding(.horizontal, 6)
        }
        .foregroundColor(.white)
        .padding(.bottom, 6)
    }

    private func barButton(_ icon: String, _ title: String, active: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            barLabel(icon, title, active: active)
        }
    }

    private func barLabel(_ icon: String, _ title: String, active: Bool = false) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.ui(size: 18, weight: .semibold))
            Text(title)
                .font(.ui(size: 10, weight: .semibold))
        }
        .foregroundColor(active ? .brand : .white)
        .frame(minWidth: 52, minHeight: 40)
    }

    private var sleepLabel: String {
        if video.sleepAtEnd { return L("Minuterie : fin de la vidéo") }
        if let end = video.sleepEnd {
            let minutes = max(1, Int(ceil(end.timeIntervalSinceNow / 60)))
            return L("Minuterie : {n} min", ["n": "\(minutes)"])
        }
        return L("Minuterie")
    }

    private func speedText(_ value: Float) -> String {
        let text = value == Float(Int(value)) ? "\(Int(value))" : String(format: "%g", value)
        return text.replacingOccurrences(of: ".", with: Lang.code == "fr" ? "," : ".") + "×"
    }

    private func stepLabel(_ step: Double) -> String {
        if step == 0 { return L("Remettre à zéro") }
        let sign = step > 0 ? "+" : ""
        return sign + delayText(step) + " s"
    }

    private func delayText(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return Lang.code == "fr" ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    private func sizeName(_ size: Int) -> String {
        switch size {
        case 0: return L("Très petit")
        case 1: return L("Petit")
        case 3: return L("Grand")
        case 4: return L("Très grand")
        default: return L("Moyen")
        }
    }
}

/// Couleurs proposées pour le texte des sous-titres.
enum SubtitleColors {
    struct Option {
        let id: String
        let name: String
        let color: Color
    }

    static let all: [Option] = [
        Option(id: "white", name: "Blanc", color: .white),
        Option(id: "yellow", name: "Jaune", color: Color(red: 1, green: 0.88, blue: 0.2)),
        Option(id: "cyan", name: "Cyan", color: Color(red: 0.45, green: 0.9, blue: 1)),
        Option(id: "green", name: "Vert", color: Color(red: 0.5, green: 1, blue: 0.55)),
        Option(id: "pink", name: "Rose", color: Color(red: 1, green: 0.6, blue: 0.85)),
        Option(id: "orange", name: "Orange", color: Color(red: 1, green: 0.68, blue: 0.3)),
    ]

    static func color(_ id: String) -> Color {
        all.first { $0.id == id }?.color ?? .white
    }
}

/// Épisodes du lecteur, comme sur Netflix : saisons séparées, image, « S1 · E3 »,
/// avancement et épisodes vus. Pour des vidéos simples, la liste claire de la file.
private struct EpisodeListPanel: View {
    @EnvironmentObject var video: VideoPlayerModel
    @EnvironmentObject var model: AppModel
    @ObservedObject private var library = MediaLibrary.shared
    @ObservedObject private var series = SeriesStore.shared
    let onPick: (Int) -> Void
    let onClose: () -> Void
    @State private var season: Int?

    /// Saison et numéro de chaque épisode de la file, si la vidéo fait partie d'une série.
    private var numbering: [String: SeriesEpisode] {
        guard let current = video.current else { return [:] }
        let group = series.groups(from: model.videos).first { $0.episodes.contains { $0.track.path == current.path } }
        var map: [String: SeriesEpisode] = [:]
        for episode in group?.episodes ?? [] { map[episode.track.path] = episode }
        return map
    }

    private func progress(_ track: Track) -> Double {
        guard let position = VideoPlayerModel.savedPosition(forPath: track.path),
              let total = library.duration(track), total > 0 else { return 0 }
        return min(1, position / total)
    }

    var body: some View {
        let numbers = numbering
        let seasons = Array(Set(numbers.values.map(\.season))).sorted()
        let currentSeason = video.current.flatMap { numbers[$0.path]?.season }
        let chosen = season ?? currentSeason ?? seasons.first ?? 1
        let indices = video.items.indices.filter { index in
            seasons.count < 2 || numbers[video.items[index].path]?.season == chosen
        }
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if seasons.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(seasons, id: \.self) { value in
                                    Button {
                                        season = value
                                    } label: {
                                        Text(L("Saison {n}", ["n": "\(value)"]))
                                            .font(.ui(size: 14, weight: .semibold))
                                            .foregroundColor(value == chosen ? .black : .primary)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(Capsule().fill(value == chosen ? Color.white : Color.primary.opacity(0.1)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowSeparator(.hidden)
                    }
                    ForEach(indices, id: \.self) { index in
                        row(index, numbers: numbers)
                            .id(index)
                    }
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(video.index, anchor: .center) }
            }
            .navigationTitle(L("Épisodes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer"), action: onClose) } }
        }
    }

    private func row(_ index: Int, numbers: [String: SeriesEpisode]) -> some View {
        let track = video.items[index]
        let playing = index == video.index
        let watched = series.isWatched(track)
        let done = progress(track)
        let head: String = numbers[track.path].map { "S\($0.season) · E\($0.episode)" } ?? "\(index + 1)"
        return Button {
            onPick(index)
        } label: {
            HStack(spacing: 12) {
                VideoTile(track: track, width: 128, progress: done > 0.02 && !watched ? done : nil)
                    .frame(width: 128)
                    .overlay {
                        if playing {
                            Image(systemName: "play.fill")
                                .font(.ui(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .padding(8)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(head)
                        .font(.ui(size: 12, weight: .bold))
                        .foregroundColor(playing ? .brand : .secondary)
                    Text(library.title(track))
                        .font(.ui(size: 14))
                        .lineLimit(2)
                    if watched {
                        Label(L("Vu"), systemImage: "checkmark.circle.fill")
                            .font(.ui(size: 12, weight: .semibold))
                            .foregroundColor(.green)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(playing ? Color.brand.opacity(0.12) : Color.clear)
    }
}


/// Le mot en cours s'illumine.
private struct WordFollowToggle: View {
    @AppStorage("subtitleWordFollow") private var enabled = false

    var body: some View {
        Toggle(isOn: $enabled) {
            Label(L("Mot à mot"), systemImage: "character.cursor.ibeam")
        }
        .tint(.brand)
    }
}

/// Mode apprentissage : pause automatique à la fin de chaque réplique.
private struct PauseAfterCueToggle: View {
    @AppStorage("pauseAfterCue") private var enabled = false

    var body: some View {
        Toggle(isOn: $enabled) {
            Label(L("Pause après chaque réplique"), systemImage: "text.bubble")
        }
        .tint(.brand)
    }
}

/// Bouton du centre du lecteur : toute sa case répond ; il s'enfonce et vibre dès que le doigt se pose.
private struct PlayerKeyStyle: ButtonStyle {
    let circle: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: circle, height: circle)
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.38 : 0.13)))
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { pressed in
                if pressed { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
    }
}
