import AVFoundation
import AVKit
import Combine
import MediaPlayer
import SwiftUI
import UIKit

/// Une séance de lecture vidéo (ouverte en plein écran).
struct VideoSession: Identifiable {
    let id = UUID()
    let items: [Track]
    let start: Int
}

/// Lecteur vidéo de Faxel : file de vidéos, vitesse, sous-titres (intégrés,
/// .srt / .vtt à côté de la vidéo ou choisis dans Fichiers), pistes audio,
/// Image dans l'image, reprise là où on s'était arrêté.
/// Horloge du lecteur vidéo, observée seulement par les petites vues qui affichent le temps.
final class VideoClock: ObservableObject {
    @Published var time: Double = 0
}

/// Relit l'horloge et redessine seulement son contenu.
struct VideoClockReader<Content: View>: View {
    @ObservedObject var clock: VideoClock
    @ViewBuilder var content: (Double) -> Content

    var body: some View { content(clock.time) }
}

final class VideoPlayerModel: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPlayerItemLegibleOutputPushDelegate {
    /// Le lecteur vidéo ouvert (les commandes de l'écran verrouillé lui sont envoyées).
    static weak var active: VideoPlayerModel?

    @Published private(set) var items: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    /// Position de lecture. Volontairement non « publiée » : la publier 5 fois par seconde
    /// reconstruisait tout l'écran du lecteur et pouvait le figer (puis le faire fermer par iOS).
    /// Seuls la barre de temps et le bouton « Passer l'intro » suivent `clock`.
    private(set) var currentTime: Double = 0 {
        didSet {
            if abs(clock.time - currentTime) >= 0.05 { clock.time = currentTime }
        }
    }
    let clock = VideoClock()
    @Published private(set) var duration: Double = 0
    @Published private(set) var rate: Float = 1
    @Published var fill = false

    // Sous-titres
    @Published private(set) var externalSubtitles: [URL] = []
    @Published private(set) var embeddedSubtitles: [AVMediaSelectionOption] = []
    @Published private(set) var selectedExternal: URL?
    @Published private(set) var selectedEmbedded: AVMediaSelectionOption?
    @Published private(set) var subtitleText: String?
    /// Mot en cours dans la réplique (« Mot à mot »), en caractères.
    @Published private(set) var spokenWord: Range<Int>?
    /// Deuxième langue (sous-titres bilingues), affichée à part avec son propre style.
    @Published private(set) var secondSubtitleText: String?
    /// Largeur / hauteur de l'image (0 tant qu'elle n'est pas connue) : sert à poser
    /// les sous-titres juste sous l'image en mode portrait.
    @Published private(set) var videoAspect: CGFloat = 0
    /// Décalage des sous-titres, gardé pour chaque vidéo.
    @Published var subtitleDelay: Double = 0 {
        didSet {
            guard let path = current?.path, oldValue != subtitleDelay else { return }
            var saved = UserDefaults.standard.dictionary(forKey: "subtitleDelays") as? [String: Double] ?? [:]
            if abs(subtitleDelay) < 0.05 { saved.removeValue(forKey: path) } else { saved[path] = subtitleDelay }
            UserDefaults.standard.set(saved, forKey: "subtitleDelays")
            refreshSubtitle()
        }
    }

    // Pistes audio
    @Published private(set) var audioOptions: [AVMediaSelectionOption] = []
    @Published private(set) var selectedAudio: AVMediaSelectionOption?

    @Published private(set) var pipActive = false
    @Published private(set) var pipPossible = false
    @Published var notice: String?
    /// Répéter la vidéo en cours.
    @Published var repeatOne = false
    /// « Épisode suivant » annulé pour cette vidéo.
    @Published var cancelAutoNext = false {
        didSet { if cancelAutoNext { stopCountdown() } }
    }
    /// Compte à rebours « Épisode suivant dans 5, 4, 3, 2, 1 » (en vraies secondes).
    @Published private(set) var nextCountdown: Int?
    private var countdownTimer: Timer?
    /// La vidéo est finie et attend la fin du compte à rebours.
    private var waitingForNext = false
    /// Minuterie : arrêt à cette heure, ou à la fin de la vidéo.
    @Published private(set) var sleepEnd: Date?
    @Published private(set) var sleepAtEnd = false
    /// Appui long : vitesse ×2 tant que le doigt reste posé.
    @Published private(set) var boosted = false
    private var sleepTimer: Timer?

    /// L'Image dans l'image démarre : l'app referme l'écran plein écran pour
    /// laisser voir le reste de l'app (bibliothèque…) derrière la mini-fenêtre.
    var onPictureInPictureStart: (() -> Void)?
    /// On touche la mini-fenêtre : l'app rouvre l'écran plein écran.
    var onPictureInPictureRestore: (() -> Void)?

    let player = AVPlayer()
    /// Doublage en français (voix de synthèse) — voir VoiceDubber.
    let dubber = VoiceDubber()
    private var dubberObserver: AnyCancellable?
    private(set) var cues: [SubtitleCue] = []
    /// Deuxième piste affichée sous la première (sous-titres bilingues).
    private var secondCues: [SubtitleCue] = []
    @Published private(set) var secondSubtitle: URL?
    /// Lignes du sous-titre affiché (utilisées par le doublage).
    var currentCues: [SubtitleCue] { cues }
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var externalObserver: NSKeyValueObservation?
    /// Copie provisoire avec les sous-titres dedans, lue pendant AirPlay (chemin de la vidéo d'origine, sous-titres).
    private var airplayCopy: (path: String, subtitles: String)?
    private var airplayPreparing = false
    private var controlObserver: NSKeyValueObservation?
    private var pipObserver: NSKeyValueObservation?
    private var pip: AVPictureInPictureController?
    private var legibleGroup: AVMediaSelectionGroup?
    /// Sous-titres intégrés à la vidéo : lus par Cinevo et affichés avec le même style que les
    /// autres (taille, fond, deuxième langue), au lieu du rendu d'iOS qui restait parfois vide
    /// après un changement de langue.
    private var legibleOutput: AVPlayerItemLegibleOutput?
    private var embeddedText: String?
    private var audibleGroup: AVMediaSelectionGroup?
    private var lastSave = Date()
    private var closed = false

    var current: Track? {
        items.indices.contains(index) ? items[index] : nil
    }

    var hasSubtitles: Bool {
        selectedExternal != nil || selectedEmbedded != nil
    }

