import Foundation

/// Petite image RVB (0…255) en nombres à virgule, lignes de haut en bas.
struct Patch {
    let width: Int
    let height: Int
    var data: [Float]

    init(width: Int, height: Int, data: [Float]? = nil) {
        self.width = width
        self.height = height
        self.data = data ?? [Float](repeating: 0, count: width * height * 3)
    }
}

/// Calculs simples partagés par le retrait et la recherche de filigrane.
enum PatchMath {
    /// Valeur sous laquelle se trouve la part `q` des nombres (interpolée).
    static func quantile(_ values: [Float], _ q: Float) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let at = Double(q) * Double(sorted.count - 1)
        let low = Int(at)
        let high = min(low + 1, sorted.count - 1)
        return Float(Double(sorted[low]) + Double(sorted[high] - sorted[low]) * (at - Double(low)))
    }

    static func median(_ values: [Float]) -> Float { quantile(values, 0.5) }

    static func limit<T: Comparable>(_ value: T, _ low: T, _ high: T) -> T { min(max(value, low), high) }

    /// Élargit un masque d'un disque de rayon `radius`.
    static func dilate(_ mask: [Bool], _ w: Int, _ h: Int, _ radius: Int) -> [Bool] {
        var out = mask
        var disc: [(Int, Int)] = []
        for y in -radius...radius { for x in -radius...radius where y * y + x * x <= radius * radius + 1 { disc.append((y, x)) } }
        for i in mask.indices where mask[i] {
            let y = i / w, x = i % w
            // Un pixel entouré de pixels du masque n'apporte rien.
            if x > 0, x < w - 1, y > 0, y < h - 1, mask[i - 1], mask[i + 1], mask[i - w], mask[i + w] { continue }
            for (dy, dx) in disc {
                let yy = y + dy, xx = x + dx
                if yy >= 0, yy < h, xx >= 0, xx < w { out[yy * w + xx] = true }
            }
        }
        return out
    }

    /// Ouverture 2 × 2 : enlève les points et les traits d'un pixel.
    static func despeckle(_ mask: [Bool], _ w: Int, _ h: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: mask.count)
        for y in 0..<(h - 1) {
            for x in 0..<(w - 1) {
                let i = y * w + x
                if mask[i], mask[i + 1], mask[i + w], mask[i + w + 1] {
                    out[i] = true; out[i + 1] = true; out[i + w] = true; out[i + w + 1] = true
                }
            }
        }
        return out
    }

    /// Groupes de pixels voisins (4 côtés).
    static func groups(_ mask: [Bool], _ w: Int, _ h: Int) -> [[Int]] {
        var left = mask
        var out: [[Int]] = []
        for start in left.indices where left[start] {
            left[start] = false
            var stack = [start]
            var group: [Int] = []
            while let i = stack.popLast() {
                group.append(i)
                let x = i % w
                if x + 1 < w, left[i + 1] { left[i + 1] = false; stack.append(i + 1) }
                if x > 0, left[i - 1] { left[i - 1] = false; stack.append(i - 1) }
                if i + w < w * h, left[i + w] { left[i + w] = false; stack.append(i + w) }
                if i >= w, left[i - w] { left[i - w] = false; stack.append(i - w) }
            }
            out.append(group)
        }
        return out
    }

    /// Moyenne glissante carrée, bords prolongés, sur `channels` couleurs entrelacées.
    static func blur(_ input: [Float], _ w: Int, _ h: Int, _ channels: Int, _ radius: Int) -> [Float] {
        var half = [Float](repeating: 0, count: input.count)
        var out = half
        let size = Double(2 * radius + 1)
        input.withUnsafeBufferPointer { input in
            half.withUnsafeMutableBufferPointer { half in
                for y in 0..<h {
                    for c in 0..<channels {
                        let row = y * w * channels + c
                        var sum = 0.0
                        for k in -radius...radius { sum += Double(input[row + limit(k, 0, w - 1) * channels]) }
                        for x in 0..<w {
                            half[row + x * channels] = Float(sum / size)
                            sum += Double(input[row + min(w - 1, x + radius + 1) * channels] - input[row + max(0, x - radius) * channels])
                        }
                    }
                }
            }
        }
        half.withUnsafeBufferPointer { half in
            out.withUnsafeMutableBufferPointer { out in
                let stride = w * channels
                for x in 0..<w {
                    for c in 0..<channels {
                        let column = x * channels + c
                        var sum = 0.0
                        for k in -radius...radius { sum += Double(half[column + limit(k, 0, h - 1) * stride]) }
                        for y in 0..<h {
                            out[column + y * stride] = Float(sum / size)
                            sum += Double(half[column + min(h - 1, y + radius + 1) * stride] - half[column + max(0, y - radius) * stride])
                        }
                    }
                }
            }
        }
        return out
    }

    static func smooth(_ input: [Float], _ w: Int, _ h: Int, _ scale: Int) -> [Float] {
        blur(blur(input, w, h, 3, 3 * scale), w, h, 3, 2 * scale)
    }
}

