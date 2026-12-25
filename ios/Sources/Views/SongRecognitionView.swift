import Accelerate
import AVFoundation
import Speech
import SwiftUI

/// Un morceau reconnu (gardé dans l'historique).
struct RecognizedSong: Codable, Identifiable, Equatable {
    var id: String { title + "|" + artist }
    let title: String
    let artist: String
    let artwork: String?
    let genre: String?
    let appleMusic: String?
    let date: Date
    /// D'où vient l'écoute : micro, ou titre de la vidéo analysée.
    let source: String?
    /// Trouvé dans la bibliothèque de Cinevo (empreinte sonore), et à quel moment du morceau.
    var inLibrary: Bool? = nil
    var position: Double? = nil
    /// Fichier de la bibliothèque (`SoundLibrary.key`), pour le lire d'un geste.
    var file: String? = nil
}

/// Historique des morceaux reconnus (les plus récents d'abord, 200 au plus).
final class RecognitionHistory: ObservableObject {
    static let shared = RecognitionHistory()
    @Published private(set) var songs: [RecognizedSong] = []
    private let key = "recognizedSongs.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([RecognizedSong].self, from: data) {
            songs = saved
        }
    }

    func add(_ song: RecognizedSong) {
        songs.removeAll { $0.id == song.id }
        songs.insert(song, at: 0)
        if songs.count > 200 { songs.removeLast(songs.count - 200) }
        save()
    }

    func remove(_ song: RecognizedSong) {
        songs.removeAll { $0.id == song.id }
        save()
    }

    func clear() {
        songs = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(songs) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Son du micro, rempli par le fil audio et lu par la recherche. On garde 16 s au plus.
private final class MicrophoneBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var received = 0
    private var peak: Float = 0
    private let keep = Fingerprint.rate * 16

    func append(_ sound: UnsafeBufferPointer<Float>) {
        var top: Float = 0
        if let start = sound.baseAddress { vDSP_maxmgv(start, 1, &top, vDSP_Length(sound.count)) }
        lock.lock()
        defer { lock.unlock() }
        samples.append(contentsOf: sound)
        received += sound.count
        peak = max(peak, top)
        // Coupé par paquets : moins de copies que d'enlever un peu à chaque fois.
        if samples.count > keep * 2 { samples.removeFirst(samples.count - keep) }
    }

    /// Les `seconds` dernières secondes, et l'instant de l'écoute où elles commencent.
    func last(seconds: Int) -> (samples: [Float], start: Double) {
        lock.lock()
        defer { lock.unlock() }
        let window = Array(samples.suffix(Fingerprint.rate * seconds))
        return (window, Double(received - window.count) / Double(Fingerprint.rate))
    }

    /// Niveau le plus fort depuis la dernière lecture.
    func level() -> Float {
        lock.lock()
        defer { lock.unlock() }
        defer { peak = 0 }
        return peak
    }
}

/// Reconnaissance d'un morceau :
/// 1. l'empreinte de l'extrait est comparée à celles de votre bibliothèque (hors ligne, en quelques secondes) ;
/// 2. sinon, Cinevo passe la main à la reconnaissance intégrée de l'iPhone (`PhoneRecognition`) ;
/// 3. sans elle, les paroles entendues sont transcrites sur l'iPhone puis cherchées en ligne.
@MainActor
final class SongRecognizer: ObservableObject {
    enum State: Equatable {
        case idle, listening, analysing, asking, found, lyrics, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var current: RecognizedSong?
    /// Écoute continue : chaque nouveau morceau entendu rejoint l'historique.
    @Published private(set) var continuous = false
    /// Paroles entendues (transcription sur l'iPhone).
    @Published private(set) var heard = ""
    /// Morceaux trouvés en ligne d'après les paroles.
    @Published private(set) var candidates: [WebResult] = []
    @Published private(set) var searching = false
    /// Niveau du micro (0…1), pour l'animation.
    @Published private(set) var level: Float = 0

    weak var model: AppModel?

    /// Recréé à chaque écoute : le micro peut avoir changé (écouteurs branchés ou retirés).
    private var audio = AVAudioEngine()
    private var sound = MicrophoneBuffer()
    private var loop: Task<Void, Never>?
    private var speechRequest: SFSpeechAudioBufferRecognitionRequest?
    private var speechTask: SFSpeechRecognitionTask?
    private var running = false

