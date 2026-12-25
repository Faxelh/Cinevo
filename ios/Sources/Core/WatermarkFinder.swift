import Foundation

/// Trouve les filigranes tout seul, sans framework d'Apple (même calcul que WatermarkFinder.kt et watermark.py).
///
/// Un vrai logo garde le même relief, au même endroit, pendant que ce qui l'entoure change ; ou bien il apparaît et
/// disparaît d'un coup alors que le reste ne bouge pas. On travaille sur des images grises réduites, cinq par seconde.
final class WatermarkFinder {
    struct Zone {
        let px: [Int]
        /// Présence dans chaque image.
        let on: [Bool]
        var score: Float
        /// Gauche, haut, droite, bas (proportions).
        var box: [Double] = []
        var sure = false
        var share: Float { Float(on.lazy.filter { $0 }.count) / Float(on.count) }
    }

    /// Force minimale d'un candidat.
    private static let least: Float = 14

    private let frames: [[UInt8]]
    private let w: Int
    private let h: Int
    private let fps: Float
    private let count: Int
    private let unit: Float

    init(frames: [[UInt8]], width: Int, height: Int, fps: Float) {
        self.frames = frames
        w = width
        h = height
        self.fps = fps
        count = frames.count
        unit = Float(min(width, height)) / 40
    }

    /// Passages regardés, (début, durée) en secondes : tout jusqu'à 30 s, sinon trois passages de 10 s.
    static func spans(_ duration: Double) -> [(start: Double, length: Double)] {
        duration <= 30 ? [(0, max(duration, 0.5))] : (0..<3).map { ((duration - 10) * Double($0) / 2, 10) }
    }

    func detect() -> [Zone] {
        guard count >= 5 else { return [] }
        let area = w * h
        let length = min(count, max(6, Int(3 * fps)))
        let starts = Array(stride(from: 0, to: max(1, count - length + 1), by: max(1, length / 2)))
        let spans = starts.map { ($0, $0 + length) } + (count > length ? [(0, count)] : [])
        var candidates: [(box: [Int], start: Int)] = []
        for (a, b) in spans {            // le même relief, dans le même sens, pendant toute la tranche
            let (size, same) = steadiness(a, b)
            for limit in [Float(9), 18] {
                let mask = (0..<area).map { size[$0] > limit && same[$0] > 0.8 }
                candidates += boxes(mask, size).map { ($0, a) }
            }
        }
        let stats = starts.map { overTime($0, $0 + length) }
        if starts.count > 2 {
            for k in 0..<(starts.count - 2) {   // une petite zone apparaît ou disparaît d'un coup
                let one = stats[k], two = stats[k + 2]
                let jump = (0..<area).map { abs(two.mean[$0] - one.mean[$0]) }
                let mask = (0..<area).map { jump[$0] > 12 && max(one.move[$0], two.move[$0]) < 0.6 * jump[$0] }
                if Float(mask.lazy.filter { $0 }.count) < 0.06 * Float(area) {
                    for box in boxes(mask, jump) { candidates += [(box, starts[k]), (box, starts[k + 2])] }
                }
            }
        }
        var seen: [(box: [Int], start: Int)] = []
        var zones: [Zone] = []
        let pad = Int((unit * 0.6).rounded())
        for (box, start) in candidates {
            if seen.contains(where: { $0.start == start && Self.overlap(box, $0.box).union > 0.6 }) { continue }
            seen.append((box, start))
            let px = [max(0, box[0] - pad), max(0, box[1] - pad), min(w, box[2] + pad), min(h, box[3] + pad)]
            if let zone = measure(px, start, min(count, start + length)) { zones.append(zone) }
        }
        zones.sort { $0.score > $1.score }
        var alone: [Zone] = []
        for zone in zones where alone.allSatisfy({ let o = Self.overlap(zone.px, $0.px); return o.union < 0.12 && o.small < 0.6 }) { alone.append(zone) }
        zones = join(Array(alone.prefix(14)))
        guard !zones.isEmpty else { return [] }
        // Un logo présent du début à la fin l'emporte sur un détail du décor.
        func rank(_ zone: Zone) -> Float { zone.score * (zone.share >= 0.85 ? 1.5 : 1) }
        zones.sort { rank($0) > rank($1) }
        var best = zones[0]
        best.sure = (best.share >= 0.85 && best.score >= 2 * Self.least) || best.score >= 60
        if !best.sure && best.score < 2.5 * Self.least { return [] }
        var kept = [best]
        for zone in zones.dropFirst() where best.sure && kept.count < 6 && zone.score >= 0.55 * best.score {
            let agree = Float((0..<count).lazy.filter { zone.on[$0] == best.on[$0] }.count) / Float(count)
            let both = Float((0..<count).lazy.filter { zone.on[$0] && best.on[$0] }.count) / Float(count)
            if zone.share >= 0.85 || agree > 0.92 || both < 0.06 {
                var other = zone
                other.sure = true
                kept.append(other)
            }
        }
        // Un peu de marge : les bords des lettres se perdent dans l'image réduite.
        let mx = Double(unit) * 1.2, my = Double(unit) * 0.6, dw = Double(w), dh = Double(h)
        return kept.map { zone in
            var zone = zone
            zone.box = [max(0, Double(zone.px[0]) - mx) / dw, max(0, Double(zone.px[1]) - my) / dh,
                        min(dw, Double(zone.px[2]) + mx) / dw, min(dh, Double(zone.px[3]) + my) / dh]
            return zone
        }
    }