/// Retrait de filigrane, sans framework d'Apple (même calcul que WatermarkRepair.kt et watermark.py).
///
/// Au lieu de deviner le logo image par image, on l'apprend une fois sur toute la vidéo :
/// 1. sa forme : les pixels qui s'écartent toujours, dans le même sens, de ce que leurs voisins annoncent ;
/// 2. sa transparence et sa couleur : on retrouve alors les vrais pixels en le soustrayant ;
/// 3. là où il est opaque, on relie les deux bords les plus ressemblants à travers le trait, avec la texture d'à côté.
/// Dans chaque image, on vérifie d'abord que le logo est bien là : un logo qui change de coin est suivi à l'image près.
final class WatermarkRepair: @unchecked Sendable {
    let mask: [Bool]
    private let scale: Int
    private let model: Model?

    /// Un logo a été trouvé dans la zone.
    var found: Bool { model != nil }

    /// Ce qu'il faut pour réparer une image ; ne change plus après l'apprentissage.
    private struct Model {
        let filler: Filler
        let use: [Float]
        let clear: [Float]
        let offset: [Float]
        let inside: [Int]
        let gain: [Float]
        let shift: [Float]
    }

    init(images: [Patch], beside: [Patch], box: [Int], scale: Int = 1) {
        self.scale = scale
        let core = Self.findMask(images, beside, box, scale)
        guard core.lazy.filter({ $0 }).count >= 12 else {
            mask = core
            model = nil
            return
        }
        let mask = Self.shade(images, beside, core, scale)
        self.mask = mask
        let gaps = Gaps(images, mask, scale)
        let filler = gaps.filler
        let m = filler.places.count
        let n = images.count
        let empty = Gaps(beside, mask, scale)
        let wrong = (0..<m).map { p -> Float in
            var sum = 0.0
            for i in 0..<n { for c in 0..<3 { let d = Double(empty.read[i][p * 3 + c] - empty.told[i][p * 3 + c]); sum += d * d } }
            return Float(max(4.0, sum / Double(n * 3)))
        }
        // Erreur attendue du remplissage, selon la distance au bord.
        var error = [Float](repeating: 25, count: m)
        let step = filler.near.map { min(Int($0 / Float(2 * scale)), 20) }
        for k in 0...20 {
            let at = (0..<m).filter { step[$0] == k }
            if at.isEmpty { continue }
            let usual = PatchMath.median(at.map { wrong[$0] }) * 1.3
            for p in at { error[p] = usual }
        }
        let isCore = filler.places.map { core[$0] }
        let inside = (0..<m).filter { isCore[$0] }
        let mr = gaps.mean(gaps.read)
        let mt = gaps.mean(gaps.told)
        var power = [Float](repeating: 0, count: m)
        var slope = power
        for p in 0..<m {
            var vv = 0.0, rv = 0.0
            for i in 0..<n {
                for c in 0..<3 {
                    let k = p * 3 + c
                    let dt = Double(gaps.told[i][k] - mt[k])
                    vv += dt * dt
                    rv += dt * Double(gaps.read[i][k] - mr[k])
                }
            }
            power[p] = Float(vv)
            slope[p] = Float(PatchMath.limit(rv / (vv + 1), 0.0, 1.1))
        }
        var colors: [[Float]] = []
        let good = inside.filter { slope[$0] < 0.8 && power[$0] / Float(n) / 3 > 60 }
        if good.count > 30 {
            colors.append((0..<3).map { c in
                PatchMath.limit(PatchMath.median(good.map { (mr[$0 * 3 + c] - slope[$0] * mt[$0 * 3 + c]) / (1 - slope[$0]) }), 0, 255)
            })
        }
        colors.append([255, 255, 255])
        colors.append((0..<3).map { c in PatchMath.quantile(inside.map { mr[$0 * 3 + c] }, 0.9) })
        // La bonne couleur est celle qui explique le mieux chaque image.
        var best: (score: Float, fit: Fit, color: [Float])?
        for color in colors {
            let fit = Fit(gaps, color)
            let score = PatchMath.median(inside.map { fit.left[$0] })
            if best == nil || score < best!.score * 0.92 { best = (score, fit, color) }
        }
        var fit = best!.fit
        // Ombre : plus sombre que le fond alors que le logo est clair. Sa couleur est le noir.
        if best!.color.reduce(0, +) / 3 > 90 {
            let black = Fit(gaps, [0, 0, 0])
            for p in 0..<m where !isCore[p] {
                let gap = (mr[p * 3] - mt[p * 3] + mr[p * 3 + 1] - mt[p * 3 + 1] + mr[p * 3 + 2] - mt[p * 3 + 2]) / 3
                if gap < -0.3, black.a[p] > 0.5, black.left[p] <= fit.left[p] * 1.1 + 1 {
                    fit.a[p] = black.a[p]
                    fit.left[p] = black.left[p]
                    fit.size[p] = black.size[p]
                }
            }
        }
        var use = [Float](repeating: 0, count: m)
        var clear = use
        var offset = [Float](repeating: 0, count: m * 3)
        for p in 0..<m {
            let a = PatchMath.limit(fit.a[p], 0, 1)
            let safe = max(a, 0.05)
            let unsure = 0.08 * (1 - a)
            let doubt = fit.left[p] / (fit.size[p] * Float(n) + 1) + unsure * unsure
            let rest = max(0, fit.left[p] - a * a * error[p])
            let noise = (20 + doubt * fit.size[p] + rest) / (safe * safe)
            let part: Float = a > 0.3 ? (1 / noise) / (1 / noise + 1 / error[p]) : 0
            use[p] = part < 0.15 ? 0 : part
            clear[p] = safe
            // Décalage calé sur la moyenne du remplissage : aucune trace constante ne peut rester.
            for c in 0..<3 { offset[p * 3 + c] = mr[p * 3 + c] - safe * mt[p * 3 + c] }
        }
        // Modèle « logo présent » de chaque pixel, pour savoir image par image s'il est là.
        let gain = inside.map { PatchMath.limit(fit.a[$0], 0, 1) }
        var shift: [Float] = []
        for (k, p) in inside.enumerated() { for c in 0..<3 { shift.append(mr[p * 3 + c] - gain[k] * mt[p * 3 + c]) } }
        model = Model(filler: filler, use: use, clear: clear, offset: offset, inside: inside, gain: gain, shift: shift)
    }