    override init() {
        super.init()
        player.appliesMediaSelectionCriteriaAutomatically = false
        // L'icône du lecteur suit l'état du doublage.
        dubberObserver = dubber.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            self?.tick(time)
        }
        // Saut de temps fait par iOS (boutons « 10 s » de l'image dans l'image) : vérifié aussi
        // ici, car en arrière-plan la mise à jour régulière de la position peut être espacée.
        jumpObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
            let seconds = item.currentTime().seconds
            if seconds.isFinite { self.pipSkipCheck(seconds) }
        }
        externalObserver = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.externalPlaybackChanged() }
        }
        controlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                self.isPlaying = status != .paused
                // Vidéo en lecture : l'écran ne se met pas en veille.
                ScreenAwake.set(self.awakeKey, self.isPlaying)
                self.updateNowPlaying()
            }
        }
    }

    /// Chaque lecteur a sa propre raison de garder l'écran allumé (un autre lecteur
    /// qui se ferme ne coupe pas celui qui joue).
    private lazy var awakeKey = "video:\(ObjectIdentifier(self).hashValue)"

    deinit {
        ScreenAwake.set("video:\(ObjectIdentifier(self).hashValue)", false)
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
        }
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - AirPlay

    /// La TV n'affiche que les sous-titres contenus dans la vidéo : ceux d'un fichier à côté (ou en deux langues)
    /// sont mis dans une copie provisoire, lue par la TV. Ils restent ainsi exactement calés sur l'image.
    private func externalPlaybackChanged() {
        if player.isExternalPlaybackActive {
            // Cinevo ne retient plus les sous-titres intégrés : la TV les affiche elle-même.
            if let item = player.currentItem, let output = legibleOutput {
                item.remove(output)
                legibleOutput = nil
            }
            sendSubtitlesToAirPlay()
        } else if airplayCopy != nil || legibleOutput == nil {
            // Changer de fichier coupe parfois AirPlay un instant : on ne revient à l'original que si c'est bien fini.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self, !self.closed, !self.player.isExternalPlaybackActive, self.airplayCopy != nil || self.legibleOutput == nil,
                      let track = self.current else { return }
                let playing = self.isPlaying
                let position = self.currentTime
                let hadCopy = self.airplayCopy != nil
                self.airplayCopy = nil
                self.swapItem(track.fileURL, at: position, playing: playing, showInside: false)
                if hadCopy { PythonEngine.shared.run("airplay", ["do": "clear"]) }
            }
        }
    }

    private func sendSubtitlesToAirPlay() {
        guard player.isExternalPlaybackActive, !airplayPreparing, let track = current, let subtitle = selectedExternal else { return }
        let wanted = [subtitle.path, secondSubtitle?.path ?? "", String(subtitleDelay)].joined(separator: "|")
        if let copy = airplayCopy, copy.path == track.path, copy.subtitles == wanted { return }
        airplayPreparing = true
        notice = L("Préparation des sous-titres pour la TV…")
        var values: [String: Any] = ["path": track.path, "subtitle": subtitle.path, "delay": subtitleDelay]
        if let second = secondSubtitle { values["second"] = second.path }
        PythonEngine.shared.run("airplay", values, slow: true) { [weak self] result in
            guard let self else { return }
            self.airplayPreparing = false
            guard self.current?.path == track.path, !self.closed else { return }
            guard let made = jsonString(result["path"]) else {
                self.notice = jsonString(result["error"]) == "place" ? L("Pas assez de place pour envoyer les sous-titres à la TV.")
                    : L("Ces sous-titres ne peuvent pas être envoyés à la TV.")
                return
            }
            self.airplayCopy = (track.path, wanted)
            self.swapItem(URL(fileURLWithPath: made), at: self.currentTime, playing: self.isPlaying, showInside: true)
        }
    }

    /// Change de fichier sans perdre la position (même vidéo, avec ou sans sous-titres dedans).
    private func swapItem(_ url: URL, at position: Double, playing: Bool, showInside: Bool) {
        let item = AVPlayerItem(url: url)
        if !showInside {
            let output = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
            output.suppressesPlayerRendering = true
            output.setDelegate(self, queue: .main)
            item.add(output)
            legibleOutput = output
        }
        embeddedText = nil
        if let observer = endObserver { NotificationCenter.default.removeObserver(observer) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.finished()
        }
        let voice = selectedAudio?.extendedLanguageTag
        let inside = selectedEmbedded?.extendedLanguageTag
        lastTick = nil
        ownSeekUntil = Date().addingTimeInterval(2.5)
        player.replaceCurrentItem(with: item)
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if playing {
            player.play()
            player.rate = rate
        }
        Task { [weak self] in
            let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                self.legibleGroup = legible
                self.audibleGroup = audible
                if let group = audible, group.options.count > 1,
                   let option = group.options.first(where: { voice != nil && $0.extendedLanguageTag == voice }) ?? group.defaultOption {
                    item.select(option, in: group)
                    self.selectedAudio = option
                }
                self.audioOptions = (audible?.options.count ?? 0) > 1 ? (audible?.options ?? []) : []
                guard let group = legible else { return }
                if showInside {
                    item.select(group.options.last, in: group)
                } else {
                    self.embeddedSubtitles = group.options
                    let option = inside == nil ? nil : group.options.first { $0.extendedLanguageTag == inside }
                    item.select(option, in: group)
                    self.selectedEmbedded = option
                }
            }
        }
    }

    // MARK: - Ouverture

    func open(_ tracks: [Track], start: Int) {
        closed = false
        VideoPlayerModel.active = self
        items = tracks
        index = tracks.indices.contains(start) ? start : 0
        load()
    }

    private func load() {
        resetRecall()
        // Nouvelle vidéo : la position repart d'ailleurs, ce n'est pas un saut « 10 s ».
        lastTick = nil
        ownSeekUntil = Date().addingTimeInterval(2.5)
        guard let track = current else { return }
        stopCountdown()
        airplayCopy = nil
        cancelAutoNext = false
        boosted = false
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        let center = NotificationCenter.default
        center.removeObserver(self, name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.removeObserver(self, name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appWentToBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appCameBack),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        try? session.setActive(true)

        let item = AVPlayerItem(url: track.fileURL)
        let output = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
        output.suppressesPlayerRendering = true
        output.setDelegate(self, queue: .main)
        item.add(output)
        legibleOutput = output
        embeddedText = nil
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            self?.finished()
        }
        // Lisibilité automatique : on lit la luminosité de l'image (plan Y, sans conversion couleur).
        let lumaVideoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        item.add(lumaVideoOutput)
        lumaOutput = lumaVideoOutput
        brightBehindSubtitles = false
        player.replaceCurrentItem(with: item)
        VoiceTap.apply(to: item)
        currentTime = 0
        dubber.stop(player: player)
        duration = MediaLibrary.shared.duration(track) ?? 0
        cues = []
        secondCues = []
        secondSubtitle = nil
        subtitleText = nil
        secondSubtitleText = nil
        videoAspect = 0
        let savedDelays = UserDefaults.standard.dictionary(forKey: "subtitleDelays") as? [String: Double] ?? [:]
        subtitleDelay = savedDelays[track.path] ?? 0
        syncMessage = nil
        selectedExternal = nil
        selectedEmbedded = nil
        legibleGroup = nil
        audibleGroup = nil
        embeddedSubtitles = []
        audioOptions = []
        selectedAudio = nil
        UserDefaults.standard.set(track.path, forKey: "lastVideoPath")
        externalSubtitles = SubtitleParser.siblings(of: track.fileURL)
        let autoSubtitles = UserDefaults.standard.object(forKey: "autoSubtitles") as? Bool ?? true
        if autoSubtitles, let first = externalSubtitles.first {
            selectExternal(first)
        }
        loadSelectionGroups(item.asset, item: item, path: track.path)
        // Vidéo suivante pendant AirPlay : ses sous-titres aussi partent vers la TV.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if let self, self.player.isExternalPlaybackActive { self.externalPlaybackChanged() }
        }

        let opensHere = VideoPlayerModel.pendingStart?.path != track.path
        if let pending = VideoPlayerModel.pendingStart, pending.path == track.path {
            // Ouverte depuis « Trouver une réplique » : on démarre juste avant la phrase.
            VideoPlayerModel.pendingStart = nil
            let position = max(0, pending.time - 1.5)
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
            currentTime = position
        } else if let position = savedPosition(track) {
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
            currentTime = position
            notice = L("Reprise à {time}", ["time": Fmt.clock(position)])
            prepareRecall(track, stop: position)
        }
        player.play()
        player.rate = rate
        updateNowPlaying()
        if opensHere { resumeFromElsewhere(track) }
        if HandsFree.isOn {
            // La vidéo vient de reprendre la session audio : l'écoute repart après elle.
            HandsFree.shared.stop()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.closed, self.current != nil else { return }
                HandsFree.shared.start(self)
            }
        }
        // L'image d'abord : l'examen des flashs commence quelques secondes après.
        FlashGuard.shared.stop()
        if FlashGuard.isOn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.current?.path == track.path, !self.closed else { return }
                FlashGuard.shared.start(track.fileURL, from: self.currentTime)
            }
        }
    }

    private func loadSelectionGroups(_ asset: AVAsset, item: AVPlayerItem, path: String) {
        Task {
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.current?.path == path, self.player.currentItem === item else { return }
                self.legibleGroup = legible
                self.audibleGroup = audible
                // Garder aussi les pistes « forced » : certains fichiers ne
                // proposent que cette piste et la cacher donnait l'impression
                // qu'aucun sous-titre intégré n'existait.
                self.embeddedSubtitles = legible?.options ?? []
                self.audioOptions = (audible?.options.count ?? 0) > 1 ? (audible?.options ?? []) : []
                // Plusieurs voix dans le fichier : iOS choisit d'office celle de la langue du téléphone
                // (une version doublée en espagnol, par exemple). On prend la piste d'origine du fichier.
                if let group = audible, group.options.count > 1, let item = self.player.currentItem,
                   let original = group.defaultOption ?? group.options.first {
                    item.select(original, in: group)
                }
                if let group = audible, let item = self.player.currentItem {
                    self.selectedAudio = item.currentMediaSelection.selectedMediaOption(in: group)
                }
                if let group = legible, let item = self.player.currentItem, self.selectedExternal == nil {
                    // Pas de fichier à côté : sous-titres intégrés dans la langue de l'app, s'il y en a.
                    let auto = UserDefaults.standard.object(forKey: "autoSubtitles") as? Bool ?? true
                    // Piste complète de la langue de l'app d'abord : une piste « forcée » ne montre
                    // que les passages en langue étrangère, donc presque rien.
                    let matching = self.embeddedSubtitles.filter { option in
                        let tag = (option.extendedLanguageTag ?? option.locale?.identifier ?? "").lowercased()
                        return tag.hasPrefix(Lang.code)
                    }
                    let wanted = matching.first { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) } ?? matching.first
                    if auto, let option = wanted ?? self.embeddedSubtitles.first {
                        item.select(option, in: group)
                        self.selectedEmbedded = option
                    } else {
                        item.select(nil, in: group)
                    }
                }
            }
        }
    }

    // MARK: - Commandes

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    /// Recharge la vidéo en cours (après la réparation du fichier), à la même position.
    func reloadCurrent() {
        guard current != nil else { return }
        savePosition()
        load()
    }

    func play() {
        // La vidéo reprend la main sur l'écran verrouillé et le Centre de contrôle.
        VideoPlayerModel.active = self
        if player.currentItem == nil {
            load()
            return
        }
        if duration > 0 && currentTime >= duration - 0.3 {
            seek(to: 0)
        }
        player.play()
        player.rate = rate
    }

    func pause() {
        player.pause()
        savePosition(leaving: true)
    }

    /// Deux personnes sur une même ligne (« - Tu viens ? - Oui. ») : une ligne chacune, comme à la télévision.
    static func dialogue(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("-") || trimmed.hasPrefix("–"), !trimmed.contains("\n") else { return text }
        let split = trimmed.replacingOccurrences(of: #"\s+[-–]\s+(?=\S)"#, with: "\n- ", options: .regularExpression)
        return split
    }

    /// Rejoue la réplique affichée depuis son début (sinon recule de 3 s).
    func replayCue() {
        let at = currentTime - subtitleDelay
        var start = max(0, currentTime - 3)
        if !cues.isEmpty {
            var low = 0
            var high = cues.count - 1
            var found: Int?
            while low <= high {
                let middle = (low + high) / 2
                if cues[middle].start <= at { found = middle; low = middle + 1 } else { high = middle - 1 }
            }
            if let found { start = max(0, cues[found].start + subtitleDelay - 0.25) }
        }
        seek(to: start)
        play()
    }

    /// Répliques pour le quiz : les sous-titres affichés, sinon le premier fichier trouvé à côté de la vidéo.
    func quizCues() -> [SubtitleCue] {
        // Appelé en arrière-plan : l'état du lecteur se lit sur le fil principal (pas de lecture concurrente).
        var shown: [SubtitleCue] = []
        var files: [URL] = []
        let read = {
            shown = self.cues
            files = self.externalSubtitles
        }
        if Thread.isMainThread { read() } else { DispatchQueue.main.sync(execute: read) }
        if !shown.isEmpty { return shown }
        for url in files {
            let parsed = SubtitleParser.load(url)
            if parsed.count >= 12 { return parsed }
        }
        return []
    }

    func seek(to seconds: Double) {
        // On va ailleurs soi-même : le rappel s'arrête là.
        if recallStep != nil { resetRecall() }
        jump(to: seconds)
    }

    private func jump(to seconds: Double, done: (() -> Void)? = nil) {
        ownSeekUntil = Date().addingTimeInterval(1.5)
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                self?.updateNowPlaying()
                done?()
            }
        }
        refreshSubtitle()
    }

    func skip(by seconds: Double) {
        // Pendant le rappel, ±10 s change de passage : l'endroit de l'arrêt n'est pas perdu.
        if let step = recallStep {
            moveRecall(to: seconds > 0 ? step + 1 : step)
            return
        }
        seek(to: currentTime + seconds)
    }

    var autoNextEnabled: Bool {
        UserDefaults.standard.object(forKey: "autoNextVideo") as? Bool ?? true
    }

    /// Appui long sur la vidéo : ×2, puis retour à la vitesse choisie.
    func setBoost(_ on: Bool) {
        guard on != boosted else { return }
        boosted = on
        if isPlaying || on {
            player.rate = on ? max(2, rate) : rate
        }
    }

    /// Minuterie : 0 = désactivée, -1 = à la fin de la vidéo.
    func setSleep(minutes: Int) {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepEnd = nil
        sleepAtEnd = minutes == -1
        guard minutes > 0 else { return }
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        sleepEnd = end
        let timer = Timer(timeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.pause()
            self.sleepEnd = nil
            self.notice = L("Minuterie : lecture arrêtée")
        }
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    /// Image de la vidéo à la position actuelle (capture d'écran).
    func snapshot(_ completion: @escaping (UIImage?) -> Void) {
        guard let track = current else { return completion(nil) }
        let at = currentTime
        DispatchQueue.global(qos: .userInitiated).async {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: track.fileURL))
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let image = try? generator.copyCGImage(at: CMTime(seconds: at, preferredTimescale: 600), actualTime: nil)
            DispatchQueue.main.async { completion(image.map { UIImage(cgImage: $0) }) }
        }
    }

    func setRate(_ value: Float) {
        rate = value
        if isPlaying { player.rate = value }
        updateNowPlaying()
    }

    var hasNext: Bool { index + 1 < items.count }

    // MARK: Boutons « 10 s » de l'image dans l'image

    /// iOS dessine « -10 s / +10 s » dans la mini-fenêtre et avance la vidéo lui-même, sans
    /// prévenir l'app. On repère ce saut (10 à 15 s d'un coup, pendant l'image dans l'image,
    /// sans qu'on l'ait demandé) : en avant → vidéo suivante, en arrière → vidéo précédente.
    private var ownSeekUntil = Date.distantPast
    private var jumpObserver: NSObjectProtocol?
    private var lastTick: (time: Double, at: Date)?

    private func pipSkipCheck(_ seconds: Double) {
        defer { lastTick = (seconds, Date()) }
        guard pipActive, items.count > 1, Date() > ownSeekUntil, let last = lastTick else { return }
        let elapsed = Date().timeIntervalSince(last.at) * Double(isPlaying ? max(rate, 0.1) : 0)
        let jump = seconds - last.time - elapsed
        guard abs(jump) >= 5, abs(jump) <= 35 else { return }
        ownSeekUntil = Date().addingTimeInterval(2)
        if jump > 0, hasNext {
            next()
        } else if jump < 0, hasPrevious {
            savePosition()
            index -= 1
            load()
        }
    }

    private var autoNextAllowed: Bool {
        autoNextEnabled && hasNext && !repeatOne && !cancelAutoNext && !sleepAtEnd && duration > 30
    }

    /// Lance le compte à rebours dans les 5 dernières secondes ; l'annule si on recule.
    /// Le compte est mené par une vraie horloge (5, 4, 3, 2, 1) : il ne reste plus jamais
    /// bloqué sur un chiffre quand la vidéo s'arrête un peu avant sa durée annoncée.
    private func updateCountdown() {
        guard autoNextAllowed else {
            stopCountdown()
            return
        }
        guard !waitingForNext else { return }
        let remaining = (duration - currentTime) / Double(max(rate, 0.25))
        if countdownTimer == nil {
            if remaining > 0.05 && remaining <= 5 && isPlaying {
                startCountdown(from: Int(ceil(remaining)))
            }
        } else if remaining > 5.5 {
            // On a reculé dans la vidéo : plus de compte à rebours.
            stopCountdown()
        }
    }

    private func startCountdown(from value: Int) {
        countdownTimer?.invalidate()
        nextCountdown = max(1, min(5, value))
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self, let count = self.nextCountdown else { return }
            if !self.waitingForNext && !self.isPlaying {
                // Vidéo finie sans notification d'AVPlayer : on continue quand même.
                if self.duration > 0 && self.duration - self.currentTime <= 1.5 {
                    self.waitingForNext = true
                } else {
                    return // en pause : le compte attend
                }
            }
            if count > 1 {
                self.nextCountdown = count - 1
            } else {
                self.stopCountdown()
                if self.hasNext && !self.cancelAutoNext { self.next() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func stopCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        waitingForNext = false
        if nextCountdown != nil { nextCountdown = nil }
    }
    var hasPrevious: Bool { index > 0 }

    func next() {
        guard hasNext else { return }
        savePosition()
        index += 1
        load()
    }

    func playEpisode(at target: Int) {
        guard items.indices.contains(target), target != index else { return }
        savePosition()
        index = target
        load()
    }

    func previous() {
        if currentTime > 5 || !hasPrevious {
            seek(to: 0)
            return
        }
        savePosition()
        index -= 1
        load()
    }

    /// Bouton « vidéo précédente » du lecteur : toujours la vidéo d'avant, à l'endroit où elle s'était arrêtée.
    func goBack() {
        guard hasPrevious else { return }
        savePosition()
        index -= 1
        load()
    }

    private func finished() {
        guard !waitingForNext else { return }
        if repeatOne {
            seek(to: 0)
            player.play()
            player.rate = rate
            return
        }
        if let done = current { SeriesStore.shared.markWatched(done.path) }
        forgetPosition()
        if sleepAtEnd {
            sleepAtEnd = false
            isPlaying = false
            notice = L("Minuterie : lecture arrêtée")
            return
        }
        let autoNext = UserDefaults.standard.object(forKey: "autoNextVideo") as? Bool ?? true
        if autoNext && hasNext && !cancelAutoNext {
            if countdownTimer != nil {
                // Le compte à rebours continue (2, 1…) puis l'épisode suivant démarre.
                waitingForNext = true
            } else if duration > 30 {
                waitingForNext = true
                startCountdown(from: 3)
            } else {
                index += 1
                load()
            }
        } else {
            isPlaying = false
        }
    }

    func close() {
        guard !closed else { return }
        CastCenter.shared.stop()
        stopCountdown()
        closed = true
        dismissedForPiP = false
        savePosition(leaving: true)
        if WatchParty.shared.active { WatchParty.shared.leave() }
        HandsFree.shared.stop()
        FlashGuard.shared.stop()
        if pip?.isPictureInPictureActive == true {
            pip?.stopPictureInPicture()
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        ScreenAwake.set(awakeKey, false)
        if VideoPlayerModel.active === self {
            VideoPlayerModel.active = nil
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Image claire derrière les sous-titres (neige, ciel, mur blanc) : un fond discret apparaît.
    @Published private(set) var brightBehindSubtitles = false
    private var lumaOutput: AVPlayerItemVideoOutput?
    private var lastLumaCheck = Date.distantPast

    /// Mesure, toutes les 1,5 s et seulement quand un sous-titre est affiché, la luminosité du bas de l'image.
    private func checkSubtitleContrast() {
        guard UserDefaults.standard.object(forKey: "subtitleAutoContrast") as? Bool ?? true,
              subtitleText != nil || secondSubtitleText != nil, isPlaying,
              Date().timeIntervalSince(lastLumaCheck) > 1.5,
              let output = lumaOutput, let item = player.currentItem else { return }
        lastLumaCheck = Date()
        let time = item.currentTime()
        guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPlaneCount(buffer) > 0, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 16, height > 16 else { return }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        // Bande du bas (là où se posent les sous-titres), 40 × 8 points.
        var total = 0
        var count = 0
        for row in 0..<8 {
            let y = height - 1 - (height * 22 / 100) * row / 8
            for column in 0..<40 {
                let x = width * (column * 2 + 1) / 80
                total += Int(pixels[y * stride + x])
                count += 1
            }
        }
        let mean = Double(total) / Double(max(count, 1))
        // Hystérésis : le fond n'apparaît et ne disparaît pas à chaque image.
        let bright = brightBehindSubtitles ? mean > 125 : mean > 160
        if bright != brightBehindSubtitles { brightBehindSubtitles = bright }
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        if seconds.isFinite {
            pipSkipCheck(seconds)
            currentTime = seconds
            followRecall(seconds)
        }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0,
           abs(itemDuration - duration) > 0.5 {
            duration = itemDuration
            updateNowPlaying()
        }
        if let size = player.currentItem?.presentationSize, size.width > 1, size.height > 1 {
            let aspect = size.width / size.height
            if abs(aspect - videoAspect) > 0.01 { videoAspect = aspect }
        }
        refreshSubtitle()
        checkSubtitleContrast()
        dubber.tick(time: currentTime, playing: isPlaying, player: player)
        updateCountdown()
        if isPlaying, let track = current { MySpace.shared.played(track, video: true) }
        if isPlaying && Date().timeIntervalSince(lastSave) > 10 {
            savePosition()
        }
    }

    // MARK: - Sous-titres et pistes

    @Published private(set) var syncingSubtitles = false
    @Published var syncMessage: String?

    /// Cale automatiquement les sous-titres sur la voix de la vidéo.
    func autoSyncSubtitles() {
        guard !syncingSubtitles, let path = current?.path, !cues.isEmpty else {
            if cues.isEmpty { syncMessage = L("Choisissez d'abord un fichier de sous-titres.") }
            return
        }
        syncingSubtitles = true
        syncMessage = nil
        let cues = self.cues
        Task { @MainActor [weak self] in
            let offset = await Task.detached(priority: .userInitiated) {
                await SubtitleSync.offset(video: URL(fileURLWithPath: path), cues: cues)
            }.value
            guard let self, self.current?.path == path else { return }
            self.syncingSubtitles = false
            if let offset {
                self.subtitleDelay = offset
                self.syncMessage = L("Sous-titres calés sur la voix : décalage de {value} s.", ["value": String(format: "%+.1f", offset)])
            } else {
                self.syncMessage = L("Pas de décalage fiable trouvé : les sous-titres semblent déjà bien calés, ou la voix est trop couverte par la musique.")
            }
        }
    }

    private func refreshSubtitle() {
        let at = currentTime - subtitleDelay
        let text: String?
        if selectedExternal != nil, !cues.isEmpty {
            text = SubtitleParser.text(at: at, in: cues)
        } else if selectedEmbedded != nil {
            text = embeddedText
        } else {
            text = nil
        }
        // Sous-titres bilingues : la deuxième langue a sa propre ligne et son propre style.
        var other = secondCues.isEmpty ? nil : SubtitleParser.text(at: at, in: secondCues)
        if other == text { other = nil }
        let shown = text.map(VideoPlayerModel.dialogue)
        // Mode apprentissage : pause automatique quand la réplique disparaît.
        if shown == nil, subtitleText != nil, isPlaying, recallStep == nil, UserDefaults.standard.bool(forKey: "pauseAfterCue") { pause() }
        if shown != subtitleText { subtitleText = shown }
        if other != secondSubtitleText { secondSubtitleText = other }
        var word: Range<Int>?
        if let shown, UserDefaults.standard.bool(forKey: "subtitleWordFollow"), selectedExternal != nil,
           let cue = SubtitleParser.cue(at: at, in: cues) {
            word = SubtitlePacing.spoken(SubtitleCue(start: cue.start, end: cue.end, text: shown), at: at)
        }
        if word != spokenWord { spokenWord = word }
    }

    /// Choisit (ou retire) la deuxième langue affichée en même temps.
    func selectSecondSubtitle(_ url: URL?) {
        secondSubtitle = url
        guard let url = url else {
            secondCues = []
            refreshSubtitle()
            return
        }
        let expected = current?.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let parsed = SubtitleParser.load(url)
            DispatchQueue.main.async {
                guard let self = self, self.current?.path == expected, self.secondSubtitle == url else { return }
                self.secondCues = parsed
                if parsed.isEmpty {
                    self.secondSubtitle = nil
                    self.notice = L("Ce fichier de sous-titres est vide ou illisible.")
                }
                self.refreshSubtitle()
            }
        }
    }

    func selectExternal(_ url: URL) {
        if let group = legibleGroup, let item = player.currentItem {
            item.select(nil, in: group)
        }
        selectedEmbedded = nil
        selectedExternal = url
        let expected = current?.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let parsed = SubtitleParser.load(url)
            DispatchQueue.main.async {
                guard let self = self, self.current?.path == expected, self.selectedExternal == url else { return }
                self.cues = parsed
                if parsed.isEmpty {
                    self.selectedExternal = nil
                    self.notice = L("Ce fichier de sous-titres est vide ou illisible.")
                }
                self.refreshSubtitle()
                self.sendSubtitlesToAirPlay()
            }
        }
    }

    func selectEmbedded(_ option: AVMediaSelectionOption) {
        guard let group = legibleGroup, let item = player.currentItem else { return }
        selectedExternal = nil
        cues = []
        subtitleText = nil
        secondSubtitleText = nil
        item.select(option, in: group)
        selectedEmbedded = option
        embeddedText = nil
        // Petit saut sur place : iOS envoie tout de suite la réplique de la nouvelle langue.
        player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Sous-titres intégrés (lecture par Cinevo)

    func legibleOutput(_ output: AVPlayerItemLegibleOutput,
                       didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers nativeSamples: [Any], forItemTime itemTime: CMTime) {
        let text = strings.map(\.string).joined(separator: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        embeddedText = text.isEmpty ? nil : text
        refreshSubtitle()
    }

    func subtitlesOff() {
        if let group = legibleGroup, let item = player.currentItem {
            item.select(nil, in: group)
        }
        embeddedText = nil
        selectedEmbedded = nil
        selectedExternal = nil
        cues = []
        secondCues = []
        secondSubtitle = nil
        subtitleText = nil
        secondSubtitleText = nil
    }

    func selectAudio(_ option: AVMediaSelectionOption) {
        guard let group = audibleGroup, let item = player.currentItem else { return }
        item.select(option, in: group)
        selectedAudio = option
    }

    /// Fichier .srt / .vtt choisi dans l'app Fichiers : copié à côté de la vidéo
    /// (il sera retrouvé tout seul la prochaine fois).
    /// `tag` (« es.ia », « fr.ia ») : nom stable pour les sous-titres faits par Cinevo. Le fichier
    /// s'appelle alors « Film.es.ia.srt », remplace l'ancien de même langue, et un double est
    /// rangé dans le dossier « Sous-titres » de l'app (visible dans l'app Fichiers).
    /// `video` : celle pour qui le fichier a été fait, si l'on est peut-être passé à une autre entre-temps.
    func importSubtitle(_ url: URL, tag: String? = nil, video: Track? = nil) {
        if let video, let tag, video.path != current?.path {
            let target = URL(fileURLWithPath: video.fileURL.deletingPathExtension().path + "." + tag + "." + url.pathExtension.lowercased())
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.copyItem(at: url, to: target)
            SubtitleLibrary.keep(url, video: video.fileURL, tag: tag)
            return
        }
        guard let track = current else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let ext = url.pathExtension.lowercased()
        guard subtitleExtensions.contains(ext) else {
            notice = L("Choisissez un fichier .srt, .vtt, .ass ou .ssa.")
            return
        }
        let base = track.fileURL.deletingPathExtension()
        var target = base.appendingPathExtension(ext)
        if let tag = tag {
            target = URL(fileURLWithPath: base.path + "." + tag + "." + ext)
            try? FileManager.default.removeItem(at: target)
            SubtitleLibrary.keep(url, video: track.fileURL, tag: tag)
        }
        var number = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = URL(fileURLWithPath: base.path + ".\(number)." + ext)
            number += 1
        }
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FaxelSubtitles", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let fallback = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            do {
                try FileManager.default.copyItem(at: url, to: fallback)
                target = fallback
            } catch {
                target = url
            }
        }
        externalSubtitles = SubtitleParser.siblings(of: track.fileURL)
        if target != url && !externalSubtitles.contains(target) {
            externalSubtitles.append(target)
        }
        selectExternal(target)
        notice = L("Sous-titres chargés.")
    }

    static func optionName(_ option: AVMediaSelectionOption) -> String {
        let display = option.displayName
        let base = display.isEmpty ? (option.extendedLanguageTag ?? L("Piste")) : display
        let cc = option.hasMediaCharacteristic(.transcribesSpokenDialogForAccessibility)
            || option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility)
        var name = cc && !base.contains("CC") && !base.contains("SDH") ? base + " CC" : base
        // Piste « forcée » : seulement les passages dans une autre langue (panneaux, dialogues étrangers).
        if option.hasMediaCharacteristic(.containsOnlyForcedSubtitles) || base.lowercased().contains("forced") {
            name = name.replacingOccurrences(of: " Forced", with: "").replacingOccurrences(of: " forced", with: "")
            name += " · " + L("passages étrangers seulement")
        }
        return name
    }

    // MARK: - Reprise de la lecture

    private static let positionsKey = "videoPositions"

    /// Début demandé pour la prochaine vidéo ouverte (recherche de réplique).
    static var pendingStart: (path: String, time: Double)?

    /// Vidéos commencées (chemin → seconde), pour « Continuer à regarder ».
    /// Positions gardées en mémoire : elles étaient relues dans les réglages pour chaque ligne
    /// de chaque liste (épisodes, films, accueil) à chaque affichage.
    private static var positionsMemory: [String: Double]?
    private static let positionsLock = NSLock()

    private static var positionsStore: [String: Double] {
        get {
            positionsLock.lock()
            defer { positionsLock.unlock() }
            if let memory = positionsMemory { return memory }
            let loaded = (UserDefaults.standard.dictionary(forKey: positionsKey) as? [String: Double]) ?? [:]
            positionsMemory = loaded
            return loaded
        }
        set {
            positionsLock.lock()
            positionsMemory = newValue
            positionsLock.unlock()
            UserDefaults.standard.set(newValue, forKey: positionsKey)
        }
    }

    static var allSavedPositions: [String: Double] { positionsStore }

    /// Position enregistrée d'une vidéo en cours de visionnage (nil si pas commencée ou terminée).
    static func savedPosition(forPath path: String) -> Double? {
        guard let value = positionsStore[path], value > 5 else { return nil }
        return value
    }

    private func savedPosition(_ track: Track) -> Double? {
        VideoPlayerModel.savedPosition(forPath: track.path)
    }

    /// `leaving` : pause ou fermeture (les autres appareils sont prévenus tout de suite).
    func savePosition(leaving: Bool = false) {
        lastSave = Date()
        guard let track = current, duration > 60 else { return }
        var positions = VideoPlayerModel.positionsStore
        // Pendant le rappel, l'endroit de l'arrêt ne bouge pas.
        let position = recallStep == nil ? currentTime : recallStop
        if position > 10 && position < duration - 15 {
            positions[track.path] = position
            rememberSeen(track.path, at: position)
            if openedAt == nil { tellDevices(track, position: position, now: leaving) }
        } else {
            positions.removeValue(forKey: track.path)
        }
        if positions.count > 300 {
            // Garde la vidéo en cours et les 199 premières trouvées (le dictionnaire n'a pas d'ordre).
            var kept = Dictionary(uniqueKeysWithValues: positions.prefix(199).map { ($0.key, $0.value) })
            if let value = positions[track.path] { kept[track.path] = value }
            positions = kept
        }
        VideoPlayerModel.positionsStore = positions
    }

    // MARK: - Reprise partout

    private func tellDevices(_ track: Track, position: Double, now: Bool) {
        let subtitles = selectedExternal.map { Self.language(of: $0) } ?? selectedEmbedded.map { $0.extendedLanguageTag ?? "" } ?? "off"
        DeviceLink.shared.mark(track.path, position: position, duration: duration, audio: selectedAudio?.extendedLanguageTag ?? "",
                               subtitles: subtitles, now: now)
    }

    /// « Film.fr.srt » → « fr ».
    private static func language(of file: URL) -> String {
        let parts = file.deletingPathExtension().lastPathComponent.split(separator: ".")
        guard parts.count > 1 else { return "" }
        return parts.dropFirst().map(String.init).last { $0.count == 2 || $0.count == 3 } ?? ""
    }

    /// Un autre appareil associé est allé ailleurs dans cette vidéo depuis la dernière fois : on continue là-bas.
    private func resumeFromElsewhere(_ track: Track) {
        let opened = currentTime
        DeviceLink.shared.newer(track.path, duration: duration, since: Self.lastSeen(track.path) ?? 0) { [weak self] mark in
            // On n'interrompt pas quelqu'un qui a déjà avancé, ou qui regarde le rappel.
            guard let self, let mark, self.current?.path == track.path, self.recallStep == nil, abs(self.currentTime - opened) < 8 else { return }
            if abs(mark.position - self.currentTime) > 5 {
                self.seek(to: mark.position > 10 ? mark.position : 0)
                self.recallOffered = false
                self.openedAt = nil
                if mark.position > 10 {
                    self.notice = L("Repris depuis « {name} » à {time}", ["name": mark.name, "time": Fmt.clock(mark.position)])
                }
            }
            // Les pistes de la vidéo sont connues un instant après l'ouverture.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.current?.path == track.path else { return }
                self.useLanguages(audio: mark.audio, subtitles: mark.subtitles)
            }
        }
    }

    private func useLanguages(audio: String, subtitles: String) {
        func same(_ tag: String?, _ wanted: String) -> Bool {
            guard let tag, !tag.isEmpty, !wanted.isEmpty else { return false }
            return tag.prefix(2).lowercased() == wanted.prefix(2).lowercased()
        }
        if !same(selectedAudio?.extendedLanguageTag, audio), let option = audioOptions.first(where: { same($0.extendedLanguageTag, audio) }) {
            selectAudio(option)
        }
        if subtitles == "off" {
            if hasSubtitles { subtitlesOff() }
        } else if let file = externalSubtitles.first(where: { same(Self.language(of: $0), subtitles) }) {
            if selectedExternal != file { selectExternal(file) }
        } else if !same(selectedEmbedded?.extendedLanguageTag, subtitles),
                  let option = embeddedSubtitles.first(where: { same($0.extendedLanguageTag, subtitles) }) {
            selectEmbedded(option)
        }
    }

    // MARK: - « Où en étais-je ? »

    private static let seenKey = "videoSeenDates"
    /// Le bouton est proposé (vidéo laissée depuis trois jours ou plus).
    @Published private(set) var recallOffered = false
    /// Passage en cours du rappel (nil : pas de rappel).
    @Published private(set) var recallStep: Int?
    private(set) var recallClips: [Recall.Clip] = []
    /// L'endroit de l'arrêt : le rappel y ramène toujours.
    private var recallStop = 0.0
    private var recallMoving = false
    private var openedAt: Double?

    static var recallEnabled: Bool { UserDefaults.standard.object(forKey: "recallOffer") as? Bool ?? true }

    private func resetRecall() {
        recallStep = nil
        recallOffered = false
        recallClips = []
        recallMoving = false
        openedAt = nil
    }

    /// La date ne change qu'après 30 s de film : ouvrir puis refermer ne compte pas comme regarder.
    private func rememberSeen(_ path: String, at position: Double) {
        if let openedAt, abs(position - openedAt) < 30 { return }
        openedAt = nil
        var dates = UserDefaults.standard.dictionary(forKey: Self.seenKey) as? [String: Double] ?? [:]
        dates[path] = Date().timeIntervalSince1970
        if dates.count > 300 {
            dates = Dictionary(uniqueKeysWithValues: dates.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(dates, forKey: Self.seenKey)
    }

    /// Dernière fois : notée par le lecteur, sinon dans l'historique ; inconnue, rien n'est proposé.
    private static func lastSeen(_ path: String) -> Double? {
        if let date = (UserDefaults.standard.dictionary(forKey: seenKey) as? [String: Double])?[path] { return date }
        return MySpace.shared.journal.events.first { $0.path == path }.map { $0.start + $0.seconds }
    }

    private func prepareRecall(_ track: Track, stop: Double) {
        openedAt = stop
        guard Self.recallEnabled, Recall.due(lastSeen: Self.lastSeen(track.path), now: Date().timeIntervalSince1970) else { return }
        let files = externalSubtitles, delay = subtitleDelay, url = track.fileURL, path = track.path
        Task.detached(priority: .utility) { [weak self] in
            var lines: [Recall.Line] = []
            for file in files where lines.isEmpty {
                lines = SubtitleParser.load(file).map { Recall.Line(start: $0.start + delay, end: $0.end + delay, letters: Recall.spoken($0.text)) }
            }
            let clips = Recall.plan(stop: stop, lines: lines.sorted { $0.start < $1.start }, chapters: SceneScan.saved(url).map(\.start))
            guard !clips.isEmpty else { return }
            await self?.offerRecall(clips, path: path, stop: stop)
        }
    }

    @MainActor private func offerRecall(_ clips: [Recall.Clip], path: String, stop: Double) {
        guard current?.path == path, openedAt == stop else { return }
        recallClips = clips
        recallStop = stop
        recallOffered = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.current?.path == path, self.recallStep == nil else { return }
            self.recallOffered = false
        }
    }

    func startRecall() {
        guard recallOffered, !recallClips.isEmpty else { return }
        recallOffered = false
        showRecall(0)
        play()
    }

    /// Fin du rappel, ou « Passer le rappel » : retour à l'endroit de l'arrêt.
    func endRecall() {
        guard recallStep != nil else { return }
        recallStep = nil
        jump(to: recallStop)
        notice = L("Vous en étiez ici.")
    }

    private func showRecall(_ step: Int) {
        recallStep = step
        recallMoving = true
        jump(to: recallClips[step].start) { [weak self] in self?.recallMoving = false }
    }

    private func followRecall(_ seconds: Double) {
        guard let step = recallStep, !recallMoving, recallClips.indices.contains(step), seconds >= recallClips[step].end else { return }
        moveRecall(to: step + 1)
    }

    private func moveRecall(to step: Int) {
        if step < recallClips.count { showRecall(step) } else { endRecall() }
    }

    private func forgetPosition() {
        guard let track = current else { return }
        tellDevices(track, position: 0, now: true)
        var positions = VideoPlayerModel.positionsStore
        positions.removeValue(forKey: track.path)
        VideoPlayerModel.positionsStore = positions
    }

    // MARK: - Image dans l'image

    /// Surface affichée en ce moment (l'Image dans l'image s'y rattache).
    private weak var inlineLayer: AVPlayerLayer?
    /// L'Image dans l'image a été lancée avec le bouton (et non en quittant l'app).
    private var userStartedPiP = false
    /// L'écran plein écran a été refermé pour laisser voir l'app derrière la mini-fenêtre.
    private var dismissedForPiP = false

    /// Écouter l'écran éteint : quand l'app passe en arrière-plan, on détache l'image
    /// du lecteur (iOS coupe sinon la lecture) et le son continue. Au retour, on rattache.
    private var detachedLayer: AVPlayerLayer?

    static var backgroundAudio: Bool {
        UserDefaults.standard.object(forKey: "backgroundAudio") as? Bool ?? true
    }

    @objc private func appWentToBackground() {
        HandsFree.shared.stop()
        FlashGuard.shared.stop()
        guard VideoPlayerModel.backgroundAudio, isPlaying else { return }
        // L'Image dans l'image démarre juste après le passage en arrière-plan : on laisse
        // un instant pour le savoir, sinon on lui retirerait la vidéo sous les pieds.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self, VideoPlayerModel.backgroundAudio, self.isPlaying,
                  !self.pipActive, self.pip?.isPictureInPictureActive != true,
                  UIApplication.shared.applicationState != .active,
                  let layer = self.inlineLayer, layer.player != nil else { return }
            self.detachedLayer = layer
            layer.player = nil
            self.player.play()
        }
    }

    @objc private func appCameBack() {
        if HandsFree.isOn, !closed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if let self, !self.closed { HandsFree.shared.start(self) }
            }
        }
        if FlashGuard.isOn, !closed, let track = current { FlashGuard.shared.start(track.fileURL, from: currentTime) }
        guard let layer = detachedLayer else { return }
        detachedLayer = nil
        // Pendant l'Image dans l'image, c'est elle qui tient la vidéo : on ne touche à rien.
        guard pip?.isPictureInPictureActive != true, !pipActive else { return }
        layer.player = player
        attach(layer)
        // La lecture doit repartir exactement où elle en était.
        if isPlaying { player.play() }
    }

    func attach(_ layer: AVPlayerLayer) {
        inlineLayer = layer
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        if let current = pip {
            // Déjà relié à cette surface, ou la mini-fenêtre est ouverte : on rattache plus tard.
            if current.playerLayer === layer || current.isPictureInPictureActive { return }
        }
        pipObserver = nil
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
        controller?.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
        pipObserver = controller?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] pip, _ in
            let possible = pip.isPictureInPicturePossible
            DispatchQueue.main.async { self?.pipPossible = possible }
        }
    }

    func togglePictureInPicture() {
        guard let pip = pip else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            userStartedPiP = true
            pip.startPictureInPicture()
        }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        pipActive = true
        // En image dans l'image, nos sous-titres ne sont pas visibles : iOS les dessine lui-même.
        legibleOutput?.suppressesPlayerRendering = false
        // L'écoute écran éteint ne doit pas interférer avec la mini-fenêtre.
        if let layer = detachedLayer {
            detachedLayer = nil
            if layer.player == nil { layer.player = player }
        }
        // Bouton touché dans l'app : on referme le plein écran pour voir l'app derrière.
        // En quittant l'app (lancement automatique), on garde l'écran tel quel pour le retour.
        if userStartedPiP && UIApplication.shared.applicationState == .active {
            dismissedForPiP = true
            onPictureInPictureStart?()
        }
        userStartedPiP = false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        userStartedPiP = false
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        pipActive = false
        legibleOutput?.suppressesPlayerRendering = true
        if dismissedForPiP {
            // Mini-fenêtre fermée avec la croix : la vidéo s'arrête vraiment.
            dismissedForPiP = false
            close()
            return
        }
        // Rattache l'Image dans l'image à la surface affichée (sinon elle ne se relance plus).
        if let layer = inlineLayer {
            if layer.player == nil { layer.player = player }
            if pip?.playerLayer !== layer { attach(layer) }
        }
        detachedLayer = nil
        // Retour au grand format : la vidéo continue au lieu de s'arrêter.
        if isPlaying, player.rate == 0 { player.play() }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        if dismissedForPiP {
            dismissedForPiP = false
            onPictureInPictureRestore?()
        }
        completionHandler(true)
    }

    // MARK: - Écran verrouillé

    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkPath = ""

    /// Miniature de la vidéo (celle de la bibliothèque, sinon une image prise à 3 s).
    private func loadNowPlayingArtwork(for track: Track) {
        guard nowPlayingArtworkPath != track.path else { return }
        nowPlayingArtworkPath = track.path
        nowPlayingArtwork = nil
        let link = MediaLibrary.shared.artwork(track)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var image: UIImage?
            if let link, let url = URL(string: link), url.isFileURL { image = UIImage(contentsOfFile: url.path) }
            if image == nil {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: track.fileURL))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 600, height: 600)
                if let frame = try? generator.copyCGImage(at: CMTime(seconds: 3, preferredTimescale: 600), actualTime: nil) {
                    image = UIImage(cgImage: frame)
                }
            }
            guard let image else { return }
            DispatchQueue.main.async {
                guard let self, self.current?.path == track.path else { return }
                self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlaying()
            }
        }
    }

    func updateNowPlaying() {
        guard VideoPlayerModel.active === self, let track = current else { return }
        MPRemoteCommandCenter.shared().likeCommand.isEnabled = false
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: MediaLibrary.shared.title(track),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if !track.uploader.isEmpty {
            info[MPMediaItemPropertyArtist] = track.uploader
        }
        // Image de la vidéo sur l'écran verrouillé, le Centre de contrôle et l'encoche.
        if let nowPlayingArtwork, nowPlayingArtworkPath == track.path {
            info[MPMediaItemPropertyArtwork] = nowPlayingArtwork
        } else {
            loadNowPlayingArtwork(for: track)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }
}

