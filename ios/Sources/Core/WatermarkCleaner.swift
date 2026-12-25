import AVFoundation
import CoreGraphics
import CoreImage

/// Comment la zone est traitée.
enum WatermarkMode: String, CaseIterable, Identifiable {
    case erase, blur, pixelate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .erase: return L("Effacer")
        case .blur: return L("Flou")
        case .pixelate: return L("Pixels")
        }
    }
}

/// Ce que l'app retient d'une vidéo pour y chercher un logo : des images grises réduites, cinq par seconde.
final class WatermarkLook: @unchecked Sendable {
    static let rate = 5.0

    let asset: AVAsset
    let track: AVAssetTrack
    let duration: Double
    let width: Int
    let height: Int
    let finder: WatermarkFinder

    var spans: [(start: Double, length: Double)] { WatermarkFinder.spans(duration) }

    /// Quelques secondes de travail : hors du fil principal. `go` renvoie faux pour abandonner.
    init?(url: URL, go: () -> Bool = { true }) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        self.asset = asset
        self.track = track
        duration = asset.duration.seconds.isFinite ? asset.duration.seconds : 0
        var frames: [[UInt8]] = []
        var size = (0, 0), small = (0, 0)
        VideoReading.frames(asset, track, spans: WatermarkFinder.spans(duration), rate: Self.rate) { (pixels: FramePixels) -> Bool in
            if frames.isEmpty {
                size = (pixels.width, pixels.height)
                small = WatermarkLook.smallSize(pixels.width, pixels.height)
            }
            frames.append(pixels.small(small.0, small.1))
            return go()
        }
        guard !frames.isEmpty, go() else { return nil }
        width = size.0
        height = size.1
        finder = WatermarkFinder(frames: frames, width: small.0, height: small.1, fps: Float(Self.rate))
    }

    /// Taille de travail : 240 points de large en portrait, 384 en paysage, hauteur paire.
    private static func smallSize(_ width: Int, _ height: Int) -> (Int, Int) {
        let w: Int = width <= height ? 240 : 384
        let scaled: Double = Double(w) * Double(height) / Double(width)
        let half: Int = Int((scaled / 2).rounded())
        return (w, max(2, half * 2))
    }

    /// Les logos trouvés tout seuls.
    func detect() -> [WatermarkFinder.Zone] { finder.detect() }
}

/// Zones apprises, prêtes à être nettoyées dans chaque image. Le même objet sert à l'aperçu et à la copie.
final class WatermarkCleaner: @unchecked Sendable {
    private struct Zone {
        let area: RepairArea
        let repair: WatermarkRepair
        /// Rien de fixe n'a été trouvé : toute la zone est traitée, dans toutes les images.
        let whole: Bool
        let soft: [Float]
    }

    let mode: WatermarkMode
    let strength: Double
    private var zones: [Zone] = []
    /// Zones où aucun logo fixe n'a été reconnu.
    private(set) var unsure = 0