    private static let notFound = L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez.")

    /// `heard` : durée de l'extrait, pour afficher où en est le morceau maintenant.
    private func found(_ match: SoundStore.Found, heard: Double, source: String?) {
        let parts = match.entry.title.components(separatedBy: " - ")
        let artist = parts.count > 1 ? parts[0].trimmingCharacters(in: .whitespaces) : ""
        let title = parts.count > 1 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : match.entry.title
        let artwork = match.entry.thumbnail.flatMap { $0.hasPrefix("http") ? $0 : nil }
        let song = RecognizedSong(title: title, artist: artist, artwork: artwork, genre: nil, appleMusic: nil,
                                  date: Date(), source: source, inLibrary: true, position: max(0, match.position + heard), file: match.entry.path)
        if continuous, song.id == current?.id { return }
        current = song
        state = .found
        RecognitionHistory.shared.add(song)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: Micro

    func listen(continuous: Bool = false) {
        guard !running else { return }
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else {
                    self.state = .failed(L("Autorisez le micro dans Réglages › Cinevo pour reconnaître un morceau."))
                    return
                }
                SFSpeechRecognizer.requestAuthorization { status in
                    Task { @MainActor in self.start(continuous: continuous, lyrics: status == .authorized) }
                }
            }
        }
    }

