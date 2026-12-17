import AVFoundation
import CryptoKit
import Foundation
import Speech

/// Une ligne de paroles (time = nil pour des paroles non synchronisées).
struct LyricLine: Identifiable, Equatable {
    let id: Int
    var time: Double?
    var text: String
}

/// Paroles d'un morceau.
struct Lyrics: Equatable {
    enum Source: String {
        case saved, file, embedded, online, generated
    }

    var lines: [LyricLine]
    var source: Source

    var isSynced: Bool { lines.contains { $0.time != nil } }

    /// Index de la ligne chantée au temps donné.
    func currentIndex(at seconds: Double) -> Int? {
        var found: Int?
        for (offset, line) in lines.enumerated() {
            guard let time = line.time else { continue }
            // Ligne affichée un peu avant la voix (0,3 s) : on la lit au moment où elle est chantée.
            if time <= seconds + 0.3 { found = offset } else { break }
        }
        return found
    }

    var lrc: String {
        lines.map { line in
            guard let time = line.time else { return line.text }
            let minutes = Int(time / 60)
            return String(format: "[%02d:%05.2f]", minutes, time - Double(minutes * 60)) + line.text
        }.joined(separator: "\n")
    }
}

enum LyricsParser {
    /// Lit du LRC (synchronisé) ou du texte simple.
    static func parse(_ raw: String) -> [LyricLine] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var timed: [(Double, String)] = []
        var plain: [String] = []
        var offset = 0.0
        for rawLine in text.components(separatedBy: "\n") {
            var line = Substring(rawLine.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let tag = line[line.index(after: line.startIndex)..<close]
                if let seconds = time(String(tag)) {
                    times.append(seconds)
                    line = line[line.index(after: close)...]
                } else {
                    // [offset:+500] : décalage en millisecondes (positif = paroles plus tôt).
                    let name = tag.lowercased()
                    if name.hasPrefix("offset:"), let ms = Double(name.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                        offset = ms / 1000
                    }
                    line = ""
                    break
                }
            }
            let content = line.trimmingCharacters(in: .whitespaces)
            if times.isEmpty {
                if !rawLine.trimmingCharacters(in: .whitespaces).hasPrefix("[") { plain.append(content) }
            } else {
                for value in times { timed.append((value, content)) }
            }
        }
        if !timed.isEmpty {
            return timed.sorted { $0.0 < $1.0 }.enumerated()
                .map { LyricLine(id: $0.offset, time: max(0, $0.element.0 - offset), text: $0.element.1) }
        }
        while plain.first?.isEmpty == true { plain.removeFirst() }
        while plain.last?.isEmpty == true { plain.removeLast() }
        return plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
    }

    static func time(_ tag: String) -> Double? {
        let parts = tag.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }
}

/// Résultat de la recherche en ligne (LRCLIB, base libre de paroles).
struct OnlineLyrics: Identifiable, Hashable {
    let id: Int
    let track: String
    let artist: String
    let duration: Double
    let synced: String?
    let plain: String?

    var hasSynced: Bool { !(synced ?? "").isEmpty }
}

/// Paroles des morceaux : gardées dans Faxel, fichier .lrc à côté du son,
/// balise du fichier, ou recherche en ligne (synchronisées si possible).
final class LyricsStore: ObservableObject {
    static let shared = LyricsStore()

    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var trackPath: String?
    @Published private(set) var loading = false
    @Published private(set) var results: [OnlineLyrics] = []
    /// Résultats qui correspondent au morceau (titre, artiste, durée).
    @Published private(set) var matching: Set<Int> = []
    @Published private(set) var searching = false
    @Published private(set) var searched = false
    @Published private(set) var generating = false
    @Published private(set) var generationProgress: Double = 0
    private var task: SFSpeechRecognitionTask?

