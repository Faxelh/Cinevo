import Foundation

/// Petits « morceaux » fabriqués pour vérifier la reconnaissance (les mêmes sur Android : SelfTestSound.kt).
enum SelfTestSound {
    /// Suite d'accords tirés au sort, toujours les mêmes pour un même numéro.
    static func song(_ seed: Int, seconds: Int, rate: Int) -> [Float] {
        var state = UInt32(truncatingIfNeeded: seed &* 7919 &+ 17)
        func next(_ limit: UInt32) -> Int {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int((state >> 8) % limit)
        }
        var out = [Float](repeating: 0, count: seconds * rate)
        let step = rate / 4
        for beat in 0..<(seconds * 4) {
            for _ in 0..<3 {
                let note = 220 * pow(2, Double(next(36)) / 12)
                for harmonic in 1...3 {
                    let turn = 2 * Double.pi * note * Double(harmonic) / Double(rate)
                    let volume = 0.12 / Double(harmonic)
                    for i in 0..<step where beat * step + i < out.count {
                        let fade = exp(-3 * Double(i) / Double(step))
                        out[beat * step + i] += Float(volume * fade * sin(turn * Double(i)))
                    }
                }
            }
        }
        return out
    }

    /// Bruit ajouté à l'extrait, comme dans une pièce.
    static func noisy(_ sound: ArraySlice<Float>, amount: Float) -> [Float] {
        var state: UInt32 = 99
        var last: Float = 0
        return sound.map { value in
            state = state &* 1_664_525 &+ 1_013_904_223
            last = last * 0.7 + (Float(state >> 8) / Float(1 << 23) - 1) * 0.3
            return value * 0.3 + last * amount
        }
    }
}
