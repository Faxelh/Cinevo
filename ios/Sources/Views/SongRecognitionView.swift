import AVFoundation
import ShazamKit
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

/// Reconnaissance (technologie Shazam d'iOS) : au micro, en continu, ou directement dans le son d'une vidéo.
@MainActor
final class SongRecognizer: ObservableObject {
    enum State: Equatable {
        case idle, listening, analysing, found, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var current: RecognizedSong?
    /// Écoute continue : chaque nouveau morceau entendu rejoint l'historique.
    @Published private(set) var continuous = false
    private var task: Task<Void, Never>?

    private static let notFound = L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez.")

    private func song(from match: SHMatch, source: String?) -> RecognizedSong? {
        guard let item = match.mediaItems.first, let title = item.title, !title.isEmpty else { return nil }
        return RecognizedSong(title: title, artist: item.artist ?? "", artwork: item.artworkURL?.absoluteString,
                              genre: item.genres.first, appleMusic: item.appleMusicURL?.absoluteString,
                              date: Date(), source: source)
    }

    private func found(_ song: RecognizedSong) {
        current = song
        state = .found
        RecognitionHistory.shared.add(song)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    // MARK: Micro

    func listen(continuous: Bool = false) {
        guard state != .listening else { return }
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else {
                    self.state = .failed(L("Autorisez le micro dans Réglages › Cinevo pour reconnaître un morceau."))
                    return
                }
                self.startListening(continuous: continuous)
            }
        }
    }

    private func startListening(continuous: Bool) {
        guard #available(iOS 17.0, *) else {
            state = .failed(L("La reconnaissance intégrée demande iOS 17. Utilisez Shazam puis tapez le titre ci-dessous."))
            return
        }
        self.continuous = continuous
        state = .listening
        task?.cancel()
        task = Task { @MainActor in
            let session = SHManagedSession()
            if continuous {
                // Écoute continue : on garde chaque morceau différent, jusqu'à l'arrêt.
                for await result in session.results {
                    if Task.isCancelled { break }
                    if case .match(let match) = result, let song = song(from: match, source: nil), song.id != current?.id {
                        found(song)
                        state = .listening
                    }
                }
                session.cancel()
                return
            }
            let result = await session.result()
            handle(result, source: nil)
        }
    }

    // MARK: Son d'une vidéo (sans micro)

    /// Reconnaît la musique d'un fichier, autour de `time` (12 s analysées).
    func identify(file url: URL, at time: Double, title: String) {
        guard #available(iOS 17.0, *) else {
            state = .failed(L("La reconnaissance intégrée demande iOS 17. Utilisez Shazam puis tapez le titre ci-dessous."))
            return
        }
        state = .analysing
        task?.cancel()
        task = Task { @MainActor in
            do {
                let signature = try await Self.signature(of: url, at: max(0, time - 2), seconds: 12)
                let result = await SHSession().result(from: signature)
                handle(result, source: title)
            } catch {
                state = .failed(L("Impossible de lire le son de cette vidéo."))
            }
        }
    }

    @available(iOS 17.0, *)
    private func handle(_ result: SHSession.Result, source: String?) {
        switch result {
        case .match(let match):
            if let song = song(from: match, source: source) { found(song) } else { state = .failed(Self.notFound) }
        case .noMatch:
            state = .failed(source == nil ? Self.notFound : L("Aucune musique connue reconnue à cet endroit de la vidéo."))
        case .error(let error, _):
            state = .failed(L("Reconnaissance impossible ({error}). Utilisez Shazam puis tapez le titre ci-dessous.",
                              ["error": error.localizedDescription]))
        @unknown default:
            state = .failed(Self.notFound)
        }
    }

    /// Empreinte sonore d'un passage du fichier (son décodé en mono 44,1 kHz).
    nonisolated static func signature(of url: URL, at start: Double, seconds: Double) async throws -> SHSignature {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CocoaError(.fileReadCorruptFile) }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       duration: CMTime(seconds: seconds, preferredTimescale: 600))
        let rate = 44_100.0
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        guard reader.startReading(), let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let generator = SHSignatureGenerator()
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let channel = buffer.floatChannelData?[0] else { continue }
            buffer.frameLength = frames
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: Int(frames) * MemoryLayout<Float>.size, destination: channel)
            try generator.append(buffer, at: nil)
        }
        return generator.signature()
    }

    func stop() {
        task?.cancel()
        task = nil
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
                    Button {
                        if let url = URL(string: "shazam://") { openURL(url) }
                    } label: {
                        Label(L("Ouvrir l'app Shazam"), systemImage: "arrow.up.forward.app")
                    }
                } footer: {
                    Text(L("Si la reconnaissance intégrée n'est pas disponible avec votre installation, Shazam trouve le titre : tapez-le ici."))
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
                    Image(systemName: video != nil ? "film.stack" : (busy ? "waveform" : "shazam.logo.fill"))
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
