import AVFoundation
import Speech
import UIKit

/// Mains libres dans le lecteur vidéo : « cinéma, pause ». Reconnu sur l'iPhone, sans Internet, rien n'est enregistré.
/// Le micro n'est ouvert que si la fonction est allumée, le lecteur à l'écran et l'app au premier plan ; un repère le montre.
final class HandsFree: ObservableObject {
    static let shared = HandsFree()
    static let settingKey = "handsFree"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    /// Le micro écoute en ce moment.
    @Published private(set) var listening = false

    private weak var video: VideoPlayerModel?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var handled = 0
    private var renewal: DispatchWorkItem?

    static var language: String { VoiceOrders.words[Lang.code] == nil ? "en" : Lang.code }

    private static func recognizer() -> SFSpeechRecognizer? {
        let place = ["fr": "fr-FR", "en": "en-US", "es": "es-ES", "de": "de-DE", "ru": "ru-RU"][language] ?? "en-US"
        guard let found = SFSpeechRecognizer(locale: Locale(identifier: place)), found.supportsOnDeviceRecognition else { return nil }
        return found
    }

    /// Accord du micro et de la reconnaissance, puis vérification que tout se fait bien sur l'iPhone. Texte : ce qui manque.
    static func prepare(_ done: @escaping (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speech in
            AVAudioSession.sharedInstance().requestRecordPermission { micro in
                DispatchQueue.main.async {
                    if speech != .authorized || !micro {
                        done(L("Autorisez le micro et la reconnaissance vocale dans les Réglages de l'iPhone."))
                    } else if recognizer() == nil {
                        done(L("Cette langue n'est pas reconnue sans Internet sur cet iPhone."))
                    } else {
                        done(nil)
                    }
                }
            }
        }
    }

    func start(_ video: VideoPlayerModel) {
        self.video = video
        guard Self.isOn, !listening, UIApplication.shared.applicationState == .active,
              SFSpeechRecognizer.authorizationStatus() == .authorized, AVAudioSession.sharedInstance().recordPermission == .granted,
              let recognizer = Self.recognizer() else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
            try session.setActive(true)
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return restore() }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in self?.request?.append(buffer) }
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            restore()
            return
        }
        listening = true
        listen(recognizer)
    }

    /// Une demande dure une minute au plus : on la renouvelle avant.
    private func listen(_ recognizer: SFSpeechRecognizer) {
        renewal?.cancel()
        task?.cancel()
        request?.endAudio()
        handled = 0
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = VoiceOrders.phrases(Self.language)
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let text = result?.bestTranscription.formattedString else {
                if error != nil { DispatchQueue.main.async { self?.again(request, recognizer) } }
                return
            }
            DispatchQueue.main.async { self?.heard(text, request) }
        }
        let work = DispatchWorkItem { [weak self] in self?.again(request, recognizer) }
        renewal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 50, execute: work)
    }

    private func again(_ old: SFSpeechAudioBufferRecognitionRequest, _ recognizer: SFSpeechRecognizer) {
        guard listening, request === old else { return }
        // Une seconde de pause : un moteur occupé ne tourne pas en boucle.
        self.request = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.listening, self.request == nil else { return }
            self.listen(recognizer)
        }
    }

    private func heard(_ text: String, _ from: SFSpeechAudioBufferRecognitionRequest) {
        guard listening, request === from, let found = VoiceOrders.parse(text, Self.language), found.rank > handled, let video else { return }
        handled = found.rank
        switch found.order {
        case "pause": video.pause()
        case "play": video.play()
        case "forward": video.skip(by: 10)
        case "back": video.skip(by: -10)
        case "next": video.next()
        case "louder": DeviceControls.volume = min(1, DeviceControls.volume + 0.15)
        case "quieter": DeviceControls.volume = max(0, DeviceControls.volume - 0.15)
        default: return
        }
        DeviceControls.endVolumeGesture()
        video.notice = "🎙 " + text.split(separator: " ").suffix(3).joined(separator: " ")
    }

    func stop() {
        renewal?.cancel()
        guard listening else { return }
        listening = false
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        restore()
    }

    private func restore() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
    }
}
