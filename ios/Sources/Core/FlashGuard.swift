import AVFoundation
import Foundation

/// Alerte flashs pendant la lecture : la vidéo est examinée en arrière-plan, en avance sur l'image affichée, et les
/// passages trouvés sont assombris. Le résultat est gardé : une vidéo n'est examinée qu'une fois.
final class FlashGuard: ObservableObject {
    static let shared = FlashGuard()
    static let settingKey = "flashAlert"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    private struct Saved: Codable {
        var spans: [FlashFinder.Span]
        var done: Bool
    }

    @Published private(set) var spans: [FlashFinder.Span] = []
    /// Toute la vidéo a été examinée.
    @Published private(set) var done = false
    private var work: Task<Void, Never>?
    private var path = ""
    private static let chunk = 20.0

    func isFlashing(_ time: Double) -> Bool {
        spans.contains { time >= $0.start - 0.2 && time <= $0.end }
    }

    /// `from` : là où commence la lecture ; on examine d'abord ce qui va être vu.
    func start(_ url: URL, from: Double) {
        stop()
        guard Self.isOn else { return }
        path = url.path
        let store = Self.store(url)
        work = Task.detached(priority: .utility) { [weak self] in
            if let data = try? Data(contentsOf: store), let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.done {
                await self?.show(saved.spans, done: true, path: url.path)
                return
            }
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let length = try? await asset.load(.duration).seconds, length.isFinite, length > 1 else { return }
            var starts = stride(from: 0, to: length, by: Self.chunk).map { $0 }
            let first = Int(max(0, from) / Self.chunk)
            if first < starts.count { starts = Array(starts[first...] + starts[..<first]) }
            var all: [FlashFinder.Span] = []
            for start in starts {
                guard !Task.isCancelled else { return }
                // Une seconde de plus de chaque côté : un passage à cheval sur deux morceaux n'est pas manqué.
                all = FlashFinder.merge(all + Self.examine(asset, track, max(0, start - 1), min(length, start + Self.chunk + 1)))
                await self?.show(all, done: false, path: url.path)
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            if let data = try? JSONEncoder().encode(Saved(spans: all, done: true)) { try? data.write(to: store, options: .atomic) }
            await self?.show(all, done: true, path: url.path)
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        path = ""
        if !spans.isEmpty { spans = [] }
        if done { done = false }
    }

    @MainActor private func show(_ found: [FlashFinder.Span], done: Bool, path: String) {
        guard self.path == path else { return }
        if spans != found { spans = found }
        if self.done != done { self.done = done }
    }

    private static func store(_ url: URL) -> URL {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        var hash: UInt64 = 1469598103934665603
        for byte in Array((url.lastPathComponent + "\(size)").utf8) { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Faxel/flashs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(hash).json")
    }

    /// Un morceau de la vidéo, lu en tout petit (64 × 36) : le processeur vidéo fait la réduction.
    private static func examine(_ asset: AVAsset, _ track: AVAssetTrack, _ start: Double, _ end: Double) -> [FlashFinder.Span] {
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 36,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        defer { reader.cancelReading() }
        var finder = FlashFinder(cells: 144), cells = [UInt8](repeating: 0, count: 144), due = -1.0
        while !Task.isCancelled {
            let more = autoreleasepool { () -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // 30 images par seconde suffisent (une vidéo à 60 est lue une image sur deux).
                guard time >= due, let image = CMSampleBufferGetImageBuffer(sample) else { return true }
                due = time + 1 / 31
                CVPixelBufferLockBaseAddress(image, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
                guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self) else { return true }
                let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
                let width = CVPixelBufferGetWidthOfPlane(image, 0), height = CVPixelBufferGetHeightOfPlane(image, 0)
                for y in 0..<9 {
                    for x in 0..<16 {
                        var sum = 0, count = 0
                        for yy in (y * height / 9)..<max(y * height / 9 + 1, (y + 1) * height / 9) {
                            for xx in (x * width / 16)..<max(x * width / 16 + 1, (x + 1) * width / 16) {
                                sum += Int(base[yy * row + xx])
                                count += 1
                            }
                        }
                        cells[y * 16 + x] = UInt8(sum / max(1, count))
                    }
                }
                finder.feed(time, cells)
                return true
            }
            if !more { break }
        }
        return finder.spans
    }
}