    /// Apprend chaque zone (gauche, haut, droite, bas, en proportions). À appeler hors du fil principal.
    init?(_ look: WatermarkLook, boxes: [[Double]], mode: WatermarkMode, strength: Double, go: () -> Bool = { true }) {
        self.mode = mode
        self.strength = strength
        let boxes = Self.merge(boxes, look.width, look.height)
        guard !boxes.isEmpty else { return nil }
        let areas = boxes.indices.map { k in
            RepairArea(box: boxes[k], videoWidth: look.width, videoHeight: look.height, others: boxes.indices.filter { $0 != k }.map { boxes[$0] })
        }
        // Les images du bord d'une apparition sont douteuses : on prend le milieu.
        let times = boxes.indices.map { k -> Set<Int> in
            let on = look.finder.presence(boxes[k])
            let seen = on.indices.filter { on[$0] }
            let middle = seen.filter { $0 > 0 && $0 + 1 < on.count && on[$0 - 1] && on[$0 + 1] }
            let list = middle.isEmpty ? seen : middle
            // Une grande zone se contente de moins d'images : la mémoire du téléphone est comptée.
            let most = min(36, max(10, 90_000_000 / (areas[k].width * areas[k].height * 24)))
            guard list.count > most else { return Set(list) }
            return Set((0..<most).map { list[$0 * (list.count - 1) / (most - 1)] })
        }
        var here = [[Patch]](repeating: [], count: boxes.count), there = here
        var index = 0
        VideoReading.frames(look.asset, look.track, spans: look.spans, rate: WatermarkLook.rate) { pixels in
            for (k, area) in areas.enumerated() where times[k].contains(index) {
                here[k].append(pixels.patch(left: area.left, top: area.top, width: area.width, height: area.height))
                there[k].append(pixels.patch(left: area.left, top: area.besideTop, width: area.width, height: area.height))
            }
            index += 1
            return go()
        }
        guard go() else { return nil }
        for (k, area) in areas.enumerated() {
            var repair: WatermarkRepair?
            if here[k].count >= 3 { repair = WatermarkRepair(images: here[k], beside: there[k], box: area.inner, scale: area.scale) }
            here[k] = []
            there[k] = []
            let found = repair?.found == true
            if !found { unsure += 1 }
            let final = found ? repair! : WatermarkRepair(solid: area.inner, width: area.width, height: area.height, scale: area.scale)
            // Flou et pixels : toute la zone, avec un bord adouci.
            let box = area.inner
            var flat = [Float](repeating: 0, count: area.width * area.height)
            for y in max(0, box[1])..<min(area.height, box[3]) { for x in max(0, box[0])..<min(area.width, box[2]) { flat[y * area.width + x] = 1 } }
            let soft = mode == .erase ? [] : PatchMath.blur(flat, area.width, area.height, 1, 3 * area.scale)
            zones.append(Zone(area: area, repair: final, whole: !found, soft: soft))
            if !go() { return nil }
        }
    }

    /// Nettoie une image de la vidéo sur place.
    func clean(_ pixels: FramePixels) {
        if zones.count == 1 { clean(zones[0], pixels) } else {
            // Les zones ne se touchent jamais (voir merge) : elles peuvent être traitées en même temps.
            let patches = zones.map { read($0, pixels) }
            let lock = NSLock()
            var done = [Int: Patch]()
            DispatchQueue.concurrentPerform(iterations: zones.count) { k in
                var patch = patches[k].here
                guard self.work(self.zones[k], &patch, patches[k].beside) else { return }
                lock.lock()
                done[k] = patch
                lock.unlock()
            }
            for (k, patch) in done { put(zones[k], patch, pixels) }
        }
    }

    private func read(_ zone: Zone, _ pixels: FramePixels) -> (here: Patch, beside: Patch?) {
        let area = zone.area
        return (pixels.patch(left: area.left, top: area.top, width: area.width, height: area.height),
                mode == .erase ? pixels.patch(left: area.left, top: area.besideTop, width: area.width, height: area.height) : nil)
    }

    private func clean(_ zone: Zone, _ pixels: FramePixels) {
        var (here, beside) = read(zone, pixels)
        if work(zone, &here, beside) { put(zone, here, pixels) }
    }

    private func put(_ zone: Zone, _ patch: Patch, _ pixels: FramePixels) {
        pixels.put(patch, left: zone.area.left, top: zone.area.top, mask: mode == .erase ? zone.repair.mask : zone.soft.map { $0 > 0.004 })
    }

    /// Faux si le logo n'est pas dans cette image : on n'y touche pas.
    private func work(_ zone: Zone, _ image: inout Patch, _ beside: Patch?) -> Bool {
        if mode == .erase { return zone.repair.apply(&image, beside: beside) }
        if !zone.whole {
            var test = image
            if !zone.repair.apply(&test, beside: nil) { return false }
        }
        let w = image.width, h = image.height, scale = zone.area.scale
        var veil: [Float]
        if mode == .blur {
            let radius = Int((3 + strength * 15).rounded()) * scale
            veil = PatchMath.blur(PatchMath.blur(image.data, w, h, 3, radius), w, h, 3, radius)
        } else {
            let side = Int((5 + strength * 25).rounded()) * scale
            veil = image.data
            for y0 in stride(from: 0, to: h, by: side) {
                for x0 in stride(from: 0, to: w, by: side) {
                    let x1 = min(w, x0 + side), y1 = min(h, y0 + side)
                    for c in 0..<3 {
                        var sum: Float = 0
                        for y in y0..<y1 { for x in x0..<x1 { sum += image.data[(y * w + x) * 3 + c] } }
                        let mean = sum / Float((x1 - x0) * (y1 - y0))
                        for y in y0..<y1 { for x in x0..<x1 { veil[(y * w + x) * 3 + c] = mean } }
                    }
                }
            }
        }
        for i in zone.soft.indices where zone.soft[i] > 0.004 {
            for c in 0..<3 { image.data[i * 3 + c] += (veil[i * 3 + c] - image.data[i * 3 + c]) * zone.soft[i] }
        }
        return true
    }

