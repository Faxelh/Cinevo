import Foundation

/// Empreinte de reconnaissance (Swift pur, sans framework d'Apple, pour être testée seule).
///
/// Dans chaque tranche de 64 ms, on ne regarde que le relief local du son : chaque fréquence est comparée à ses
/// voisines. La couleur d'un haut-parleur ou d'un micro ne compte donc plus. Les sommets de ce relief, reliés deux
/// par deux, forment les empreintes : (fréquence 1, fréquence 2, écart).
///
/// Mêmes réglages que Fingerprint.kt (Android). Mesuré sur de vrais morceaux rejoués par un haut-parleur de
/// téléphone, avec écho et bruit : le bon morceau est retrouvé en 5 secondes dans plus de neuf cas sur dix.
enum Fingerprint {
    static let rate = 16_000
    static let hop = 1024
    private static let fft = 2048
    private static let low = 20
    private static let bins = 512
    private static let around = 10
    private static let smooth = 16
    private static let floorLevel: Float = 0.25
    private static let maxGap = 30
    private static let span = 128
    private static let common = 2_000
    private static let minimum = 36
    /// Avec très peu de morceaux, le bruit de fond ne se mesure pas : on demande plus.
    private static let fewSongs = 45

    /// Décalages essayés à l'écoute : l'extrait ne commence jamais pile au même endroit que les tranches du morceau.
    static let shifts = [0, 256, 512, 768]

    static var frameSeconds: Double { Double(hop) / Double(rate) }