    /// Transparence de chaque pixel si le logo est de cette couleur.
    /// Rien de fixe dans la zone tracée à la main : on la remplit entièrement, dans toutes les images.
    init(solid box: [Int], width: Int, height: Int, scale: Int = 1) {
        self.scale = scale
        mask = (0..<(width * height)).map { i in
            let x = i % width, y = i / width
            return x >= box[0] && x < box[2] && y >= box[1] && y < box[3]
        }
        let filler = Filler(mask, width, height, scale)
        let m = filler.places.count
        model = Model(filler: filler, use: [Float](repeating: 0, count: m), clear: [Float](repeating: 1, count: m),
                      offset: [Float](repeating: 0, count: m * 3), inside: [], gain: [], shift: [])
    }

    private struct Fit {
        var a: [Float]
        var left: [Float]
        var size: [Float]

        init(_ gaps: Gaps, _ color: [Float]) {
            let m = gaps.filler.places.count
            let n = gaps.read.count
            a = [Float](repeating: 0, count: m)
            left = a
            size = a
            for p in 0..<m {
                var xy = 0.0, xx = 0.0
                for i in 0..<n {
                    for c in 0..<3 {
                        let x = Double(gaps.told[i][p * 3 + c] - color[c])
                        xy += x * Double(gaps.read[i][p * 3 + c] - color[c])
                        xx += x * x
                    }
                }
                let k = xy / (xx + 50)
                var rest = 0.0
                for i in 0..<n {
                    for c in 0..<3 {
                        let d = Double(gaps.read[i][p * 3 + c] - color[c]) - k * Double(gaps.told[i][p * 3 + c] - color[c])
                        rest += d * d
                    }
                }
                a[p] = Float(k)
                left[p] = Float(rest / Double(n * 3))
                size[p] = Float(xx / Double(n * 3))
            }
        }
    }