    /// Dans quelles images le contenu fixe d'une zone tracée à la main est là. Toutes, si rien de net.
    func presence(_ box: [Double]) -> [Bool] {
        let all = [Bool](repeating: true, count: count)
        let x0 = max(1, Int(box[0] * Double(w))), y0 = max(1, Int(box[1] * Double(h)))
        let x1 = min(w - 1, Int((box[2] * Double(w)).rounded(.up))), y1 = min(h - 1, Int((box[3] * Double(h)).rounded(.up)))
        guard x1 - x0 >= 2, y1 - y0 >= 2, count >= 4 else { return all }
        let px = [x0, y0, x1, y1]
        let length = min(count, max(4, Int(2 * fps)))
        var best: Float = 0
        var on = all
        for start in stride(from: 0, to: max(1, count - length + 1), by: max(1, length / 2)) {
            let mark = self.mark(px, Array(start..<(start + length)))
            let power = Self.energy(mark)
            let found = Self.steady((0..<count).map { dot($0, px, mark) / (power + 1e-3) > 0.55 })
            let seen = found.lazy.filter { $0 }.count
            let force = (power / Float(mark.a.count)).squareRoot() * (Float(seen) / Float(count)).squareRoot()
            if force > best, seen >= 4 { best = force; on = found }
        }
        return best > 2 ? on : all
    }

    // MARK: Relief

    /// Dégradé horizontal et vertical d'un pixel (nul au bord).
    @inline(__always)
    private func slope(_ f: UnsafeBufferPointer<UInt8>, _ x: Int, _ y: Int) -> (Float, Float) {
        let i = y * w + x
        let dx = x > 0 && x < w - 1 ? Float(Int(f[i + 1]) - Int(f[i - 1])) : 0
        let dy = y > 0 && y < h - 1 ? Float(Int(f[i + w]) - Int(f[i - w])) : 0
        return (dx, dy)
    }

    /// Relief moyen de chaque pixel, et sa constance (1 : toujours le même).
    private func steadiness(_ a: Int, _ b: Int) -> (size: [Float], same: [Float]) {
        var sx = [Float](repeating: 0, count: w * h), sy = sx, total = sx
        for t in a..<b {
            frames[t].withUnsafeBufferPointer { f in
                for y in 0..<h {
                    for x in 0..<w {
                        let (dx, dy) = slope(f, x, y)
                        if dx == 0 && dy == 0 { continue }
                        let i = y * w + x
                        sx[i] += dx
                        sy[i] += dy
                        total[i] += (dx * dx + dy * dy).squareRoot()
                    }
                }
            }
        }
        let n = Float(b - a)
        var size = sx, same = sx
        for i in size.indices {
            size[i] = (sx[i] * sx[i] + sy[i] * sy[i]).squareRoot() / n
            same[i] = size[i] / (total[i] / n + 2)
        }
        return (size, same)
    }

    private typealias Mark = (a: [Float], b: [Float])

    /// Relief moyen de la zone sur ces images.
    private func mark(_ px: [Int], _ times: [Int]) -> Mark {
        let bw = px[2] - px[0]
        var a = [Float](repeating: 0, count: bw * (px[3] - px[1])), b = a
        for t in times {
            frames[t].withUnsafeBufferPointer { f in
                for y in px[1]..<px[3] {
                    for x in px[0]..<px[2] {
                        let (dx, dy) = slope(f, x, y)
                        let i = (y - px[1]) * bw + x - px[0]
                        a[i] += dx
                        b[i] += dy
                    }
                }
            }
        }
        let n = Float(max(1, times.count))
        for i in a.indices { a[i] /= n; b[i] /= n }
        return (a, b)
    }