    private static let window: [Double] = (0..<fft).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(fft - 1)) }
    private static let cosTable: [Double] = (0..<(fft / 2)).map { cos(-2 * Double.pi * Double($0) / Double(fft)) }
    private static let sinTable: [Double] = (0..<(fft / 2)).map { sin(-2 * Double.pi * Double($0) / Double(fft)) }

    /// Morceau de la bibliothèque : peu d'empreintes, triées : empreinte << 32 | numéro << 16 | tranche.
    static func song(_ samples: [Float], number: UInt16) -> [UInt64] {
        var result = prints(samples, from: 0, top: 3, fan: 3)
        for i in result.indices {
            result[i] = (result[i] >> 16) << 32 | UInt64(number) << 16 | (result[i] & 0xFFFF)
        }
        result.sort()
        return result
    }

    /// Empreintes d'un son mono 16 kHz : empreinte << 16 | tranche. `top` sommets par tranche, `fan` liens par sommet.
    static func prints(_ samples: [Float], from start: Int, top: Int, fan: Int) -> [UInt64] {
        guard samples.count - start >= fft else { return [] }
        let frames = min(65_535, 1 + (samples.count - start - fft) / hop)
        // Sommets : `top` cases par tranche, -1 si vide.
        var peaks = [Int](repeating: -1, count: frames * top)
        var work = Work()
        var found = [Int](repeating: 0, count: bins)
        samples.withUnsafeBufferPointer { sound in
            for t in 0..<frames {
                // Deux tranches par FFT : à chaque tranche impaire, on calcule les deux suivantes.
                if t == 0 { relief(sound, start, 0, frames, &work) }
                if t % 2 == 1 { relief(sound, start, t + 1, frames, &work) }
                let here = (t & 3) * bins
                let before = ((t + 3) & 3) * bins
                let after = ((t + 1) & 3) * bins
                var count = 0
                work.rows.withUnsafeBufferPointer { rows in
                    work.tops.withUnsafeBufferPointer { tops in
                        for f in 0..<bins {
                            let level = rows[here + f]
                            if level > floorLevel, level >= tops[here + f], level >= tops[before + f], level >= tops[after + f] {
                                found[count] = f
                                count += 1
                            }
                        }
                        // Les plus hauts seulement, rangés du grave à l'aigu.
                        while count > top {
                            var lowest = 0
                            for i in 1..<count where rows[here + found[i]] < rows[here + found[lowest]] { lowest = i }
                            for i in lowest..<(count - 1) { found[i] = found[i + 1] }
                            count -= 1
                        }
                    }
                }
                for i in 0..<count { peaks[t * top + i] = found[i] }
            }
        }
        var out: [UInt64] = []
        out.reserveCapacity(frames * top * 2)
        for t in 0..<frames {
            for i in 0..<top {
                let f = peaks[t * top + i]
                if f < 0 { break }
                var linked = 0
                var gap = 1
                while gap <= maxGap, t + gap < frames, linked < fan {
                    for j in 0..<top {
                        let g = peaks[(t + gap) * top + j]
                        if g < 0 || linked >= fan { break }
                        if g - f < span, f - g < span {
                            let hash = UInt64(f) << 15 | UInt64(g) << 6 | UInt64(gap)
                            out.append(hash << 16 | UInt64(t))
                            linked += 1
                        }
                    }
                    gap += 1
                }
            }
        }
        return out
    }

    /// Mémoire de travail : quatre tranches suffisent (la précédente, celle qu'on regarde, et les deux suivantes).
    private struct Work {
        var re = [Double](repeating: 0, count: Fingerprint.fft)
        var im = [Double](repeating: 0, count: Fingerprint.fft)
        var sums = [Double](repeating: 0, count: Fingerprint.bins + 1)
        var rows = [Float](repeating: -9, count: 4 * Fingerprint.bins)
        var tops = [Float](repeating: -9, count: 4 * Fingerprint.bins)
    }

    /// Relief des tranches `t` et `t + 1`, calculées ensemble : une seule FFT pour deux sons réels.
    private static func relief(_ sound: UnsafeBufferPointer<Float>, _ start: Int, _ t: Int, _ frames: Int, _ work: inout Work) {
        let one = t < frames
        let two = t + 1 < frames
        let a = (t & 3) * bins
        let b = ((t + 1) & 3) * bins
        if !one { for i in 0..<bins { work.tops[a + i] = -9 } }
        if !two { for i in 0..<bins { work.tops[b + i] = -9 } }
        guard one else { return }
        let at = start + t * hop
        work.re.withUnsafeMutableBufferPointer { re in
            work.im.withUnsafeMutableBufferPointer { im in
                window.withUnsafeBufferPointer { window in
                    for k in 0..<fft {
                        re[k] = Double(sound[at + k]) * window[k]
                        im[k] = two ? Double(sound[at + hop + k]) * window[k] : 0
                    }
                }
                transform(re, im)
                work.rows.withUnsafeMutableBufferPointer { rows in
                    for i in 0..<bins {
                        let k = i + low
                        let m = fft - k
                        let ar = (re[k] + re[m]) / 2, ai = (im[k] - im[m]) / 2
                        let br = (im[k] + im[m]) / 2, bi = (re[m] - re[k]) / 2
                        rows[a + i] = Float(log10((ar * ar + ai * ai).squareRoot() + 1e-4))
                        if two { rows[b + i] = Float(log10((br * br + bi * bi).squareRoot() + 1e-4)) }
                    }
                }
            }
        }
        flatten(a, &work)
        if two { flatten(b, &work) }
    }

    /// Enlève la moyenne des fréquences voisines, puis note le maximum autour de chaque fréquence.
    private static func flatten(_ base: Int, _ work: inout Work) {
        work.rows.withUnsafeMutableBufferPointer { rows in
            work.tops.withUnsafeMutableBufferPointer { tops in
                work.sums.withUnsafeMutableBufferPointer { sums in
                    for i in 0..<bins { sums[i + 1] = sums[i] + Double(rows[base + i]) }
                    let first = Double(rows[base]), last = Double(rows[base + bins - 1])
                    for i in 0..<bins {
                        let lowEnd = i - smooth
                        let highEnd = i + smooth
                        var sum = sums[min(bins, highEnd + 1)] - sums[max(0, lowEnd)]
                        if lowEnd < 0 { sum -= Double(lowEnd) * first }
                        if highEnd >= bins { sum += Double(highEnd - bins + 1) * last }
                        tops[base + i] = Float(sum / Double(2 * smooth + 1))
                    }
                    for i in 0..<bins { rows[base + i] -= tops[base + i] }
                    for i in 0..<bins {
                        var best: Float = -9
                        for j in max(0, i - around)...min(bins - 1, i + around) where rows[base + j] > best { best = rows[base + j] }
                        tops[base + i] = best
                    }
                }
            }
        }
    }

    /// FFT en place (radix 2).
    private static func transform(_ re: UnsafeMutableBufferPointer<Double>, _ im: UnsafeMutableBufferPointer<Double>) {
        let n = fft
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { re.swapAt(i, j); im.swapAt(i, j) }
        }
        cosTable.withUnsafeBufferPointer { cosines in
            sinTable.withUnsafeBufferPointer { sines in
                var size = 2
                while size <= n {
                    let half = size / 2
                    let step = n / size
                    var i = 0
                    while i < n {
                        var k = 0
                        for m in i..<(i + half) {
                            let c = cosines[k], s = sines[k]
                            let tr = re[m + half] * c - im[m + half] * s
                            let ti = re[m + half] * s + im[m + half] * c
                            re[m + half] = re[m] - tr
                            im[m + half] = im[m] - ti
                            re[m] += tr
                            im[m] += ti
                            k += step
                        }
                        i += size
                    }
                    size *= 2
                }
            }
        }
    }

    /// Résultat d'une recherche : numéro du morceau, force, et décalage en tranches.
    struct Hit {
        let number: UInt16
        let score: Int
        let offset: Int
    }

    /// Au micro, on cherche plusieurs fois de suite. Un résultat très net suffit ; sinon il en faut deux d'accord
    /// (même morceau, qui avance au même rythme que l'écoute). Le hasard ne tombe pas deux fois au même endroit.
    struct Confirmation {
        private static let obvious = 70
        private var last: (number: UInt16, start: Double)?

        /// `position` : début de l'extrait dans le morceau ; `heard` : début de l'extrait dans l'écoute.
        mutating func accepts(number: UInt16, score: Int, position: Double, heard: Double) -> Bool {
            let start = position - heard
            defer { last = (number, start) }
            if score >= Self.obvious { return true }
            guard let last else { return false }
            return last.number == number && abs(last.start - start) < 0.3
        }
    }

    /// Cherche un extrait dans des listes triées d'empreintes (la grande, puis celles des derniers morceaux écoutés).
    /// Le bon morceau accumule beaucoup d'empreintes au même décalage ; le hasard, non.
    static func search(_ samples: [Float], in lists: [UnsafeBufferPointer<UInt64>], alive: (UInt16) -> Bool) -> Hit? {
        // Un vote par empreinte commune : numéro << 16 | décalage. Triés ensuite, donc sans table ni objets.
        var votes: [UInt32] = []
        votes.reserveCapacity(1 << 16)
        for shift in shifts {
            for print in prints(samples, from: shift, top: 5, fan: 12) {
                let hash = print >> 16
                let time = Int(print & 0xFFFF)
                for list in lists {
                    let from = first(in: list, atLeast: hash << 32, from: 0)
                    let to = first(in: list, atLeast: (hash + 1) << 32, from: from)
                    // Une empreinte présente partout ne dit rien : on l'ignore, sans avantager personne.
                    if to - from > common { continue }
                    var at = from
                    while at < to {
                        let value = list[at]
                        let offset = UInt32((Int(value & 0xFFFF) - time + 32_768) & 0xFFFF)
                        votes.append(UInt32((value >> 16) & 0xFFFF) << 16 | offset)
                        at += 1
                    }
                }
            }
        }
        votes.sort()
        var best: [Hit] = []
        var i = 0
        var previous: UInt32?
        var previousCount = 0
        while i < votes.count {
            let vote = votes[i]
            var j = i + 1
            while j < votes.count, votes[j] == vote { j += 1 }
            // L'extrait tombe entre deux tranches : on compte aussi le décalage voisin.
            let near = previous.map { $0 &+ 1 == vote && $0 >> 16 == vote >> 16 } ?? false
            let score = (j - i) + (near ? previousCount : 0)
            let hit = Hit(number: UInt16(vote >> 16), score: score, offset: Int(vote & 0xFFFF) - 32_768)
            if let last = best.last, last.number == hit.number {
                if score > last.score { best[best.count - 1] = hit }
            } else {
                best.append(hit)
            }
            previous = vote
            previousCount = j - i
            i = j
        }
        best.removeAll { !alive($0.number) }
        guard let winner = best.max(by: { $0.score < $1.score }), winner.score >= minimum else { return nil }
        let others = best.filter { $0.number != winner.number }.map(\.score).sorted()
        guard others.count >= 8, let second = others.last else { return winner.score >= fewSongs ? winner : nil }
        // Très au-dessus du bruit de fond, même si le titre existe en double (son et clip), ou loin devant le second.
        let noise = others[others.count / 2]
        return winner.score * 2 >= noise * 7 || winner.score * 10 >= second * 18 ? winner : nil
    }

    /// Première place dont la valeur atteint `key`.
    private static func first(in list: UnsafeBufferPointer<UInt64>, atLeast key: UInt64, from: Int) -> Int {
        var low = from
        var high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid] < key { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
