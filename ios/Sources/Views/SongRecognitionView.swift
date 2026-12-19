import AVFoundation
import ShazamKit
import SwiftUI

/// Reconnaissance d'un morceau (technologie Shazam intégrée à iOS), puis téléchargement
/// en un toucher : le son (audio) ou le clip (vidéo), trouvés par une recherche en ligne.
@MainActor
final class SongRecognizer: ObservableObject {
    enum State: Equatable {
        case idle, listening, found, failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: URL?
    private var task: Task<Void, Never>?

    func listen() {
        guard state != .listening else { return }
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else {
                    self.state = .failed(L("Autorisez le micro dans Réglages › Cinevo pour reconnaître un morceau."))
                    return
                }
                self.start()
            }
        }
    }

    private func start() {
        guard #available(iOS 17.0, *) else {
            state = .failed(L("La reconnaissance intégrée demande iOS 17. Utilisez Shazam puis tapez le titre ci-dessous."))
            return
        }
        state = .listening
        task = Task { @MainActor in
            let session = SHManagedSession()
            let result = await session.result()
            switch result {
            case .match(let match):
                let item = match.mediaItems.first
                title = item?.title ?? ""
                artist = item?.artist ?? ""
                artwork = item?.artworkURL
                state = title.isEmpty ? .failed(L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez.")) : .found
            case .noMatch:
                state = .failed(L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez."))
            case .error(let error, _):
                state = .failed(L("Reconnaissance impossible ({error}). Utilisez Shazam puis tapez le titre ci-dessous.",
                                  ["error": error.localizedDescription]))
            @unknown default:
                state = .failed(L("Morceau non reconnu. Rapprochez le téléphone du son et réessayez."))
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if state == .listening { state = .idle }
    }
}

struct SongRecognitionView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var recognizer = SongRecognizer()
    @State private var manual = ""
    @State private var working = false

    private var query: String {
        if recognizer.state == .found { return recognizer.artist + " " + recognizer.title }
        return manual.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Button {
                            if recognizer.state == .listening { recognizer.cancel() } else { recognizer.listen() }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(LinearGradient(colors: [Color.brand, Color.blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 120, height: 120)
                                    .scaleEffect(recognizer.state == .listening ? 1.08 : 1)
                                    .animation(recognizer.state == .listening ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default,
                                               value: recognizer.state == .listening)
                                Image(systemName: recognizer.state == .listening ? "waveform" : "shazam.logo.fill")
                                    .font(.system(size: 50, weight: .semibold))
                                    .foregroundColor(.white)
                            }
                        }
                        .buttonStyle(.plain)
                        Text(statusText)
                            .font(.ui(size: 15, weight: .semibold))
                            .multilineTextAlignment(.center)
                            .foregroundColor(isFailure ? .orange : .primary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }

                if recognizer.state == .found {
                    Section {
                        HStack(spacing: 14) {
                            AsyncImage(url: recognizer.artwork) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemFill))
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recognizer.title).font(.ui(size: 17, weight: .bold))
                                Text(recognizer.artist).font(.ui(size: 14)).foregroundColor(.secondary)
                            }
                        }
                    }
                }

                Section {
                    TextField(L("Ou tapez le titre et l'artiste"), text: $manual)
                        .submitLabel(.search)
                    Button {
                        if let url = URL(string: "shazam://") { openURL(url) }
                    } label: {
                        Label(L("Ouvrir l'app Shazam"), systemImage: "arrow.up.forward.app")
                    }
                } footer: {
                    Text(L("Si la reconnaissance intégrée n'est pas disponible avec votre installation, Shazam trouve le titre : tapez-le ici."))
                }

                Section {
                    Button {
                        fetch(media: "audio")
                    } label: {
                        Label(L("Télécharger le son"), systemImage: "music.note")
                    }
                    Button {
                        fetch(media: "video")
                    } label: {
                        Label(L("Télécharger le clip"), systemImage: "film")
                    }
                    if working { ProgressView() }
                }
                .disabled(query.count < 2 || working)
            }
            .navigationTitle(L("Reconnaître un morceau"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) {
                        recognizer.cancel()
                        dismiss()
                    }
                }
            }
            .onAppear { recognizer.listen() }
            .onDisappear { recognizer.cancel() }
        }
    }

    private var isFailure: Bool {
        if case .failed = recognizer.state { return true }
        return false
    }

    private var statusText: String {
        switch recognizer.state {
        case .idle: return L("Touchez pour écouter le morceau qui passe")
        case .listening: return L("Écoute en cours…")
        case .found: return L("Morceau reconnu !")
        case .failed(let message): return message
        }
    }

    /// Cherche le morceau en ligne et lance le téléchargement du meilleur résultat.
    private func fetch(media: String) {
        let text = query + (media == "audio" ? " audio" : " clip officiel")
        working = true
        model.findFirst(text) { result in
            working = false
            guard let result else { return }
            model.download(result, media: media)
            dismiss()
        }
    }
}
