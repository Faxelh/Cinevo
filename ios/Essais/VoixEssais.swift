import Foundation

private func tone(_ frequency: Float, _ level: Float, seconds: Float = 1, rate: Float = 48_000) -> [Float] {
    (0..<Int(seconds * rate)).map { sinf(2 * Float.pi * frequency * Float($0) / rate) * level }
}

/// Gain mesuré (dB) sur la dernière moitié, et valeur la plus haute.
private func measure(_ input: [Float]) -> (gain: Float, peak: Float) {
    let filter = VoiceFilter()
    filter.prepare(rate: 48_000, channels: 1)
    var output = input
    output.withUnsafeMutableBufferPointer { buffer in
        let pointers = [buffer.baseAddress!]
        pointers.withUnsafeBufferPointer { filter.process($0, frames: buffer.count) }
    }
    func power(_ x: [Float]) -> Float { x.suffix(x.count / 2).reduce(0) { $0 + $1 * $1 } + 1e-12 }
    return (10 * log10f(power(output) / power(input)), output.map(abs).max() ?? 0)
}

func voiceTests() {
    let quiet = measure(tone(1500, 0.02)), loud = measure(tone(1500, 0.9)), rumble = measure(tone(50, 0.9))
    check(quiet.gain > 7 && quiet.gain < 14, "voix claire : une voix faible gagne \(Int(quiet.gain.rounded())) dB")
    check(loud.gain < -1, "voix claire : un son fort est adouci (\(Int(loud.gain.rounded())) dB)")
    check(rumble.gain < loud.gain - 2, "voix claire : les graves forts encore plus (\(Int(rumble.gain.rounded())) dB)")
    check(max(loud.peak, rumble.peak, measure(tone(2500, 1.5)).peak) <= 0.99, "voix claire : jamais de saturation")
    check(measure(tone(1500, 0.0005)).gain < 6, "voix claire : le souffle n'est pas monté")
    check(measure([Float](repeating: 0, count: 4800)).peak == 0, "voix claire : le silence reste silencieux")
    let levels = stride(from: Float(-90), through: 6, by: 1).map { $0 + VoiceFilter.gain(at: $0) }
    check(zip(levels, levels.dropFirst()).allSatisfy { $0 < $1 }, "voix claire : un son plus fort reste plus fort")
    let start = Date()
    _ = measure(tone(1500, 0.3, seconds: 10))
    print("voix claire : 10 s de son en \(Int(Date().timeIntervalSince(start) * 1000)) ms")
}
