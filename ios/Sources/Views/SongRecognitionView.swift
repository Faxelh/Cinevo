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

/// Reconnaissance maison, sans Shazam :
/// 1. l'empreinte sonore de l'extrait est comparée à celles de votre bibliothèque (hors ligne, instantané) ;
/// 2. sinon, les paroles entendues sont transcrites sur l'iPhone puis cherchées en ligne, pour proposer le
///    morceau à télécharger.
@MainActor
final class SongRecognizer: ObservableObject {
    enum State: Equatable {
        case idle, listening, analysing, found, lyrics, failed(String)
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

    private let audio = AVAudioEngine()
    private var samples: [Float] = []
    private var loop: Task<Void, Never>?
    private var speechRequest: SFSpeechAudioBufferRecognitionRequest?
    private var speechTask: SFSpeechRecognitionTask?
    private var running = false

    private static let notFound = L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez.")

    private func found(_ match: SoundLibrary.Match, source: String?) {
        let parts = match.entry.title.components(separatedBy: " - ")
        let artist = parts.count > 1 ? parts[0].trimmingCharacters(in: .whitespaces) : ""
        let title = parts.count > 1 ? parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces) : match.entry.title
        let artwork = match.entry.thumbnail.flatMap { $0.hasPrefix("http") ? $0 : nil }
        let song = RecognizedSong(title: title, artist: artist, artwork: artwork, genre: nil, appleMusic: nil,
                                  date: Date(), source: source, inLibrary: true, position: match.position)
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
        samples = []
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            state = .failed(L("Le micro n'est pas disponible."))
            return
        }
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SoundPrint.rate, channels: 1, interleaved: false),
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
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            request?.append(buffer)
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * SoundPrint.rate / format.sampleRate) + 32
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
            let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
            var peak: Float = 0
            vDSP_maxmgv(chunk, 1, &peak, vDSP_Length(chunk.count))
            Task { @MainActor in
                guard let self, self.running else { return }
                self.samples.append(contentsOf: chunk)
                // On garde 16 s au plus : assez pour reconnaître, peu de mémoire.
                let keep = Int(SoundPrint.rate * 16)
                if self.samples.count > keep { self.samples.removeFirst(self.samples.count - keep) }
                self.level = min(1, peak * 2.5)
            }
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

    /// Compare l'extrait à la bibliothèque toutes les 2,5 s, dès 5 s d'écoute.
    private func matchLoop() async {
        let began = Date()
        while running, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: continuous ? 4_000_000_000 : 2_500_000_000)
            guard running else { return }
            let window = Array(samples.suffix(Int(SoundPrint.rate * 12)))
            if window.count >= Int(SoundPrint.rate * 5), let match = await SoundLibrary.shared.find(window) {
                found(match, source: nil)
                if !continuous {
                    finishCapture()
                    return
                }
                state = .listening
            }
            if !continuous, Date().timeIntervalSince(began) > 15 {
                finishCapture()
                lookUpLyrics()
                return
            }
        }
    }

    /// Pas d'empreinte connue : on cherche en ligne d'après les paroles entendues.
    private func lookUpLyrics() {
        let words = heard.split(separator: " ")
        guard words.count >= 3, let model else {
            state = .failed(SoundLibrary.shared.count == 0
                ? L("Morceau non reconnu. Votre bibliothèque sonore est vide et aucune parole n'a été comprise : approchez le téléphone ou tapez le titre.")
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
            guard let window = try? await SoundPrint.samples(of: url, start: max(0, time - 2), seconds: 14), window.count > Int(SoundPrint.rate * 3) else {
                state = .failed(L("Impossible de lire le son de cette vidéo."))
                return
            }
            if let match = await SoundLibrary.shared.find(window) {
                found(match, source: title)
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
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SoundPrint.rate, channels: 1, interleaved: false),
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

    func stop() {
        loop?.cancel()
        loop = nil
        finishCapture()
        continuous = false
        if state == .listening || state == .analysing { state = current == nil ? .idle : .found }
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

                if recognizer.state == .lyrics || !recognizer.candidates.isEmpty {
                    Section {
                        if recognizer.searching {
                            HStack { ProgressView(); Text(L("Recherche d'après les paroles…")).foregroundColor(.secondary) }
                        }
                        ForEach(recognizer.candidates) { result in
                            candidateRow(result)
                        }
                    } header: {
                        Text(L("D'après les paroles entendues"))
                    } footer: {
                        Text("« " + recognizer.heard + " »").italic()
                    }
                }

                Section {
                    librarySection
                } header: {
                    Text(L("Bibliothèque sonore"))
                } footer: {
                    Text(L("Chaque morceau de Cinevo est écouté une fois sur l'iPhone. Ensuite il est reconnu en quelques secondes, même sans Internet. Sinon, les paroles entendues servent à le trouver en ligne."))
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
                library.update(with: model.songs + model.videos.filter { ($0.duration ?? 0) > 0 && ($0.duration ?? 0) <= 600 })
                if let video { recognizer.identify(file: video.url, at: video.time, title: video.title) } else { recognizer.listen() }
            }
            .onDisappear { recognizer.stop() }
        }
    }

    // MARK: En-tête

    private var busy: Bool { recognizer.state == .listening || recognizer.state == .analysing }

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
        case .analysing: return L("Analyse du son de la vidéo…")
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
                Text(song.artist).font(.ui(size: 16)).foregroundColor(.secondary)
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
                Text(L("{count} morceaux écoutés", ["count": "\(library.count)"]))
                    .font(.ui(size: 15, weight: .semibold))
                if library.indexing {
                    ProgressView(value: Double(library.done), total: Double(max(library.total, 1)))
                        .tint(.brand)
                    Text(L("Écoute de la bibliothèque : {done} sur {total}", ["done": "\(library.done)", "total": "\(library.total)"]))
                        .font(.ui(size: 12)).foregroundColor(.secondary)
                }
            }
            Spacer()
            if library.indexing {
                Button(L("Arrêter")) { library.cancel() }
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