    private func start(continuous: Bool, lyrics: Bool) {
        guard !running else { return }
        self.continuous = continuous
        current = continuous ? current : nil
        heard = ""
        candidates = []
        sound = MicrophoneBuffer()
        audio = AVAudioEngine()
        let session = AVAudioSession.sharedInstance()
        do {
            // « measurement » : le micro brut, sans les corrections prévues pour la voix, qui abîment la musique.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            state = .failed(L("Le micro n'est pas disponible."))
            return
        }
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Fingerprint.rate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: target) else {
            state = .failed(L("Le micro n'est pas disponible."))
            return
        }
        // Paroles : transcription sur l'iPhone, en même temps que l'empreinte (pas en écoute continue).
        if lyrics, !continuous, let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(), recognizer.isAvailable {
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            speechRequest = request
            speechTask = recognizer.recognitionTask(with: request) { [weak self] result, _ in
                guard let text = result?.bestTranscription.formattedString, !text.isEmpty else { return }
                Task { @MainActor in self?.heard = text }
            }
        }
        let request = speechRequest
        let sound = self.sound
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            request?.append(buffer)
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / format.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var given = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let channel = out.floatChannelData?[0] else { return }
            sound.append(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        }
        audio.prepare()
        do { try audio.start() } catch {
            input.removeTap(onBus: 0)
            state = .failed(L("Le micro n'est pas disponible."))
            return
        }
        running = true
        state = .listening
        UIApplication.shared.isIdleTimerDisabled = true
        loop = Task { @MainActor [weak self] in
            await self?.matchLoop()
        }
    }

    /// Compare l'extrait à la bibliothèque, dès 3 s d'écoute puis en continu.
    private func matchLoop() async {
        let library = SoundLibrary.shared
        let phone = PhoneRecognition.shared
        let handOver = !continuous && phone.ready && phone.automatic
        // Inutile de faire attendre si l'iPhone peut répondre et que la bibliothèque est vide.
        let patience: Double = handOver ? (library.count == 0 ? 0 : 9) : 15
        let began = Date()
        var confirmation = Fingerprint.Confirmation()
        var nextTry = Date().addingTimeInterval(3)
        while running, !Task.isCancelled {
            if patience > 0 { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard running, !Task.isCancelled else { return }
            level = min(1, sound.level() * 4)
            if Date() >= nextTry, patience > 0 {
                let (window, start) = sound.last(seconds: 12)
                if let match = await library.find(window), running,
                   confirmation.accepts(number: match.entry.number, score: match.score, position: match.position, heard: start) {
                    found(match, heard: Double(window.count) / Double(Fingerprint.rate), source: nil)
                    if !continuous {
                        finishCapture()
                        return
                    }
                    state = .listening
                }
                nextTry = Date().addingTimeInterval(continuous ? 3 : 1.2)
            }
            if !continuous, Date().timeIntervalSince(began) >= patience {
                finishCapture()
                if handOver { askPhone() } else { lookUpLyrics() }
                return
            }
        }
    }

    // MARK: Reconnaissance de l'iPhone

    /// Passe la main à l'app Raccourcis. La réponse arrive dans `receive`.
    func askPhone() {
        loop?.cancel()
        finishCapture()
        continuous = false
        heard = ""
        candidates = []
        state = .asking
        PhoneRecognition.shared.ask()
    }

    /// Réponse de l'iPhone : on complète avec la pochette et l'artiste, puis on propose les versions en ligne.
    func receive(_ answer: PhoneRecognition.Answer) {
        loop?.cancel()
        finishCapture()
        switch answer {
        case .cancelled:
            state = .idle
        case .failed(let message):
            state = .failed(message.isEmpty ? L("L'iPhone n'a pas reconnu ce morceau.") : message)
        case .song(let text):
            state = .analysing
            loop = Task { @MainActor in
                let song = await Self.complete(text)
                current = song
                state = .found
                RecognitionHistory.shared.add(song)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                heard = ""
                searching = true
                model?.searchSongs([song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " ")) { [weak self] results in
                    self?.searching = false
                    self?.candidates = results
                }
            }
        }
    }

    /// Titre exact, artiste, pochette et genre, d'après le catalogue public d'iTunes (le même que pour les pochettes).
    private static func complete(_ text: SongText) async -> RecognizedSong {
        let plain = RecognizedSong(title: text.title.isEmpty ? text.query : text.title, artist: text.artist, artwork: nil, genre: nil,
                                   appleMusic: nil, date: Date(), source: "iPhone")
        var link = URLComponents(string: "https://itunes.apple.com/" + (text.appleID != nil ? "lookup" : "search"))
        link?.queryItems = text.appleID.map { [URLQueryItem(name: "id", value: $0)] }
            ?? [URLQueryItem(name: "media", value: "music"), URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "limit", value: "5"), URLQueryItem(name: "term", value: text.query)]
        guard let url = link?.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return plain }
        func simple(_ value: String) -> String {
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
        }
        // Seulement si c'est bien le même titre : mieux vaut pas de pochette qu'une mauvaise.
        let wanted = simple(text.title)
        guard let best = results.first(where: { result in
            guard let title = result["trackName"] as? String else { return false }
            let name = simple(title)
            return text.appleID != nil || (!name.isEmpty && (name.hasPrefix(wanted) || wanted.hasPrefix(name)))
        }) else { return plain }
        // Titre seul : plusieurs artistes peuvent le chanter, on ne devine pas lequel.
        let artist = text.artist.isEmpty && text.appleID == nil ? "" : best["artistName"] as? String ?? text.artist
        guard !artist.isEmpty else { return plain }
        return RecognizedSong(title: best["trackName"] as? String ?? plain.title, artist: artist,
                              artwork: (best["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "600x600"),
                              genre: best["primaryGenreName"] as? String, appleMusic: best["trackViewUrl"] as? String,
                              date: Date(), source: "iPhone")
    }

    /// Pas d'empreinte connue : on cherche en ligne d'après les paroles entendues.
    private func lookUpLyrics() {
        let words = heard.split(separator: " ")
        guard words.count >= 3, let model else {
            let library = SoundLibrary.shared
            state = .failed(library.count < library.wanted
                ? L("Morceau non reconnu. Cinevo connaît {count} de vos {total} morceaux pour l'instant : laissez cette page ouverte, puis réessayez.",
                    ["count": "\(library.count)", "total": "\(library.wanted)"])
                : Self.notFound)
            return
        }
        state = .lyrics
        searching = true
        let query = words.suffix(14).joined(separator: " ") + " lyrics"
        model.searchSongs(query) { [weak self] results in
            guard let self else { return }
            self.searching = false
            self.candidates = results
            if results.isEmpty { self.state = .failed(Self.notFound) }
        }
    }

    private func finishCapture() {
        guard running else { return }
        running = false
        audio.inputNode.removeTap(onBus: 0)
        audio.stop()
        speechRequest?.endAudio()
        speechRequest = nil
        let task = speechTask
        speechTask = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { task?.cancel() }
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
    }

    // MARK: Son d'une vidéo (sans micro)

    /// Reconnaît la musique d'un fichier, autour de `time` (14 s analysées).
    func identify(file url: URL, at time: Double, title: String) {
        state = .analysing
        heard = ""
        candidates = []
        loop?.cancel()
        loop = Task { @MainActor in
            guard let window = try? await SoundPrint.samples(of: url, start: max(0, time - 2), seconds: 14), window.count > Fingerprint.rate * 3 else {
                state = .failed(L("Impossible de lire le son de cette vidéo."))
                return
            }
            if let match = await SoundLibrary.shared.find(window) {
                found(match, heard: 0, source: title)
                return
            }
            heard = await Self.transcribe(window)
            if heard.split(separator: " ").count >= 3 {
                lookUpLyrics()
            } else {
                state = .failed(L("Aucun morceau de votre bibliothèque ni parole reconnue à cet endroit de la vidéo."))
            }
        }
    }

    /// Transcrit un extrait (mono 16 kHz) sur l'iPhone ; chaîne vide si impossible.
    private static func transcribe(_ samples: [Float]) async -> String {
        guard await withCheckedContinuation({ (done: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }), let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(), recognizer.isAvailable,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Fingerprint.rate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return "" }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.assign(from: $0.baseAddress!, count: samples.count) }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        request.append(buffer)
        request.endAudio()
        return await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            var finished = false
            let lock = NSLock()
            func finish(_ text: String) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                done.resume(returning: text)
            }
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal { finish(result.bestTranscription.formattedString) }
                else if error != nil { finish(result?.bestTranscription.formattedString ?? "") }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                task.cancel()
                finish("")
            }
        }
    }

    /// Retour dans Cinevo sans réponse de l'app Raccourcis.
    func gaveUp() {
        guard state == .asking else { return }
        state = .failed(L("Pas de réponse de l'app Raccourcis. Vérifiez que le raccourci s'appelle bien {name}.", ["name": PhoneRecognition.shortcut]))
    }

    func stop() {
        loop?.cancel()
        loop = nil
        finishCapture()
        continuous = false
        if state == .listening || state == .analysing || state == .asking { state = current == nil ? .idle : .found }
    }
}

