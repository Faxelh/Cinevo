import Foundation

/// « Voix claire » : dialogues renforcés, sons forts adoucis, pendant la lecture seulement.
/// Calcul seul (essayé par GitHub sans téléphone) ; le branchement au lecteur est dans VoiceTap.swift.
/// Mêmes réglages que voiceclear.py (Windows).
final class VoiceFilter {
    /// Gain (dB) selon le niveau (dB) : le souffle n'est pas monté, les voix faibles gagnent 8 dB, les sons forts en perdent.
    static let curve: [(level: Float, gain: Float)] = [(-60, 0), (-45, 8), (-28, 8), (0, -6)]

    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0

        mutating func run(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }

        /// Cloche (peaking) et plateau grave (low shelf), formules usuelles de l'« Audio EQ Cookbook ».
        static func peak(_ frequency: Float, _ gain: Float, _ q: Float, _ rate: Float) -> Biquad {
            let a = powf(10, gain / 40), w = 2 * Float.pi * frequency / rate, alpha = sinf(w) / (2 * q)
            let a0 = 1 + alpha / a
            return Biquad(b0: (1 + alpha * a) / a0, b1: -2 * cosf(w) / a0, b2: (1 - alpha * a) / a0, a1: -2 * cosf(w) / a0, a2: (1 - alpha / a) / a0)
        }

        static func lowShelf(_ frequency: Float, _ gain: Float, _ rate: Float) -> Biquad {
            let a = powf(10, gain / 40), w = 2 * Float.pi * frequency / rate, c = cosf(w)
            let beta = 2 * sqrtf(a) * (sinf(w) / 2 * sqrtf(2))
            let a0 = (a + 1) + (a - 1) * c + beta
            return Biquad(b0: a * ((a + 1) - (a - 1) * c + beta) / a0, b1: 2 * a * ((a - 1) - (a + 1) * c) / a0,
                          b2: a * ((a + 1) - (a - 1) * c - beta) / a0, a1: -2 * ((a - 1) + (a + 1) * c) / a0,
                          a2: ((a + 1) + (a - 1) * c - beta) / a0)
        }
    }

    private var presence: [Biquad] = []
    private var bass: [Biquad] = []
    private var attack: Float = 0, release: Float = 0
    private var power: Float = 0
    private var gain: Float = 1

    static func gain(at level: Float) -> Float {
        guard level > curve[0].level else { return curve[0].gain }
        for i in 1..<curve.count where level <= curve[i].level {
            let a = curve[i - 1], b = curve[i]
            return a.gain + (b.gain - a.gain) * (level - a.level) / (b.level - a.level)
        }
        return curve[curve.count - 1].gain
    }

    func prepare(rate: Double, channels: Int) {
        let rate = Float(max(8000, rate))
        presence = Array(repeating: .peak(min(2500, rate * 0.4), 4, 0.8, rate), count: max(1, channels))
        bass = Array(repeating: .lowShelf(120, -4, rate), count: max(1, channels))
        attack = expf(-1 / (0.010 * rate))
        release = expf(-1 / (0.250 * rate))
        power = 0
        gain = 1
    }

    /// Un canal par pointeur, `stride` : 1 si les canaux sont séparés, leur nombre s'ils sont mélangés. Aucune mémoire réservée ici.
    func process(_ channels: UnsafeBufferPointer<UnsafeMutablePointer<Float>>, frames: Int, stride: Int = 1) {
        let count = min(channels.count, presence.count)
        guard count > 0 else { return }
        for frame in 0..<frames {
            let at = frame * stride
            var loudest: Float = 0
            for c in 0..<count {
                let sample = presence[c].run(bass[c].run(channels[c][at]))
                channels[c][at] = sample
                loudest = max(loudest, sample * sample)
            }
            let keep = loudest > power ? attack : release
            power = keep * power + (1 - keep) * loudest
            // Niveau relu tous les 16 échantillons : l'oreille n'y entend rien, le calcul est 16 fois plus léger.
            if frame & 15 == 0 { gain = powf(10, Self.gain(at: 10 * log10f(power + 1e-9)) / 20) }
            for c in 0..<count {
                let value = channels[c][at] * gain
                // Jamais de saturation : la fin de course est arrondie.
                let size = abs(value)
                channels[c][at] = size <= 0.8 ? value : (value < 0 ? -1 : 1) * (0.8 + 0.19 * tanhf((size - 0.8) / 0.19))
            }
        }
    }
}