/// Luminosité de l'écran et volume (gestes du lecteur vidéo).
enum DeviceControls {
    static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }

    static var brightness: CGFloat {
        get { screen?.brightness ?? 0.5 }
        set { screen?.brightness = min(1, max(0, newValue)) }
    }

    /// Vue du volume d'iOS (invisible) : son curseur règle le volume du téléphone.
    static weak var volumeView: MPVolumeView?

    /// Le curseur est créé par iOS un peu après l'affichage : on le cherche à chaque fois.
    static var volumeSlider: UISlider? {
        func find(_ view: UIView) -> UISlider? {
            if let slider = view as? UISlider { return slider }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return volumeView.flatMap { find($0) }
    }

    /// Dernière valeur demandée (le curseur d'iOS met un instant à suivre).
    private static var wanted: Float?

    static var volume: Float {
        get { wanted ?? volumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume }
        set {
            let value = min(1, max(0, newValue))
            wanted = value
            if let slider = volumeSlider {
                // Volume du téléphone (comme les boutons latéraux).
                slider.setValue(value, animated: false)
                slider.sendActions(for: .valueChanged)
                slider.sendActions(for: .touchUpInside)
                VideoPlayerModel.active?.player.volume = 1
            } else {
                // Secours : volume de la vidéo elle-même.
                VideoPlayerModel.active?.player.volume = value
            }
        }
    }

    /// Fin du geste : on relit le vrai volume au prochain geste.
    static func endVolumeGesture() {
        wanted = nil
    }
}

/// Réglage du volume système sans afficher le bandeau d'iOS.
struct HiddenVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        // Presque invisible mais bien « affichée » : sinon iOS ignore les changements de volume
        // et montre son propre bandeau.
        view.alpha = 0.011
        view.isUserInteractionEnabled = false
        DeviceControls.volumeView = view
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        DeviceControls.volumeView = uiView
    }
}

/// Surface d'affichage de la vidéo (AVPlayerLayer).
final class PlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}

struct VideoSurface: UIViewRepresentable {
    let video: VideoPlayerModel
    let fill: Bool

    func makeUIView(context: Context) -> PlayerSurface {
        let view = PlayerSurface()
        view.backgroundColor = .black
        view.playerLayer.player = video.player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        video.attach(view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerSurface, context: Context) {
        // SwiftUI peut reconstruire la surface après un changement d'écran ou
        // de piste. Réattacher explicitement le lecteur évite une couche noire
        // qui conserverait l'ancien player alors que le son continue.
        if uiView.playerLayer.player !== video.player {
            uiView.playerLayer.player = video.player
            video.attach(uiView.playerLayer)
        }
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != gravity {
            uiView.playerLayer.videoGravity = gravity
        }
    }
}