/// Anneaux qui s'élargissent pendant l'écoute.
private struct ListeningRings: View {
    let active: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            ForEach(0..<3) { ring in
                Circle()
                    .stroke(Color.brand.opacity(0.35), lineWidth: 2)
                    .scaleEffect(pulse ? 1.9 : 1)
                    .opacity(pulse ? 0 : 0.9)
                    .animation(active ? .easeOut(duration: 2.1).repeatForever(autoreverses: false).delay(Double(ring) * 0.7) : .default,
                               value: pulse)
            }
        }
        .onAppear { pulse = active }
        .onChange(of: active) { pulse = $0 }
    }
}

struct SongRecognitionView: View {
    /// Vidéo à analyser (son du fichier, sans micro) ; nil = écoute au micro.
    var video: (url: URL, time: Double, title: String)?

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var recognizer = SongRecognizer()
    @ObservedObject private var history = RecognitionHistory.shared
    @ObservedObject private var library = SoundLibrary.shared
    @ObservedObject private var phone = PhoneRecognition.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var manual = ""
    @State private var working = false

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                    .listRowBackground(Color.clear)

                if let song = recognizer.current, recognizer.state == .found || recognizer.continuous {
                    Section { resultCard(song) }
                }

                if !recognizer.continuous { phoneSection }

                Section {
                    TextField(L("Ou tapez le titre et l'artiste"), text: $manual)
                        .submitLabel(.search)
                    HStack {
                        downloadButton(L("Son"), icon: "music.note", query: manual, media: "audio", name: manual)
                        downloadButton(L("Clip"), icon: "film", query: manual, media: "video", name: manual)
                    }
                    .disabled(manual.trimmingCharacters(in: .whitespaces).count < 2)
                } footer: {
                    Text(L("Cherche le titre en ligne et le télécharge, nommé « Artiste - Titre »."))
                }

                if recognizer.state == .lyrics || recognizer.searching || !recognizer.candidates.isEmpty {
                    Section {
                        if recognizer.searching {
                            HStack {
                                ProgressView()
                                Text(recognizer.heard.isEmpty ? L("Recherche en ligne…") : L("Recherche d'après les paroles…"))
                                    .foregroundColor(.secondary)
                            }
                        }
                        ForEach(recognizer.candidates) { result in
                            candidateRow(result)
                        }
                    } header: {
                        Text(recognizer.heard.isEmpty ? L("Trouvé en ligne") : L("D'après les paroles entendues"))
                    } footer: {
                        if !recognizer.heard.isEmpty { Text("« " + recognizer.heard + " »").italic() }
                    }
                }