    /// Répare l'extrait sur place. Renvoie faux, sans rien changer, si le logo n'est pas dans cette image.
    @discardableResult
    func apply(_ image: inout Patch, beside: Patch?) -> Bool {
        guard let model else { return false }
        let filler = model.filler
        let filled = filler.fill(image.data)
        let m = filler.places.count
        var told = [Float](repeating: 0, count: m * 3)
        for p in 0..<m { let at = filler.places[p] * 3; for c in 0..<3 { told[p * 3 + c] = filled[at + c] } }
        var with = 0.0, without = 0.0
        for (k, p) in model.inside.enumerated() {
            let at = filler.places[p] * 3
            for c in 0..<3 {
                let read = image.data[at + c]
                let t = told[p * 3 + c]
                with += Double(abs(read - model.gain[k] * t - model.shift[k * 3 + c]))
                without += Double(abs(read - t))
            }
        }
        if with >= without && !model.inside.isEmpty { return false }
        // Le grain d'à côté, sans ses contours : un bord net du voisin n'a rien à faire ici.
        if let beside, filler.hasGrain {
            let calm = PatchMath.smooth(beside.data, image.width, image.height, scale)
            for p in 0..<m where filler.grain[p] > 0 {
                let at = filler.places[p] * 3
                for c in 0..<3 { told[p * 3 + c] += PatchMath.limit(beside.data[at + c] - calm[at + c], -14, 14) * filler.grain[p] }
            }
        }
        for p in 0..<m {
            let at = filler.places[p] * 3
            let use = model.use[p]
            for c in 0..<3 {
                var value = told[p * 3 + c]
                if use > 0 {
                    let true_ = PatchMath.limit((image.data[at + c] - model.offset[p * 3 + c]) / model.clear[p], 0, 255)
                    value += (true_ - value) * use
                }
                image.data[at + c] = PatchMath.limit(value + 0.5, 0, 255).rounded(.down)
            }
        }
        return true
    }

    /// Remplit un masque fixe à partir des pixels propres, dans quatre paires de directions opposées.
    private struct Filler {
        private static let dy = [0, 0, -1, 1, -1, 1, -1, 1]
        private static let dx = [-1, 1, 0, 0, -1, 1, 1, -1]
        private static let step: [Float] = [1, 1, 1, 1, 1.4142135, 1.4142135, 1.4142135, 1.4142135]

        let places: [Int]
        let near: [Float]
        let grain: [Float]
        let hasGrain: Bool
        private let soft: [Float]
        private let hasSoft: Bool
        /// Trois pixels propres au bout de chaque direction.
        private let samples: [Int32]
        private let reach: [Float]
        private let w: Int
        private let h: Int
        private let scale: Int

