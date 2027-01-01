import AVKit
import SwiftUI

/// Lecteur système : les commandes d'Apple (AirPlay, Image dans l'image, vitesse, langues), avec la même vidéo en cours.
struct SystemSurface: UIViewControllerRepresentable {
    static let settingKey = "videoPlayerChoice"
    let video: VideoPlayerModel

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = video.player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = false          // Cinevo s'en charge déjà
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== video.player { controller.player = video.player }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: ()) {
        controller.player = nil
    }
}