    private static var folder: URL {
        let url = PythonEngine.dataURL.appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func savedURL(_ track: Track) -> URL {
        let digest = SHA256.hash(data: Data(track.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(String(digest.prefix(32)) + ".lrc")
    }

    func load(_ track: Track, autoSearch: Bool) {
        guard trackPath != track.path else { return }
        trackPath = track.path
        lyrics = nil
        results = []
        searched = false
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = LyricsStore.localLyrics(track)
            DispatchQueue.main.async {
                guard self.trackPath == track.path else { return }
                self.lyrics = found
                self.loading = false
                if found == nil && autoSearch {
                    self.fetchBest(track)
                }
            }
        }
    }

    private static func localLyrics(_ track: Track) -> Lyrics? {
        if let text = try? String(contentsOf: savedURL(track), encoding: .utf8) {
            let lines = LyricsParser.parse(text)
            if !lines.isEmpty { return Lyrics(lines: lines, source: .saved) }
        }
        let sibling = track.fileURL.deletingPathExtension().appendingPathExtension("lrc")
        if let text = (try? String(contentsOf: sibling, encoding: .utf8)) ?? (try? String(contentsOf: sibling, encoding: .isoLatin1)) {
            let lines = LyricsParser.parse(text)
            if !lines.isEmpty { return Lyrics(lines: lines, source: .file) }
        }
        let asset = AVURLAsset(url: track.fileURL)
        var text = asset.lyrics
        if text == nil || text?.isEmpty == true {
            for format in asset.availableMetadataFormats {
                for item in asset.metadata(forFormat: format) {
                    let identifier = item.identifier?.rawValue ?? ""
                    if identifier.hasSuffix("USLT") || identifier.hasSuffix("%A9lyr") || identifier.hasSuffix("©lyr") {
                        text = item.stringValue
                    }
                }
            }
        }
        if let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Lyrics(lines: LyricsParser.parse(text), source: .embedded)
        }
        return nil
    }

    func save(_ lyrics: Lyrics, for track: Track) {
        try? lyrics.lrc.write(to: LyricsStore.savedURL(track), atomically: true, encoding: .utf8)
        if trackPath == track.path { self.lyrics = lyrics }
    }

    func delete(for track: Track) {
        try? FileManager.default.removeItem(at: LyricsStore.savedURL(track))
        trackPath = nil
        load(track, autoSearch: false)
    }

    // MARK: En ligne (LRCLIB)

    /// « Artiste - Titre (Official Video) » → (titre, artiste).
    static func guess(_ track: Track) -> (title: String, artist: String?) {
        let library = MediaLibrary.shared
        var title = cleanTitle(library.title(track))
        var artist = library.knownArtist(track)
        if let dash = title.range(of: " - ") {
            let left = String(title[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(title[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !left.isEmpty && !right.isEmpty {
                if artist == nil || artist?.lowercased().contains("vevo") == true || artist == left { artist = left }
                title = right
            }
        }
        if let comma = artist?.range(of: ",") {
            artist = String(artist![..<comma.lowerBound])
        }
        return (title, artist?.replacingOccurrences(of: "VEVO", with: ""))
    }

    static func cleanTitle(_ title: String) -> String {
        var text = title
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let start = text.range(of: open),
                  let end = text.range(of: close, range: start.upperBound..<text.endIndex) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        for marker in [" feat", " ft.", " ft ", "|"] {
            if let found = text.range(of: marker, options: .caseInsensitive) {
                text = String(text[..<found.lowerBound])
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func request(_ items: [URLQueryItem]) -> URLRequest? {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Faxel iOS 1.0 (https://github.com/Faxelh)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func decode(_ data: Data) -> [OnlineLyrics] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? Int else { return nil }
            let synced = item["syncedLyrics"] as? String
            let plain = item["plainLyrics"] as? String
            guard !(synced ?? "").isEmpty || !(plain ?? "").isEmpty else { return nil }
            return OnlineLyrics(id: id, track: item["trackName"] as? String ?? "",
                                artist: item["artistName"] as? String ?? "",
                                duration: (item["duration"] as? NSNumber)?.doubleValue ?? 0,
                                synced: synced, plain: plain)
        }
    }

    func search(_ track: Track, query: String? = nil, completion: (() -> Void)? = nil) {
        let guess = LyricsStore.guess(track)
        var items: [URLQueryItem]
        if let query = query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            items = [URLQueryItem(name: "q", value: query)]
        } else {
            items = [URLQueryItem(name: "track_name", value: guess.title)]
            if let artist = guess.artist, !artist.isEmpty {
                items.append(URLQueryItem(name: "artist_name", value: artist))
            }
        }
        guard let request = LyricsStore.request(items) else { return }
        let duration = MediaLibrary.shared.duration(track) ?? 0
        searching = true
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let found = data.map { LyricsStore.decode($0) } ?? []
            // Les plus ressemblantes (titre, artiste, durée) d'abord ; les autres restent proposées.
            let scored: [(result: OnlineLyrics, score: Double?)] = found.map { item in
                let score = LyricsMatch.score(track: item.track, artist: item.artist, duration: item.duration, synced: item.hasSynced,
                                              title: guess.title, wantedArtist: guess.artist, wantedDuration: duration)
                return (result: item, score: score)
            }
            let ranked = scored.sorted { ($0.score ?? -1) > ($1.score ?? -1) }
            DispatchQueue.main.async {
                self.searching = false
                self.searched = true
                self.results = ranked.map { $0.result }
                self.matching = Set(ranked.filter { $0.score != nil }.map { $0.result.id })
                completion?()
            }
        }.resume()
    }

    /// Recherche automatique : un résultat n'est pris que s'il correspond vraiment au morceau,
    /// puis une recherche plus large (artiste + titre) si rien ne convient.
    func fetchBest(_ track: Track) {
        search(track) { [weak self] in
            guard let self = self, self.trackPath == track.path, self.lyrics == nil else { return }
            if let best = self.results.first, self.matching.contains(best.id) {
                self.use(best, for: track, automatic: true)
                return
            }
            let guess = LyricsStore.guess(track)
            let query = [guess.artist, guess.title].compactMap { $0 }.joined(separator: " ")
            self.search(track, query: query) { [weak self] in
                guard let self = self, self.trackPath == track.path, self.lyrics == nil,
                      let best = self.results.first, self.matching.contains(best.id) else { return }
                self.use(best, for: track, automatic: true)
            }
        }
    }

    /// `automatic` : choisi par l'app. Les temps ne sont gardés que si la durée correspond,
    /// sinon le texte est affiché sans défilement (mieux que des paroles décalées).
    func use(_ result: OnlineLyrics, for track: Track, automatic: Bool = false) {
        let duration = MediaLibrary.shared.duration(track) ?? 0
        let synced = result.hasSynced && (!automatic || LyricsMatch.keepsSync(duration: result.duration, wantedDuration: duration))
        let text = synced ? (result.synced ?? "") : (result.plain ?? result.synced ?? "")
        var lines = LyricsParser.parse(text)
        if !synced { lines = lines.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element.text) } }
        guard !lines.isEmpty else { return }
        save(Lyrics(lines: lines, source: .online), for: track)
    }

    /// Décale toutes les lignes (secondes, positif = plus tard) et enregistre.
    func shift(by seconds: Double, for track: Track) {
        guard let current = lyrics, current.isSynced, trackPath == track.path else { return }
        let lines = current.lines.map { line in
            LyricLine(id: line.id, time: line.time.map { max(0, $0 + seconds) }, text: line.text)
        }
        save(Lyrics(lines: lines, source: current.source), for: track)
    }

    // MARK: - Génération par reconnaissance vocale (comme dans Music)

    /// Écoute le morceau et en tire des paroles synchronisées. Marche mieux quand la voix est claire.
    func generate(_ track: Track, language: String, completion: @escaping (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    completion(L("Autorisez la reconnaissance vocale dans Réglages › Cinevo."))
                    return
                }
                IPodLibrary.shared.prepare(track) { ok in
                    guard ok else {
                        completion(L("Lecture impossible : « {title} ».", ["title": track.title]))
                        return
                    }
                    self.startGeneration(track, language: language, completion: completion)
                }
            }
        }
    }

    private func startGeneration(_ track: Track, language: String, completion: @escaping (String?) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
            completion(L("Reconnaissance vocale indisponible pour cette langue."))
            return
        }
        task?.cancel()
        let request = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: track.path))
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        let duration = track.duration ?? 0
        generating = true
        generationProgress = 0
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let result = result {
                    let segments = result.bestTranscription.segments
                    if let last = segments.last, duration > 0 {
                        self.generationProgress = min(1, (last.timestamp + last.duration) / duration)
                    }
                    guard result.isFinal else { return }
                    self.generating = false
                    let lines = LyricsStore.lines(from: segments)
                    guard !lines.isEmpty else {
                        completion(L("Aucune voix reconnue dans ce morceau."))
                        return
                    }
                    self.save(Lyrics(lines: lines, source: .generated), for: track)
                    completion(nil)
                } else if error != nil {
                    self.generating = false
                    completion(L("La génération a échoué. Essayez une autre langue ou un morceau où la voix est plus claire."))
                }
            }
        }
    }

    func cancelGeneration() {
        task?.cancel()
        task = nil
        generating = false
    }

    /// Regroupe les mots en lignes (pause de plus de 0,7 s ou 8 mots).
    private static func lines(from segments: [SFTranscriptionSegment]) -> [LyricLine] {
        var lines: [LyricLine] = []
        var words: [String] = []
        var start: Double?
        var lastEnd: Double = 0
        for segment in segments {
            if !words.isEmpty && (segment.timestamp - lastEnd > 0.7 || words.count >= 8) {
                lines.append(LyricLine(id: lines.count, time: start, text: words.joined(separator: " ")))
                words = []
                start = nil
            }
            if start == nil { start = segment.timestamp }
            words.append(segment.substring)
            lastEnd = segment.timestamp + segment.duration
        }
        if !words.isEmpty {
            lines.append(LyricLine(id: lines.count, time: start, text: words.joined(separator: " ")))
        }
        return lines
    }
}
