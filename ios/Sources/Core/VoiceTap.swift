import AVFoundation
import MediaToolbox

/// Branche « Voix claire » sur le son d'une vidéo pendant la lecture. Le fichier n'est jamais modifié.
enum VoiceTap {
    static let settingKey = "clearVoice"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    private final class State {
        let filter = VoiceFilter()
        var interleaved = false
        var usable = false
        var channels = 0
        /// Réservé une fois : rien n'est alloué dans le fil du son.
        let pointers = UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>.allocate(capacity: 16)
        deinit { pointers.deallocate() }
    }

    /// À appeler quand la vidéo change ou que le réglage change. Éteint : aucun traitement n'est branché.
    static func apply(to item: AVPlayerItem?) {
        guard let item else { return }
        guard isOn else {
            item.audioMix = nil
            return
        }
        Task { @MainActor [weak item] in
            guard let item, let tracks = try? await item.asset.loadTracks(withMediaType: .audio), isOn else { return }
            let mix = AVMutableAudioMix()
            mix.inputParameters = tracks.compactMap { track in
                guard let tap = make() else { return nil }
                let parameters = AVMutableAudioMixInputParameters(track: track)
                parameters.audioTapProcessor = tap
                return parameters
            }
            item.audioMix = mix.inputParameters.isEmpty ? nil : mix
        }
    }

    private static func state(_ tap: MTAudioProcessingTap) -> State {
        Unmanaged<State>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    /// Le type rendu par iOS change d'une version de Xcode à l'autre (avec ou sans « Unmanaged ») : même emplacement mémoire.
    private static func slot<T>(_ pointer: UnsafeMutableRawPointer) -> UnsafeMutablePointer<T> { pointer.assumingMemoryBound(to: T.self) }

    private static func make() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(State()).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<State>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let state = VoiceTap.state(tap), about = format.pointee
                state.channels = min(16, Int(about.mChannelsPerFrame))
                state.interleaved = about.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
                state.usable = about.mFormatFlags & kAudioFormatFlagIsFloat != 0 && about.mBitsPerChannel == 32
                state.filter.prepare(rate: about.mSampleRate, channels: state.channels)
            },
            unprepare: nil,
            process: { tap, frames, _, list, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut) == noErr else { return }
                let state = VoiceTap.state(tap)
                guard state.usable else { return }
                let buffers = UnsafeMutableAudioBufferListPointer(list)
                var count = 0
                for buffer in buffers {
                    guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for channel in 0..<(state.interleaved ? Int(buffer.mNumberChannels) : 1) where count < state.channels {
                        state.pointers[count] = data + channel
                        count += 1
                    }
                }
                state.filter.process(UnsafeBufferPointer(rebasing: state.pointers[0..<count]), frames: Int(framesOut.pointee),
                                     stride: state.interleaved ? Int(buffers.first?.mNumberChannels ?? 1) : 1)
            })
        var raw: UnsafeRawPointer?
        let status = withUnsafeMutablePointer(to: &raw) {
            MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, slot(UnsafeMutableRawPointer($0)))
        }
        guard status == noErr, let raw else { return nil }
        return Unmanaged<MTAudioProcessingTap>.fromOpaque(raw).takeRetainedValue()
    }
}
