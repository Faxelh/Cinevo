import Accelerate
import AVFoundation
import Foundation

/// Empreinte sonore des génériques : « Passer l'intro », « Passer le récapitulatif ». Pour reconnaître un morceau au
/// micro, voir `Fingerprint`.
///
/// Le son est découpé en tranches de 128 ms ; dans chaque tranche on garde les fréquences les plus
/// fortes (les « pics »). Deux pics proches forment une empreinte : (fréquence 1, fréquence 2, écart).
/// Deux épisodes qui partagent un générique partagent aussi ces empreintes, au même rythme.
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