    private static func energy(_ mark: Mark) -> Float {
        var sum = 0.0
        for i in mark.a.indices { sum += Double(mark.a[i] * mark.a[i] + mark.b[i] * mark.b[i]) }
        return Float(sum)
    }

    private func dot(_ t: Int, _ px: [Int], _ mark: Mark) -> Float {
        let bw = px[2] - px[0]
        var sum = 0.0
        frames[t].withUnsafeBufferPointer { f in
            for y in px[1]..<px[3] {
                for x in px[0]..<px[2] {
                    let (dx, dy) = slope(f, x, y)
                    let i = (y - px[1]) * bw + x - px[0]
                    sum += Double(dx * mark.a[i] + dy * mark.b[i])
                }
            }
        }
        return Float(sum)
    }

    /// Dans quelles images le candidat est là, et s'il se comporte comme un logo.
    private func measure(_ px: [Int], _ start: Int, _ end: Int) -> Zone? {
        let bw = px[2] - px[0]
        var mark = self.mark(px, Array(start..<end))
        let own = (0..<count).map { t -> Float in
            var sum = 0.0
            frames[t].withUnsafeBufferPointer { f in
                for y in px[1]..<px[3] { for x in px[0]..<px[2] { let (dx, dy) = slope(f, x, y); sum += Double(dx * dx + dy * dy) } }
            }
            return Float(sum)
        }
        var gain: [Float] = []
        var on: [Bool] = []
        for _ in 0..<2 {
            let power = Self.energy(mark)
            let dots = (0..<count).map { dot($0, px, mark) }
            gain = dots.map { $0 / (power + 1e-3) }
            on = Self.steady((0..<count).map { gain[$0] > 0.55 && dots[$0] / ((own[$0] * power).squareRoot() + 1e-3) > 0.3 })
            let times = on.indices.filter { on[$0] }
            if times.count < 4 { return nil }
            mark = self.mark(px, times)
        }
        let times = on.indices.filter { on[$0] }
        let seen = times.count
        guard Float(seen) >= max(5, 0.08 * Float(count)) else { return nil }
        // Ce qui entoure le logo change-t-il pendant qu'il tient ?
        let ring = Int((unit * 2).rounded())
        var moves: [Float] = []
        for y in max(0, px[1] - ring)..<min(h, px[3] + ring) {
            for x in max(0, px[0] - ring)..<min(w, px[2] + ring) {
                if x >= px[0] && x < px[2] && y >= px[1] && y < px[3] { continue }
                var sum = 0.0, square = 0.0
                for t in times { let v = Double(frames[t][y * w + x]); sum += v; square += v * v }
                let mean = sum / Double(seen)
                moves.append(Float(max(0, square / Double(seen) - mean * mean).squareRoot()))
            }
        }
        guard !moves.isEmpty else { return nil }
        let change = PatchMath.median(moves)
        let size = mark.a.indices.map { (mark.a[$0] * mark.a[$0] + mark.b[$0] * mark.b[$0]).squareRoot() }
        let level = PatchMath.quantile(size, 0.85)
        var same = 0.0, force = 0.0, strong = 0
        for i in size.indices where size[i] > level {
            var total = 0.0
            for t in times {
                frames[t].withUnsafeBufferPointer { f in
                    let (dx, dy) = slope(f, px[0] + i % bw, px[1] + i / bw)
                    total += Double((dx * dx + dy * dy).squareRoot())
                }
            }
            same += Double(size[i]) / (total / Double(seen) + 1)
            force += Double(size[i])
            strong += 1
        }
        guard strong > 0 else { return nil }
        same /= Double(strong)
        force /= Double(strong)
        guard same >= 0.72 else { return nil }
        var proof = PatchMath.limit((change - 5) / 12, 0, 1)
        let edges = (0..<(count - 1)).filter { on[$0] != on[$0 + 1] }
        if count - seen >= 5 && !edges.isEmpty {
            // Il apparaît ou disparaît alors que le reste de l'image ne change pas.
            var jump = 0.0
            for i in edges {
                let a = frames[min(count - 1, i + 2)], b = frames[max(0, i - 1)]
                var sum = 0
                for k in a.indices { sum += abs(Int(a[k]) - Int(b[k])) }
                jump += Double(sum) / Double(a.count)
            }
            jump /= Double(edges.count)
            let present = times.map { gain[$0] }
            let absent = on.indices.filter { !on[$0] }.map { gain[$0] }
            if jump < 14, PatchMath.quantile(present, 0.3) > 0.75 {
                proof = max(proof, 0.9 * PatchMath.limit(1 - PatchMath.median(absent) / 0.4, 0, 1))
            }
        }
        let share = Double(seen) / Double(count)
        let long = min(1, Double(seen) / (2 * Double(fps))).squareRoot()
        let score = Float(force * same * same * Double(proof) * long * (0.6 + 0.4 * share))
        return score >= Self.least ? Zone(px: px, on: on, score: score) : nil
    }