                Section {
                    librarySection
                } header: {
                    Text(L("Bibliothèque sonore"))
                } footer: {
                    Text(L("Chaque morceau de Cinevo est écouté une fois, peu à peu, sur l'iPhone. Ensuite il est reconnu en quelques secondes, même sans Internet. Gardez cette page ouverte pour aller plus vite."))
                }

                if !history.songs.isEmpty {
                    Section {
                        ForEach(history.songs) { song in
                            historyRow(song)
                        }
                        .onDelete { offsets in offsets.map { history.songs[$0] }.forEach(history.remove) }
                        Button {
                            downloadAll()
                        } label: {
                            Label(L("Tout télécharger (son)"), systemImage: "arrow.down.circle.fill")
                        }
                        .disabled(working)
                    } header: {
                        Text(L("Morceaux reconnus"))
                    }
                }
            }
            .navigationTitle(L("Reconnaître un morceau"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) {
                        recognizer.stop()
                        dismiss()
                    }
                }
            }
            .onAppear {
                recognizer.model = model
                phone.screenOpen = true
                library.setUrgent(true)
                library.refresh(with: model.songs + model.videos)
                if let answer = phone.answer {
                    // Cinevo a été rouvert par la réponse de l'iPhone.
                    phone.answer = nil
                    recognizer.receive(answer)
                } else if let video { recognizer.identify(file: video.url, at: video.time, title: video.title) } else { recognizer.listen() }
            }
            .onChange(of: phone.answer) { answer in
                guard let answer else { return }
                phone.answer = nil
                recognizer.receive(answer)
            }
            .onChange(of: scenePhase) { phase in
                // Revenu à la main, sans réponse : le raccourci n'existe pas, ou a été fermé.
                guard phase == .active, recognizer.state == .asking else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { recognizer.gaveUp() }
            }
            .onDisappear {
                recognizer.stop()
                phone.screenOpen = false
                library.setUrgent(false)
            }
        }
    }

    // MARK: En-tête

    private var busy: Bool { [.listening, .analysing, .asking].contains(recognizer.state) }

    // MARK: Reconnaissance de l'iPhone

    @ViewBuilder
    private var phoneSection: some View {
        Section {
            if phone.ready {
                Button { recognizer.askPhone() } label: {
                    Label(L("Demander à l'iPhone"), systemImage: "iphone.radiowaves.left.and.right")
                }
                .disabled(recognizer.state == .asking)
                Toggle(L("Demander tout seul si Cinevo ne trouve pas"), isOn: $phone.automatic).tint(.brand)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label(L("Reconnaître aussi les morceaux que vous n'avez pas"), systemImage: "sparkles")
                        .font(.ui(size: 16, weight: .bold))
                    Text(L("Cinevo utilise la reconnaissance intégrée de l'iPhone, gratuite et sans limite, à travers l'app Raccourcis. À préparer une seule fois :"))
                        .font(.ui(size: 13)).foregroundColor(.secondary)
                    step(1, L("Touchez « Créer le raccourci », puis cherchez et ajoutez l'action « Reconnaître la musique »."))
                    step(2, L("En haut, touchez le nom du raccourci, puis « Renommer » : collez le nom {name}, déjà copié. Touchez OK.", ["name": PhoneRecognition.shortcut]))
                    step(3, L("Revenez ici et touchez « Essayer »."))
                    HStack(spacing: 10) {
                        Button(L("Créer le raccourci")) { phone.create() }.buttonStyle(.borderedProminent)
                        Button(L("Essayer")) { recognizer.askPhone() }.buttonStyle(.bordered)
                    }
                    .font(.ui(size: 15, weight: .semibold))
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text(L("Tous les autres morceaux"))
        } footer: {
            if phone.ready { Text(L("L'app Raccourcis s'ouvre, écoute quelques secondes, puis le titre revient dans Cinevo.")) }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.ui(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.brand))
            Text(text).font(.ui(size: 14)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var header: some View {
        VStack(spacing: 16) {
            Button {
                if busy { recognizer.stop() } else if let video {
                    recognizer.identify(file: video.url, at: video.time, title: video.title)
                } else {
                    recognizer.listen()
                }
            } label: {
                ZStack {
                    ListeningRings(active: busy).frame(width: 130, height: 130)
                    Circle()
                        .fill(LinearGradient(colors: [Color.brand, Color.blue, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 130, height: 130)
                        .shadow(color: Color.brand.opacity(0.5), radius: busy ? 24 : 10)
                    Image(systemName: video != nil ? "film.stack" : (busy ? "waveform" : "waveform.circle.fill"))
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundColor(.white)
                        .symbolEffectIfAvailable(busy)
                }
                .frame(width: 220, height: 220)
            }
            .buttonStyle(.plain)
            Text(statusText)
                .font(.ui(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundColor(isFailure ? .orange : .primary)
            if video == nil {
                Toggle(isOn: Binding(get: { recognizer.continuous }, set: { on in
                    recognizer.stop()
                    if on { recognizer.listen(continuous: true) }
                })) {
                    Label(L("Écoute continue"), systemImage: "infinity")
                }
                .tint(.brand)
                Text(L("Chaque morceau qui passe (soirée, radio, café) rejoint la liste ci-dessous, prêt à télécharger."))
                    .font(.ui(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var isFailure: Bool {
        if case .failed = recognizer.state { return true }
        return false
    }

    private var statusText: String {
        switch recognizer.state {
        case .idle: return video != nil ? L("Touchez pour reconnaître la musique de la vidéo") : L("Touchez pour écouter le morceau qui passe")
        case .listening: return recognizer.continuous ? L("Écoute continue…") : L("Écoute en cours…")
        case .analysing: return video != nil ? L("Analyse du son de la vidéo…") : L("Recherche en ligne…")
        case .asking: return L("L'iPhone écoute, dans l'app Raccourcis…")
        case .found: return L("Morceau reconnu !")
        case .lyrics: return L("Pas dans votre bibliothèque : voici ce que les paroles donnent en ligne.")
        case .failed(let message): return message
        }
    }

    // MARK: Résultat

    private func resultCard(_ song: RecognizedSong) -> some View {
        VStack(spacing: 14) {
            AsyncImage(url: song.artwork.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 18).fill(Color(.tertiarySystemFill))
                    .overlay(Image(systemName: "music.note").font(.largeTitle).foregroundColor(.secondary))
            }
            .frame(width: 200, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
            VStack(spacing: 4) {
                Text(song.title).font(.ui(size: 22, weight: .bold)).multilineTextAlignment(.center)
                if !song.artist.isEmpty { Text(song.artist).font(.ui(size: 16)).foregroundColor(.secondary) }
                if song.inLibrary == true {
                    Label(song.position.map { L("Dans votre bibliothèque · à {time}", ["time": Self.clock($0)]) } ?? L("Dans votre bibliothèque"),
                          systemImage: "checkmark.seal.fill")
                        .font(.ui(size: 12, weight: .semibold)).foregroundColor(.brand)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(Color.brand.opacity(0.15)))
                }
                if let genre = song.genre {
                    Text(genre).font(.ui(size: 12, weight: .semibold)).foregroundColor(.brand)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(Color.brand.opacity(0.15)))
                }
            }
            if video == nil, let file = track(of: song) {
                Button {
                    recognizer.stop()
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { model.play([file], start: 0) }
                } label: {
                    Label(L("Lire"), systemImage: "play.fill")
                        .font(.ui(size: 16, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.brand))
                        .foregroundColor(.white)
                }
            }
            HStack(spacing: 10) {
                downloadButton(L("Son"), icon: "music.note", query: song.artist + " " + song.title, media: "audio", name: name(song))
                downloadButton(L("Clip"), icon: "film", query: song.artist + " " + song.title, media: "video", name: name(song))
            }
            HStack(spacing: 18) {
                if let link = song.appleMusic, let url = URL(string: link) {
                    Button { openURL(url) } label: { Label(L("Apple Music"), systemImage: "music.note.list") }
                }
                ShareLink(item: name(song)) { Label(L("Partager"), systemImage: "square.and.arrow.up") }
            }
            .font(.ui(size: 14, weight: .medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .buttonStyle(.borderless)
    }

    /// Le fichier de Cinevo reconnu, s'il est toujours là.
    private func track(of song: RecognizedSong) -> Track? {
        guard let file = song.file else { return nil }
        return (model.songs + model.videos).first { SoundLibrary.key($0.path) == file }
    }

    private func historyRow(_ song: RecognizedSong) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: song.artwork.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemFill))
            }
            .frame(width: 46, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.ui(size: 15, weight: .semibold)).lineLimit(1)
                Text([song.artist, song.source].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Menu {
                Button { fetch(song.artist + " " + song.title, media: "audio", name: name(song)) } label: { Label(L("Télécharger le son"), systemImage: "music.note") }
                Button { fetch(song.artist + " " + song.title, media: "video", name: name(song)) } label: { Label(L("Télécharger le clip"), systemImage: "film") }
            } label: {
                Image(systemName: "arrow.down.circle").font(.system(size: 24))
            }
        }
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @ViewBuilder
    private var librarySection: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.badge.magnifyingglass")
                .font(.system(size: 22))
                .foregroundColor(.brand)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("{count} morceaux reconnaissables sur {total}", ["count": "\(library.count)", "total": "\(max(library.count, library.wanted))"]))
                    .font(.ui(size: 15, weight: .semibold))
                if library.indexing {
                    ProgressView(value: Double(min(library.count, library.wanted)), total: Double(max(library.wanted, 1)))
                        .tint(.brand)
                    Text(library.cooling ? L("En pause : l'iPhone est chaud, reprise dès qu'il refroidit.")
                                         : L("Écoute en cours : utilisables dès maintenant."))
                        .font(.ui(size: 12)).foregroundColor(.secondary)
                }
                if library.unreadable > 0 {
                    Text(L("{count} fichiers dont iOS ne lit pas le son", ["count": "\(library.unreadable)"]))
                        .font(.ui(size: 12)).foregroundColor(.secondary)
                }
            }
            Spacer()
            if library.indexing {
                Button(L("Arrêter")) { library.stop() }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func candidateRow(_ result: WebResult) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: result.thumbnail.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(Color(.tertiarySystemFill))
            }
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title).font(.ui(size: 14, weight: .semibold)).lineLimit(2)
                Text(result.uploader).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Menu {
                Button { model.download(result, media: "audio", title: result.title) } label: { Label(L("Télécharger le son"), systemImage: "music.note") }
                Button { model.download(result, media: "video", title: result.title) } label: { Label(L("Télécharger le clip"), systemImage: "film") }
            } label: {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 26)).foregroundColor(.brand)
            }
        }
    }

    private func name(_ song: RecognizedSong) -> String {
        song.artist.isEmpty ? song.title : song.artist + " - " + song.title
    }

    private func downloadButton(_ label: String, icon: String, query: String, media: String, name: String) -> some View {
        Button {
            fetch(query, media: media, name: name)
        } label: {
            Label(label, systemImage: icon)
                .font(.ui(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(media == "audio" ? Color.brand : Color(.tertiarySystemFill)))
                .foregroundColor(media == "audio" ? .white : .primary)
        }
        .buttonStyle(.borderless)
        .disabled(working)
    }

    // MARK: Téléchargement

    /// Cherche le morceau en ligne et télécharge le meilleur résultat, nommé « Artiste - Titre ».
    private func fetch(_ query: String, media: String, name: String) {
        let text = query.trimmingCharacters(in: .whitespaces) + (media == "audio" ? " audio" : " official video")
        working = true
        model.findFirst(text) { result in
            working = false
            guard let result else { return }
            model.download(result, media: media, title: name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name)
        }
    }

    private func downloadAll() {
        let songs = history.songs.prefix(30)
        working = true
        var remaining = songs.count
        for song in songs {
            model.findFirst(song.artist + " " + song.title + " audio") { result in
                remaining -= 1
                if remaining == 0 { working = false }
                guard let result else { return }
                model.download(result, media: "audio", title: name(song))
            }
        }
    }
}

private extension View {
    /// Petite animation du symbole pendant l'écoute (iOS 17 et plus).
    @ViewBuilder
    func symbolEffectIfAvailable(_ active: Bool) -> some View {
        if #available(iOS 17.0, *) {
            self.symbolEffect(.variableColor.iterative, isActive: active)
        } else {
            self
        }
    }
}
