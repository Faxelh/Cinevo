import Accelerate
import AVFoundation
import Foundation

/// Empreinte sonore maison (même principe que Shazam, sans Shazam).
///
/// Le son est découpé en tranches de 128 ms ; dans chaque tranche on garde les fréquences les plus
/// fortes (les « pics »). Deux pics proches forment une empreinte : (fréquence 1, fréquence 2, écart).
/// Ces empreintes résistent au bruit et au volume : un extrait de quelques secondes enregistré au
/// micro retrouve les mêmes, au même rythme, que le morceau d'origine.
enum SoundPrint {
    static let rate = 16_000.0
    static let fftSize = 2048
    static let hop = 1024
    /// Fréquences utiles : 156 Hz à 4 kHz (bins 20 à 519).
    static let lowBin = 20
    static let highBin = 520
    static let bands = [20, 60, 110, 180, 280, 400, 520]
    static let fanOut = 3
    static let maxGap = 40

    /// Durée d'une tranche, en secondes.
    static var frameSeconds: Double { Double(hop) / rate }

    /// Empreintes d'un son mono à 16 kHz : (empreinte 24 bits, numéro de tranche).
    static func hashes(_ samples: [Float]) -> [(hash: UInt32, time: UInt16)] {
        let peaks = self.peaks(samples)
        var result: [(hash: UInt32, time: UInt16)] = []
        result.reserveCapacity(peaks.count * fanOut)
        for (index, anchor) in peaks.enumerated() {
            var paired = 0
            var next = index + 1
            while next < peaks.count, paired < fanOut {
                let target = peaks[next]
                let gap = target.time - anchor.time
                if gap > maxGap { break }
                if gap >= 1, abs(target.bin - anchor.bin) < 160 {
                    let f1 = UInt32(anchor.bin - lowBin) & 0x1FF
                    let f2 = UInt32(target.bin - lowBin) & 0x1FF
                    result.append(((f1 << 15) | (f2 << 6) | UInt32(gap & 0x3F), UInt16(clamping: anchor.time)))
                    paired += 1
                }
                next += 1
            }
        }
        return result
    }

    /// Pics : dans chaque tranche, le plus fort de chaque bande, s'il dépasse la moyenne de la tranche.
    private static func peaks(_ samples: [Float]) -> [(time: Int, bin: Int)] {
        guard samples.count >= fftSize else { return [] }
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        let half = fftSize / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: fftSize)
        var magnitudes = [Float](repeating: 0, count: half)
        var result: [(time: Int, bin: Int)] = []
        var time = 0
        var start = 0
        while start + fftSize <= samples.count, time < 65_000 {
            samples.withUnsafeBufferPointer { buffer in
                vDSP_vmul(buffer.baseAddress! + start, 1, window, 1, &frame, 1, vDSP_Length(fftSize))
            }
            real.withUnsafeMutableBufferPointer { realPointer in
                imag.withUnsafeMutableBufferPointer { imagPointer in
                    var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imagPointer.baseAddress!)
                    frame.withUnsafeBufferPointer { framePointer in
                        framePointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(half))
                }
            }
            // Échelle logarithmique : le volume ne compte plus, seul le relief des fréquences reste.
            var found: [(bin: Int, level: Float)] = []
            var total: Float = 0
            for band in 0..<(bands.count - 1) {
                var best = bands[band]
                var level: Float = 0
                for bin in bands[band]..<bands[band + 1] where magnitudes[bin] > level {
                    level = magnitudes[bin]
                    best = bin
                }
                let db = log10(level + 1e-10)
                found.append((best, db))
                total += db
            }
            let average = total / Float(found.count)
            for peak in found where peak.level > average && peak.level > -6 {
                result.append((time, peak.bin))
            }
            time += 1
            start += hop
        }
        return result
    }

    /// Son mono à 16 kHz d'un fichier (audio ou vidéo), à partir de `start`, sur `seconds` au plus.
    static func samples(of url: URL, start: Double = 0, seconds: Double? = nil) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CocoaError(.fileReadCorruptFile) }
        let reader = try AVAssetReader(asset: asset)
        if start > 0 || seconds != nil {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                           duration: seconds.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .positiveInfinity)
        }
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
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        var samples: [Float] = []
        let limit = Int(rate * (seconds ?? 420))
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let old = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            samples.withUnsafeMutableBufferPointer { pointer in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: pointer.baseAddress! + old)
            }
            if samples.count >= limit {
                reader.cancelReading()
                break
            }
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
        }
        return samples
    }
}