        init(_ mask: [Bool], _ w: Int, _ h: Int, _ scale: Int) {
            self.w = w
            self.h = h
            self.scale = scale
            let places = mask.indices.filter { mask[$0] }
            var samples = [Int32](repeating: 0, count: places.count * 24)
            var reach = [Float](repeating: 0, count: places.count * 8)
            var near = [Float](repeating: 0, count: places.count)
            for (p, place) in places.enumerated() {
                let y = place / w, x = place % w
                var least: Float = 200
                for q in 0..<8 {
                    let dy = Self.dy[q], dx = Self.dx[q]
                    var k = 0, far = 0
                    while true {
                        k += 1
                        let yy = y + dy * k, xx = x + dx * k
                        if yy < 0 || yy >= h || xx < 0 || xx >= w { break }
                        if !mask[yy * w + xx] { far = k; break }
                    }
                    reach[p * 8 + q] = Float(far) * Self.step[q]
                    if far > 0 { least = min(least, Float(far) * Self.step[q]) }
                    for i in 0..<3 {
                        let yy = PatchMath.limit(y + dy * (far + i), 0, h - 1), xx = PatchMath.limit(x + dx * (far + i), 0, w - 1)
                        samples[p * 24 + q * 3 + i] = Int32((yy * w + xx) * 3)
                    }
                }
                near[p] = least
            }
            self.places = places
            self.samples = samples
            self.reach = reach
            self.near = near
            soft = near.map { PatchMath.limit(($0 - Float(2 * scale)) / Float(5 * scale), 0, 1) }
            grain = near.map { PatchMath.limit(($0 - Float(4 * scale)) / Float(5 * scale), 0, 1) }
            hasSoft = soft.contains { $0 > 0 }
            hasGrain = grain.contains { $0 > 0 }
        }

        /// Copie de l'image avec les pixels masqués remplis ; loin des bords, les stries sont lissées.
        func fill(_ image: [Float]) -> [Float] {
            var out = image
            image.withUnsafeBufferPointer { image in
                samples.withUnsafeBufferPointer { samples in
                    reach.withUnsafeBufferPointer { reach in
                        out.withUnsafeMutableBufferPointer { out in
                            for p in places.indices {
                                var r: Float = 0, g: Float = 0, b: Float = 0, weights: Float = 1e-9
                                for pair in 0..<4 {
                                    let q = pair * 2
                                    let n1 = reach[p * 8 + q], n2 = reach[p * 8 + q + 1]
                                    if n1 <= 0 && n2 <= 0 { continue }
                                    let s = p * 24 + q * 3
                                    let i0 = Int(samples[s]), i1 = Int(samples[s + 1]), i2 = Int(samples[s + 2])
                                    let j0 = Int(samples[s + 3]), j1 = Int(samples[s + 4]), j2 = Int(samples[s + 5])
                                    let r1 = (image[i0] + image[i1] + image[i2]) / 3
                                    let r2 = (image[j0] + image[j1] + image[j2]) / 3
                                    let g1 = (image[i0 + 1] + image[i1 + 1] + image[i2 + 1]) / 3
                                    let g2 = (image[j0 + 1] + image[j1 + 1] + image[j2 + 1]) / 3
                                    let b1 = (image[i0 + 2] + image[i1 + 2] + image[i2 + 2]) / 3
                                    let b2 = (image[j0 + 2] + image[j1 + 2] + image[j2 + 2]) / 3
                                    if n1 > 0 && n2 > 0 {
                                        let span = max(n1 + n2, 1)
                                        let apart = (abs(r1 - r2) + abs(g1 - g2) + abs(b1 - b2)) / 30
                                        let weight = 1 / (span * span) / (1 + apart * apart)
                                        r += (r1 * n2 + r2 * n1) / span * weight
                                        g += (g1 * n2 + g2 * n1) / span * weight
                                        b += (b1 * n2 + b2 * n1) / span * weight
                                        weights += weight
                                    } else {
                                        let one = n1 > 0
                                        let length = 3 * (one ? n1 : n2) + 1
                                        let weight = 1 / (length * length)
                                        r += (one ? r1 : r2) * weight
                                        g += (one ? g1 : g2) * weight
                                        b += (one ? b1 : b2) * weight
                                        weights += weight
                                    }
                                }
                                let at = places[p] * 3
                                out[at] = r / weights
                                out[at + 1] = g / weights
                                out[at + 2] = b / weights
                            }
                        }
                    }
                }
            }
            guard hasSoft else { return out }
            let calm = PatchMath.smooth(out, w, h, scale)
            for p in places.indices where soft[p] > 0 {
                let at = places[p] * 3
                for c in at..<(at + 3) { out[c] += (calm[c] - out[c]) * soft[p] }
            }
            return out
        }
    }

    /// Pixels masqués de chaque image : valeur lue et valeur annoncée par les voisins.
    private struct Gaps {
        let filler: Filler
        let read: [[Float]]
        let told: [[Float]]

