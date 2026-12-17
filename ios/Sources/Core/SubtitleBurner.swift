import AVFoundation
import CoreText
import SwiftUI
import UIKit

/// Incruste les sous-titres dans une copie de la vidéo, avec le style choisi
/// (police, couleur, contour, fond, position) : pratique pour partager sur les réseaux.
final class SubtitleBurner: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var result: URL?
    @Published private(set) var failed: String?

    private var session: AVAssetExportSession?
    private var timer: Timer?

    /// Style lu dans les réglages « Style des sous-titres ».
    private struct Style {
        let font: UIFont
        let color: UIColor
        let background: CGFloat
        let outline: CGFloat
        let position: String
        let margin: CGFloat

        static func current(videoSize: CGSize) -> Style {
            let defaults = UserDefaults.standard
            let points = defaults.object(forKey: "subtitlePoints") as? Double ?? 15
            let short = min(videoSize.width, videoSize.height)
            let size = max(14, short * 0.052 * CGFloat(min(max(points, 10), 36) / 15))
            let bold = defaults.object(forKey: "subtitleBold") as? Bool ?? true
            var font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
            let design: UIFontDescriptor.SystemDesign?
            switch defaults.string(forKey: "subtitleFontName") ?? "system" {
            case "rounded": design = .rounded
            case "serif": design = .serif
            case "mono": design = .monospaced
            default: design = nil
            }
            if let design = design, let descriptor = font.fontDescriptor.withDesign(design) {
                font = UIFont(descriptor: descriptor, size: size)
            }
            let color = UIColor(SubtitleColors.color(defaults.string(forKey: "subtitleColor") ?? "white"))
            let margin = defaults.object(forKey: "subtitleMargin") as? Double ?? 0
            return Style(
                font: font,
                color: color,
                background: CGFloat(defaults.object(forKey: "subtitleBackgroundOpacity") as? Double ?? 0),
                outline: CGFloat(defaults.object(forKey: "subtitleOutline") as? Double ?? 1.4),
                position: defaults.string(forKey: "subtitlePosition") ?? "bottom",
                margin: CGFloat(margin) / 600 * videoSize.height
            )
        }
    }

    /// Texte d'une réplique sans balises (<i>, {\an8}…).
    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]*>|\{[^}]*\}"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func burn(source: URL, cues: [SubtitleCue]) {
        guard !running else { return }
        let usable = cues.filter { $0.end > $0.start && !Self.plain($0.text).isEmpty }
        guard !usable.isEmpty else {
            failed = L("Cette vidéo n'a pas de sous-titres à incruster.")
            return
        }
        running = true
        progress = 0
        result = nil
        failed = nil
        let asset = AVURLAsset(url: source)
        let composition = AVMutableVideoComposition(propertiesOf: asset)
        let size = composition.renderSize
        guard size.width > 1, size.height > 1 else {
            finish(error: L("Export impossible pour cette vidéo."))
            return
        }
        let parent = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        let videoLayer = CALayer()
        videoLayer.frame = parent.frame
        parent.addSublayer(videoLayer)
        let style = Style.current(videoSize: size)
        for cue in usable {
            parent.addSublayer(Self.layer(for: cue, style: style, in: size))
        }
        composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            finish(error: L("Export impossible pour cette vidéo."))
            return
        }
        let target = Self.targetURL(for: source)
        export.outputURL = target
        export.outputFileType = export.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        export.videoComposition = composition
        export.shouldOptimizeForNetworkUse = true
        session = export
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self = self, let session = self.session else { return }
            self.progress = Double(session.progress)
        }
        export.exportAsynchronously { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch export.status {
                case .completed:
                    self.progress = 1
                    self.result = target
                    self.finish(error: nil)
                case .cancelled:
                    try? FileManager.default.removeItem(at: target)
                    self.finish(error: nil)
                default:
                    try? FileManager.default.removeItem(at: target)
                    self.finish(error: export.error?.localizedDescription ?? L("Export impossible pour cette vidéo."))
                }
            }
        }
    }

    func cancel() {
        session?.cancelExport()
    }

    private func finish(error: String?) {
        timer?.invalidate()
        timer = nil
        session = nil
        running = false
        if let error = error { failed = error }
    }

    /// Une réplique : un calque texte visible seulement pendant sa durée.
    private static func layer(for cue: SubtitleCue, style: Style, in size: CGSize) -> CALayer {
        let text = plain(cue.text)
        let maxWidth = size.width * 0.86
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: style.color,
            .paragraphStyle: paragraph,
        ]
        if style.outline > 0.05 {
            // Contour noir autour des lettres (largeur négative : lettre remplie + contour).
            attributes[.strokeColor] = UIColor.black
            attributes[.strokeWidth] = -min(8, 2 + style.outline * 2.2)
        }
        let string = NSAttributedString(string: text, attributes: attributes)
        let bounds = string.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let pad = style.font.pointSize * 0.3
        let width = min(maxWidth, ceil(bounds.width)) + pad * 2
        let height = ceil(bounds.height) + pad
        // Repère des calques vidéo : origine en bas à gauche.
        let base: CGFloat
        switch style.position {
        case "top": base = size.height - height - size.height * 0.06 - style.margin
        case "raised": base = size.height * 0.2 + style.margin
        default: base = size.height * 0.07 + style.margin
        }
        let box = CALayer()
        box.frame = CGRect(x: (size.width - width) / 2, y: max(0, base), width: width, height: height)
        box.backgroundColor = UIColor.black.withAlphaComponent(style.background).cgColor
        box.cornerRadius = style.font.pointSize * 0.25

        let textLayer = CATextLayer()
        textLayer.string = string
        textLayer.isWrapped = true
        textLayer.alignmentMode = .center
        textLayer.contentsScale = 1
        textLayer.frame = CGRect(x: pad, y: pad / 2, width: width - pad * 2, height: ceil(bounds.height))
        if style.outline > 0.05 {
            textLayer.shadowColor = UIColor.black.cgColor
            textLayer.shadowOpacity = 0.9
            textLayer.shadowRadius = style.font.pointSize * 0.08 * min(style.outline, 3)
            textLayer.shadowOffset = .zero
        }
        box.addSublayer(textLayer)

        box.opacity = 0
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 1
        show.toValue = 1
        show.beginTime = AVCoreAnimationBeginTimeAtZero + max(0, cue.start)
        show.duration = max(0.05, cue.end - cue.start)
        show.isRemovedOnCompletion = true
        box.add(show, forKey: "show")
        return box
    }

    /// « Ma vidéo (sous-titres).mp4 » à côté de l'original, sans écraser un fichier existant.
    static func targetURL(for source: URL) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent + " (" + L("sous-titres") + ")"
        var candidate = folder.appendingPathComponent(base + ".mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(base + " \(n).mp4")
            n += 1
        }
        return candidate
    }
}