    // MARK: Rectangles

    /// Le logo et le pseudo juste dessous, au même rythme, ne font qu'une zone.
    private func join(_ list: [Zone]) -> [Zone] {
        var zones = list
        func pair() -> (Int, Int, [Int])? {
            for i in zones.indices {
                for j in zones.indices where j > i {
                    let a = zones[i].px, b = zones[j].px
                    let apart = max(max(a[0], b[0]) - min(a[2], b[2]), max(a[1], b[1]) - min(a[3], b[3]))
                    let box = [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3])]
                    let agree = Float((0..<count).lazy.filter { zones[i].on[$0] == zones[j].on[$0] }.count) / Float(count)
                    if Float(apart) < unit * 1.5, agree > 0.92, Float(box[2] - box[0]) <= 0.65 * Float(w),
                       Float(box[3] - box[1]) <= 0.3 * Float(h) { return (i, j, box) }
                }
            }
            return nil
        }
        while let (i, j, box) = pair() {
            zones[i] = Zone(px: box, on: zones[i].on, score: max(zones[i].score, zones[j].score) * 1.1)
            zones.remove(at: j)
        }
        return zones.sorted { $0.score > $1.score }
    }

    /// Rectangles des groupes de pixels (lettres reliées entre elles), les plus nets d'abord.
    private func boxes(_ mask: [Bool], _ force: [Float]) -> [[Int]] {
        let ry = max(1, Int((unit * 0.6).rounded())), rx = Int((unit * 1.3).rounded())
        var tall = [Bool](repeating: false, count: w * h), wide = tall
        for x in 0..<w {
            var last = -99_999
            for y in 0..<(h + ry) {
                if y < h, mask[y * w + x] { last = y }
                let at = y - ry
                if at >= 0, last >= at - ry { tall[at * w + x] = true }
            }
        }
        for y in 0..<h {
            var last = -99_999
            for x in 0..<(w + rx) {
                if x < w, tall[y * w + x] { last = x }
                let at = x - rx
                if at >= 0, last >= at - rx { wide[y * w + at] = true }
            }
        }
        var out: [(force: Double, box: [Int])] = []
        for group in PatchMath.groups(wide, w, h) {
            let own = group.filter { mask[$0] }
            if Float(own.count) < unit * 2 { continue }
            var box = [w, h, 0, 0]
            var sum = 0.0
            for i in own {
                box = [min(box[0], i % w), min(box[1], i / w), max(box[2], i % w + 1), max(box[3], i / w + 1)]
                sum += Double(force[i])
            }
            let bw = Float(box[2] - box[0]), bh = Float(box[3] - box[1])
            if bw > 0.65 * Float(w) || bh > 0.3 * Float(h) || bw < unit || bh < unit * 0.6 { continue }
            out.append((sum, box))
        }
        return out.sorted { $0.force > $1.force }.prefix(6).map(\.box)
    }

    /// Moyenne et écart-type de chaque pixel.
    private func overTime(_ a: Int, _ b: Int) -> (mean: [Float], move: [Float]) {
        var sum = [Double](repeating: 0, count: w * h), square = sum
        for t in a..<b { for (i, v) in frames[t].enumerated() { let v = Double(v); sum[i] += v; square[i] += v * v } }
        let n = Double(b - a)
        return (sum.map { Float($0 / n) }, sum.indices.map { let m = sum[$0] / n; return Float(max(0, square[$0] / n - m * m).squareRoot()) })
    }

    /// (surface commune / réunion, surface commune / plus petite)
    static func overlap(_ a: [Int], _ b: [Int]) -> (union: Float, small: Float) {
        let x = Float(max(0, min(a[2], b[2]) - max(a[0], b[0])) * max(0, min(a[3], b[3]) - max(a[1], b[1])))
        let one = Float((a[2] - a[0]) * (a[3] - a[1])), two = Float((b[2] - b[0]) * (b[3] - b[1]))
        return (x / (one + two - x + 1e-6), x / max(1, min(one, two)))
    }

    /// Médiane sur 5 images : un avis isolé ne compte pas.
    static func steady(_ flags: [Bool]) -> [Bool] {
        flags.indices.map { t in (-2...2).lazy.filter { flags[min(max(t + $0, 0), flags.count - 1)] }.count >= 3 }
    }
}