        init(_ images: [Patch], _ mask: [Bool], _ scale: Int) {
            let filler = Filler(mask, images[0].width, images[0].height, scale)
            func pick(_ data: [Float]) -> [Float] {
                var out = [Float](repeating: 0, count: filler.places.count * 3)
                for (p, place) in filler.places.enumerated() { for c in 0..<3 { out[p * 3 + c] = data[place * 3 + c] } }
                return out
            }
            self.filler = filler
            read = images.map { pick($0.data) }
            told = images.map { pick(filler.fill($0.data)) }
        }

        func mean(_ list: [[Float]]) -> [Float] {
            var sum = [Double](repeating: 0, count: filler.places.count * 3)
            for values in list { for i in sum.indices { sum[i] += Double(values[i]) } }
            return sum.map { Float($0 / Double(list.count)) }
        }

        /// Écart moyen dans le temps (valeur lue moins valeur annoncée).
        func bias() -> [Float] { zip(mean(read), mean(told)).map { $0 - $1 } }

        func largest() -> [Float] {
            let b = bias()
            return filler.places.indices.map { max(abs(b[$0 * 3]), abs(b[$0 * 3 + 1]), abs(b[$0 * 3 + 2])) }
        }
    }

    // MARK: Forme du logo

    /// Moyenne et mouvement (écart-type moyen des trois couleurs) de chaque pixel dans le temps.
    private static func overTime(_ images: [Patch]) -> (mean: [Float], move: [Float]) {
        let size = images[0].data.count
        var sum = [Double](repeating: 0, count: size)
        var square = sum
        for image in images { for i in 0..<size { let v = Double(image.data[i]); sum[i] += v; square[i] += v * v } }
        let n = Double(images.count)
        let move = (0..<(size / 3)).map { p -> Float in
            var total = 0.0
            for c in 0..<3 { let m = sum[p * 3 + c] / n; total += max(0, square[p * 3 + c] / n - m * m).squareRoot() }
            return Float(total / 3)
        }
        return (sum.map { Float($0 / n) }, move)
    }

    private static func relief(_ mean: [Float], _ w: Int, _ h: Int, _ radius: Int) -> [Float] {
        let calm = PatchMath.blur(mean, w, h, 3, radius)
        return (0..<(w * h)).map { p in
            max(abs(mean[p * 3] - calm[p * 3]), abs(mean[p * 3 + 1] - calm[p * 3 + 1]), abs(mean[p * 3 + 2] - calm[p * 3 + 2]))
        }
    }

    /// Forme du logo dans la zone `box`. `beside` : la même surface juste à côté, sans logo, qui sert d'étalon.
    private static func findMask(_ images: [Patch], _ beside: [Patch], _ box: [Int], _ scale: Int) -> [Bool] {
        let w = images[0].width, h = images[0].height
        let zone = (0..<(w * h)).map { i -> Bool in
            let x = i % w, y = i / w
            return x >= box[0] && x < box[2] && y >= box[1] && y < box[3]
        }
        let radius = Int(max(4.0, min(30.0 * Double(scale), Double(box[3] - box[1]) * 0.35)))
        let here = overTime(images), there = overTime(beside)
        let shape = relief(here.mean, w, h, radius)
        let limit = max(7, PatchMath.quantile(relief(there.mean, w, h, radius), 0.97))
        let rest = PatchMath.quantile(there.move, 0.1)
        var mask = PatchMath.despeckle(zone.indices.map { zone[$0] && (shape[$0] > limit || (here.move[$0] < 0.45 * rest && rest > 6)) }, w, h)
        if mask.lazy.filter({ $0 }).count < 12 { return mask }
        let room = PatchMath.dilate(zone, w, h, 6 * scale)
        for _ in 0..<4 {
            var wide = PatchMath.dilate(mask, w, h, 4 * scale)
            for i in wide.indices { wide[i] = wide[i] && room[i] }
            let gaps = Gaps(images, wide, scale)
            let gap = gaps.largest()
            let level = PatchMath.limit(PatchMath.quantile(Gaps(beside, wide, scale).largest(), 0.97) * 1.15, 5, 45)
            var next = [Bool](repeating: false, count: w * h)
            for (p, place) in gaps.filler.places.enumerated() where gap[p] > level { next[place] = true }
            next = PatchMath.despeckle(next, w, h)
            // Les miettes loin du logo ne comptent pas.
            let least = max(10, 0.01 * Double(next.lazy.filter { $0 }.count))
            var kept = [Bool](repeating: false, count: w * h)
            for group in PatchMath.groups(PatchMath.dilate(next, w, h, 2 * scale), w, h) {
                let own = group.filter { next[$0] }
                if Double(own.count) >= least { for i in own { kept[i] = true } }
            }
            let changed = kept.indices.lazy.filter { kept[$0] != mask[$0] }.count
            let same = Double(changed) < 0.01 * Double(max(mask.lazy.filter { $0 }.count, 1))
            mask = kept
            if same || !mask.contains(true) { break }
        }
        return mask
    }