    /// Réunit les zones qui se touchent : le logo de l'une ne doit pas servir de fond à l'autre.
    static func merge(_ list: [[Double]], _ width: Int, _ height: Int) -> [[Double]] {
        var boxes = list
        let pad = 18 * max(1, (Double(max(width, height)) / 1280).rounded())
        let px = 2 * pad / Double(width), py = 2 * pad / Double(height)
        func touching() -> (Int, Int)? {
            for i in boxes.indices {
                for j in boxes.indices where j > i {
                    let a = boxes[i], b = boxes[j]
                    if min(a[2], b[2]) + px > max(a[0], b[0]), min(a[3], b[3]) + py > max(a[1], b[1]) { return (i, j) }
                }
            }
            return nil
        }
        while let (i, j) = touching() {
            let a = boxes[i], b = boxes[j]
            boxes[i] = [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3])]
            boxes.remove(at: j)
        }
        return boxes
    }
}

/// Une image de la vidéo, avant et après, avec exactement le traitement de la copie.
enum WatermarkPreview {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func image(_ look: WatermarkLook, at time: Double, cleaner: WatermarkCleaner?) -> CGImage? {
        let last = max(0, look.duration - 0.2)
        guard let buffer = VideoReading.frame(look.asset, look.track, at: min(time, last)) else { return nil }
        if let cleaner {
            CVPixelBufferLockBaseAddress(buffer, [])
            if let pixels = FramePixels(buffer, turn: look.track.preferredTransform) { cleaner.clean(pixels) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        let turn = look.track.preferredTransform
        let side: CGImagePropertyOrientation = abs(turn.b) > 0.5 ? (turn.b > 0 ? .right : .left) : (turn.a < -0.5 ? .down : .up)
        var image = CIImage(cvPixelBuffer: buffer).oriented(side)
        let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        return context.createCGImage(image, from: image.extent.integral)
    }
}

/// Crée la copie sans filigrane et suit son avancement.
final class WatermarkExporter: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var result: URL?
    @Published private(set) var failed: String?

    private var pipe: VideoPipe?
    private let longTask = LongTask()

    func export(source: URL, look: WatermarkLook, cleaner: WatermarkCleaner) {
        guard !running else { return }
        running = true
        progress = 0
        result = nil
        failed = nil
        let pipe = VideoPipe()
        self.pipe = pipe
        longTask.begin("watermark")
        let target = Self.targetURL(for: source)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Même définition, même format, et assez de débit pour ne rien perdre au passage.
            let facts = CompressionPlan.Source(look.asset, bytes: fileSize(source.path))
            let floor = CompressionPlan.need(facts.width * facts.height, facts.fps, facts.hevc)
            let video = Int(min(max(facts.video * 1.15, floor), floor * 4))
            var trouble: String?
            var done = false
            do {
                try pipe.run(look.asset, to: target, plan: .init(video: video, hevc: facts.hevc), edit: { cleaner.clean($0) }) { value in
                    DispatchQueue.main.async { self?.progress = value }
                }
                done = true
            } catch VideoPipeError.cancelled {
            } catch {
                trouble = error.localizedDescription
            }
            let reason = trouble, ready = done
            DispatchQueue.main.async {
                guard let self else { return }
                self.running = false
                self.pipe = nil
                self.longTask.end()
                self.failed = reason
                if ready { self.result = target }
            }
        }
    }

    func cancel() { pipe?.cancel() }

    /// « Ma vidéo (sans filigrane).mp4 » à côté de l'original (sans écraser un fichier existant).
    static func targetURL(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent + " (" + L("sans filigrane") + ")"
        var candidate = folder.appendingPathComponent(base + ".mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(base + " \(n).mp4")
            n += 1
        }
        return candidate
    }
}