/// Écran « Incruster les sous-titres » : aperçu du style, création de la copie, partage.
struct SubtitleBurnView: View {
    let source: URL?
    let load: () -> [SubtitleCue]
    @EnvironmentObject var model: AppModel
    @StateObject private var burner = SubtitleBurner()
    @State private var cues: [SubtitleCue] = []
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Text(L("Crée une copie de la vidéo avec les sous-titres affichés dans l'image, avec votre style. Idéal pour partager sur les réseaux, où les sous-titres d'un fichier à part ne s'affichent pas."))
                    .font(.ui(size: 14))
                    .foregroundColor(.secondary)
                if loaded {
                    Label(L("{count} répliques trouvées", ["count": "\(cues.count)"]),
                          systemImage: cues.isEmpty ? "exclamationmark.triangle" : "captions.bubble.fill")
                        .foregroundColor(cues.isEmpty ? .orange : .primary)
                } else {
                    ProgressView()
                }
            }
            NavigationLink {
                Form { SubtitleLookSettings() }
                    .navigationTitle(L("Style des sous-titres"))
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label(L("Style des sous-titres"), systemImage: "paintbrush.fill")
            }
            Section {
                if burner.running {
                    Text(L("Création de la copie… {percent} %", ["percent": "\(Int(burner.progress * 100))"]))
                    ProgressView(value: burner.progress)
                    Button(L("Annuler"), role: .destructive) { burner.cancel() }
                } else if let result = burner.result {
                    Label(L("Copie créée : {name}", ["name": result.lastPathComponent]), systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    ShareLink(item: result) {
                        Label(L("Partager"), systemImage: "square.and.arrow.up")
                    }
                    Button {
                        PhotoSaver.save(video: result, images: []) { ok, reason in
                            model.show(ok ? L("Ajouté à l'app Photos.") : (reason ?? L("Impossible d'ajouter à l'app Photos.")), ok ? .ok : .warn)
                        }
                    } label: {
                        Label(L("Ajouter à l'app Photos"), systemImage: "photo.on.rectangle")
                    }
                } else {
                    if let failed = burner.failed {
                        Label(failed, systemImage: "exclamationmark.triangle").foregroundColor(.orange)
                    }
                    Button {
                        if let source = source { burner.burn(source: source, cues: cues) }
                    } label: {
                        Label(L("Créer la vidéo sous-titrée"), systemImage: "captions.bubble")
                    }
                    .disabled(source == nil || cues.isEmpty)
                }
            } footer: {
                Text(L("L'original est conservé. La copie apparaît dans la bibliothèque, à côté de la vidéo."))
            }
        }
        .navigationTitle(L("Incruster les sous-titres"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let found = load()
                DispatchQueue.main.async {
                    cues = found
                    loaded = true
                }
            }
        }
        .onChange(of: burner.result) { result in
            if result != nil { model.rescan(force: true) }
        }
    }
}