    /// Masque élargi à l'ombre et au halo de compression autour du logo.
    private static func shade(_ images: [Patch], _ beside: [Patch], _ core: [Bool], _ scale: Int) -> [Bool] {
        let w = images[0].width, h = images[0].height
        let base = PatchMath.dilate(core, w, h, 2 * scale)
        let wide = PatchMath.dilate(core, w, h, 9 * scale)
        let room = PatchMath.dilate(core, w, h, 7 * scale)
        let edge = core.indices.map { wide[$0] && !core[$0] ? Float(1) : 0 }
        let weight = PatchMath.blur(edge, w, h, 1, 2 * scale)
        func bias(_ set: [Patch]) -> [Float] {
            let gaps = Gaps(set, wide, scale)
            let gap = gaps.bias()
            var level = [Float](repeating: 0, count: w * h)
            for (p, i) in gaps.filler.places.enumerated() { level[i] = (gap[p * 3] + gap[p * 3 + 1] + gap[p * 3 + 2]) / 3 * edge[i] }
            let calm = PatchMath.blur(level, w, h, 1, 2 * scale)
            return level.indices.map { abs(calm[$0] / max(weight[$0], 1e-3)) * edge[$0] }
        }
        let shadow = bias(images), usual = bias(beside)
        let around = edge.indices.filter { edge[$0] > 0 }
        let limit = around.isEmpty ? 1 : max(1, PatchMath.quantile(around.map { usual[$0] }, 0.9))
        return core.indices.map { base[$0] || (room[$0] && shadow[$0] > limit) }
    }
}

/// Une zone à nettoyer et la surface voisine, de même taille, qui sert d'étalon et de grain. En pixels de la vidéo.
struct RepairArea {
    let scale: Int
    let left: Int
    let top: Int
    let width: Int
    let height: Int
    /// Haut de la surface voisine.
    let besideTop: Int
    let inner: [Int]

    /// `box` : gauche, haut, droite, bas, en proportions de l'image.
    init(box: [Double], videoWidth: Int, videoHeight: Int, others: [[Double]]) {
        let scale = max(1, Int((Double(max(videoWidth, videoHeight)) / 1280).rounded()))
        let pad = 16 * scale
        let vw = Double(videoWidth), vh = Double(videoHeight)
        let x0 = Int(box[0] * vw), y0 = Int(box[1] * vh)
        let x1 = Int((box[2] * vw).rounded(.up)), y1 = Int((box[3] * vh).rounded(.up))
        let left = max(0, x0 - pad) / 2 * 2, top = max(0, y0 - pad) / 2 * 2
        let width = min(videoWidth, (x1 + pad + 1) / 2 * 2) - left
        let height = min(min(videoHeight, (y1 + pad + 1) / 2 * 2) - top, videoHeight / 4 * 2)
        let above = top - height >= 0
        let below = top + 2 * height <= videoHeight
        let clash = others.contains { min($0[3] * vh, Double(top + 2 * height)) > max($0[1] * vh, Double(top + height)) }
        self.scale = scale
        self.left = left
        self.top = top
        self.width = width
        self.height = height
        besideTop = below && (!above || !clash) ? top + height : (above ? top - height : top)
        inner = [x0 - left, y0 - top, min(x1, videoWidth) - left, min(y1, top + height) - top]
    }
}
