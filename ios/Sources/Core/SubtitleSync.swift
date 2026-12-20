import AVFoundation
import Foundation

/// Synchronisation automatique des sous-titres.
///
/// On relève, dix fois par seconde, où l'on entend de la voix dans la bande son (énergie des aigus
/// de la parole, comparée au niveau moyen des 30 secondes autour). On fait ensuite glisser les
/// sous-titres de −20 s à +20 s et on garde le décalage où les répliques tombent le plus souvent
/// sur de la voix, et le moins souvent sur du silence.
enum SubtitleSync {
    private static let rate = 8_000.0
    private static let step = 800            // 100 ms
    private static let maxSeconds = 1_800.0  // 30 minutes suffisent pour un décalage constant
    private static let range = 200           // ±20 s

    /// Décalage à appliquer (secondes, positif = sous-titres plus tard), ou nil si rien de fiable.
    static func offset(video url: URL, cues: [SubtitleCue]) async -> Double? {
        guard cues.count >= 8, let envelope = try? await envelope(url), envelope.count >= 600 else { return nil }
        return bestOffset(cues: cues, voice: voiced(envelope))
    }

    private static func voiced(_ env: [Double]) -> [Bool] {
        let logs = env.map { log($0 + 1e-9) }
        var prefix = [Double](repeating: 0, count: logs.count + 1)
        for i in logs.indices { prefix[i + 1] = prefix[i] + logs[i] }
        let half = 150
        return logs.indices.map { i in
            let from = max(0, i - half), to = min(logs.count, i + half)
            return logs[i] > (prefix[to] - prefix[from]) / Double(to - from) + 0.35
        }
    }

    private static func bestOffset(cues: [SubtitleCue], voice: [Bool]) -> Double? {
        let n = voice.count
        var cue = [Bool](repeating: false, count: n)
        for item in cues {
            let a = min(n, max(0, Int(item.start * 10)))
            let b = min(n, max(0, Int(item.end * 10)))
            if a < b { for i in a..<b { cue[i] = true } }
        }
        let indices = cue.indices.filter { cue[$0] }
        guard indices.count >= 100 else { return nil }
        var scores = [Double](repeating: 0, count: 2 * range + 1)
        for k in -range...range {
            var score = 0.0
            for i in indices {
                let j = i + k
                if j < 0 || j >= n { continue }
                score += voice[j] ? 1 : -0.6
            }
            scores[k + range] = score / Double(indices.count)
        }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }) else { return nil }
        let mean = scores.reduce(0, +) / Double(scores.count)
        let spread = max(1e-6, (scores.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(scores.count)).squareRoot())
        guard (scores[best] - mean) / spread >= 2.5 else { return nil }
        return Double(best - range) / 10
    }

    /// Énergie du son dérivé (les basses de la musique comptent peu) toutes les 100 ms.
    private static func envelope(_ url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: maxSeconds, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        guard reader.startReading() else { return [] }
        var out: [Double] = []
        out.reserveCapacity(Int(maxSeconds * 10))
        var previous: Float = 0, sum = 0.0, counted = 0
        var chunk = [Int16]()
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let count = CMBlockBufferGetDataLength(block) / 2
            if chunk.count < count { chunk = [Int16](repeating: 0, count: count) }
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 2, destination: $0.baseAddress!) }
            for i in 0..<count {
                let value = Float(chunk[i]) / 32_768
                let diff = value - previous
                previous = value
                sum += Double(diff * diff)
                counted += 1
                if counted >= step {
                    out.append(sum / Double(counted))
                    sum = 0
                    counted = 0
                }
            }
        }
        return out
    }
}