/// Bibliothèque d'empreintes : chaque morceau de Cinevo est « écouté » une fois, puis reconnu en
/// quelques secondes, au micro ou dans le son d'une vidéo, même sans Internet.
@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    struct Entry: Codable {
        let number: UInt16
        let path: String
        let title: String
        let size: Int64
        let thumbnail: String?
    }

    struct Match {
        let entry: Entry
        let score: Int
        /// Position dans le morceau, en secondes.
        let position: Double
    }

    @Published private(set) var indexing = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var count = 0

    private var entries: [UInt16: Entry] = [:]
    private var index = Data()
    private var job: Task<Void, Never>?

    nonisolated private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("SoundPrint", isDirectory: true)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent("songs"), withIntermediateDirectories: true)
        return url
    }()
    nonisolated private static var manifestURL: URL { folder.appendingPathComponent("manifest.json") }
    nonisolated private static var indexURL: URL { folder.appendingPathComponent("index.bin") }
    nonisolated private static func songURL(_ number: UInt16) -> URL { folder.appendingPathComponent("songs/\(number).bin") }

    init() {
        if let data = try? Data(contentsOf: Self.manifestURL),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = Dictionary(saved.map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
        }
        index = (try? Data(contentsOf: Self.indexURL, options: .alwaysMapped)) ?? Data()
        count = entries.count
    }

    /// Écoute les nouveaux morceaux (et oublie ceux qui ont disparu), en tâche de fond.
    /// S'arrête tout seul si le téléphone chauffe.
    func update(with tracks: [Track]) {
        guard job == nil else { return }
        let wanted = tracks.filter { $0.exists && !$0.isFolder && !$0.path.isEmpty }
        let known = Dictionary(entries.values.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let paths = Set(wanted.map(\.path))
        let removed = entries.values.filter { !paths.contains($0.path) }
        let missing = wanted.filter { track in
            guard let entry = known[track.path] else { return true }
            return entry.size != Int64(track.filesize ?? -1) && track.filesize != nil
        }
        guard !missing.isEmpty || !removed.isEmpty else { return }
        indexing = true
        done = 0
        total = missing.count
        var kept = entries
        for entry in removed {
            kept[entry.number] = nil
            try? FileManager.default.removeItem(at: Self.songURL(entry.number))
        }
        let start = kept
        // Titres calculés ici (fil principal), avant le travail de fond.
        let jobs = missing.map { (url: $0.fileURL, path: $0.path, title: MediaLibrary.shared.title($0),
                                  size: Int64($0.filesize ?? -1), thumbnail: $0.thumbnail) }
        job = Task.detached(priority: .utility) { [weak self] in
            var current = start
            var next = (current.keys.max() ?? 0)
            for track in jobs {
                if Task.isCancelled { break }
                let thermal = ProcessInfo.processInfo.thermalState
                if thermal == .serious || thermal == .critical || ProcessInfo.processInfo.isLowPowerModeEnabled { break }
                if let old = current.values.first(where: { $0.path == track.path }) {
                    current[old.number] = nil
                }
                guard let samples = try? await SoundPrint.samples(of: track.url, seconds: 420), samples.count > Int(SoundPrint.rate * 5) else {
                    await MainActor.run { self?.done += 1 }
                    continue
                }
                next = next == UInt16.max ? 1 : next + 1
                let number = next
                let hashes = SoundPrint.hashes(samples)
                var packed = [UInt64]()
                packed.reserveCapacity(hashes.count)
                for item in hashes {
                    packed.append(UInt64(item.hash) << 32 | UInt64(number) << 16 | UInt64(item.time))
                }
                let data = packed.withUnsafeBufferPointer { Data(buffer: $0) }
                try? data.write(to: SoundLibrary.songURL(number), options: .atomic)
                current[number] = Entry(number: number, path: track.path, title: track.title,
                                        size: track.size, thumbnail: track.thumbnail)
                await MainActor.run { self?.done += 1 }
            }
            let merged = SoundLibrary.merge(Array(current.keys))
            try? merged.write(to: SoundLibrary.indexURL, options: .atomic)
            if let manifest = try? JSONEncoder().encode(Array(current.values)) {
                try? manifest.write(to: SoundLibrary.manifestURL, options: .atomic)
            }
            let mapped = (try? Data(contentsOf: SoundLibrary.indexURL, options: .alwaysMapped)) ?? merged
            await MainActor.run {
                guard let self else { return }
                self.entries = current
                self.index = mapped
                self.count = current.count
                self.indexing = false
                self.job = nil
            }
        }
    }

    func cancel() {
        job?.cancel()
    }

    /// Réunit les empreintes de tous les morceaux en une seule liste triée (recherche par dichotomie).
    nonisolated private static func merge(_ numbers: [UInt16]) -> Data {
        var all = [UInt64]()
        for number in numbers {
            guard let data = try? Data(contentsOf: songURL(number)) else { continue }
            data.withUnsafeBytes { raw in
                all.append(contentsOf: raw.bindMemory(to: UInt64.self))
            }
        }
        all.sort()
        return all.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Cherche un extrait (mono 16 kHz) dans la bibliothèque.
    nonisolated func match(_ samples: [Float], index: Data, entries: [UInt16: Entry]) -> Match? {
        let query = SoundPrint.hashes(samples)
        guard query.count >= 20, !index.isEmpty else { return nil }
        var votes: [UInt32: Int] = [:]
        index.withUnsafeBytes { raw in
            let list = raw.bindMemory(to: UInt64.self)
            let n = list.count
            for item in query {
                let key = UInt64(item.hash) << 32
                var low = 0, high = n
                while low < high {
                    let mid = (low + high) / 2
                    if list[mid] < key { low = mid + 1 } else { high = mid }
                }
                var position = low
                var seen = 0
                while position < n, list[position] >> 32 == UInt64(item.hash), seen < 400 {
                    let value = list[position]
                    let number = UInt32((value >> 16) & 0xFFFF)
                    let time = Int(value & 0xFFFF)
                    let offset = UInt32(truncatingIfNeeded: (time - Int(item.time) + 32_768) & 0xFFFF)
                    votes[number << 16 | offset, default: 0] += 1
                    position += 1
                    seen += 1
                }
            }
        }
        // Le bon morceau accumule beaucoup d'empreintes au même décalage ; le hasard, non.
        var bestPerSong: [UInt32: (score: Int, offset: Int)] = [:]
        for (key, score) in votes {
            let number = key >> 16
            if score > (bestPerSong[number]?.score ?? 0) { bestPerSong[number] = (score, Int(key & 0xFFFF) - 32_768) }
        }
        let ranked = bestPerSong.sorted { $0.value.score > $1.value.score }
        guard let best = ranked.first, best.value.score >= 9 else { return nil }
        let second = ranked.dropFirst().first?.value.score ?? 0
        guard best.value.score >= second * 2 + 3, let entry = entries[UInt16(best.key)] else { return nil }
        let position = max(0, Double(best.value.offset) * SoundPrint.frameSeconds)
        return Match(entry: entry, score: best.value.score, position: position)
    }

    /// Recherche hors du fil principal.
    func find(_ samples: [Float]) async -> Match? {
        let index = self.index
        let entries = self.entries
        return await Task.detached(priority: .userInitiated) { [self] in
            self.match(samples, index: index, entries: entries)
        }.value
    }
}
