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
    private let longTask = LongTask()

    /// Style lu dans les réglages « Style des sous-titres ».
    fileprivate struct Style {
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
        let sorted = usable.sorted { $0.start < $1.start }
        let renderer = CueRenderer(cues: sorted)
        // Une seule réplique dessinée à la fois (mise en cache) : la mémoire reste faible même sur un long film.
        let composition = AVMutableVideoComposition(asset: asset) { request in
            let image = request.sourceImage
            let output = renderer.overlay(at: request.compositionTime.seconds, extent: image.extent)
                .map { $0.composited(over: image) } ?? image
            request.finish(with: output.cropped(to: image.extent), context: nil)
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            finish(error: L("Export impossible pour cette vidéo."))
            return
        }
        let mp4 = export.supportedFileTypes.contains(.mp4)
        let target = Self.targetURL(for: source, kind: mp4 ? "mp4" : "mov")
        export.outputURL = target
        export.outputFileType = mp4 ? .mp4 : .mov
        export.videoComposition = composition
        export.shouldOptimizeForNetworkUse = true
        session = export
        longTask.begin("subtitle-burn")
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
        longTask.end()
        timer?.invalidate()
        timer = nil
        session = nil
        running = false
        if let error = error { failed = error }
    }

    /// « Ma vidéo (sous-titres).mp4 » à côté de l'original, sans écraser un fichier existant.
    static func targetURL(for source: URL, kind: String = "mp4") -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent + " (" + L("sous-titres") + ")"
        var candidate = folder.appendingPathComponent(base + "." + kind)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(base + " \(n).\(kind)")
            n += 1
        }
        return candidate
    }
}

/// Dessine la réplique affichée à un instant donné, au style choisi, et la garde en cache.
private final class CueRenderer {
    private let cues: [SubtitleCue]
    private let lock = NSLock()
    private var style: SubtitleBurner.Style?
    private var cachedIndex = -1
    private var cached: CIImage?
    private var cachedExtent: CGRect = .zero

    init(cues: [SubtitleCue]) {
        self.cues = cues
    }

    private func index(at time: Double) -> Int? {
        var lo = 0
        var hi = cues.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= time { lo = mid + 1 } else { hi = mid - 1 }
        }
        guard hi >= 0, time <= cues[hi].end else { return nil }
        return hi
    }

    func overlay(at time: Double, extent: CGRect) -> CIImage? {
        guard let i = index(at: time) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if i == cachedIndex, extent == cachedExtent { return cached }
        if style == nil || extent != cachedExtent { style = SubtitleBurner.Style.current(videoSize: extent.size) }
        cachedIndex = i
        cachedExtent = extent
        cached = style.flatMap { draw(SubtitleBurner.plain(cues[i].text), style: $0, extent: extent) }
        return cached
    }

    private func draw(_ text: String, style: SubtitleBurner.Style, extent: CGRect) -> CIImage? {
        guard !text.isEmpty else { return nil }
        let maxWidth = extent.width * 0.86
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.font,
            .foregroundColor: style.color,
            .paragraphStyle: paragraph,
        ]
        if style.outline > 0.05 {
            // Contour noir (largeur négative : lettre remplie + contour) et légère ombre.
            attributes[.strokeColor] = UIColor.black
            attributes[.strokeWidth] = -min(8, 2 + style.outline * 2.2)
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
            shadow.shadowBlurRadius = style.font.pointSize * 0.08 * min(style.outline, 3)
            shadow.shadowOffset = .zero
            attributes[.shadow] = shadow
        }
        let string = NSAttributedString(string: text, attributes: attributes)
        let bounds = string.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let pad = style.font.pointSize * 0.3
        let textHeight = ceil(bounds.height)
        let size = CGSize(width: min(maxWidth, ceil(bounds.width)) + pad * 2, height: textHeight + pad)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if style.background > 0.02 {
                UIColor.black.withAlphaComponent(style.background).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: style.font.pointSize * 0.25).fill()
            }
            string.draw(with: CGRect(x: pad, y: pad / 2, width: size.width - pad * 2, height: textHeight),
                        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        guard let cg = picture.cgImage else { return nil }
        // Repère Core Image : origine en bas à gauche.
        let bottom: CGFloat
        switch style.position {
        case "top": bottom = extent.height - size.height - extent.height * 0.06 - style.margin
        case "raised": bottom = extent.height * 0.2 + style.margin
        default: bottom = extent.height * 0.07 + style.margin
        }
        let x = extent.minX + (extent.width - size.width) / 2
        let y = extent.minY + max(0, bottom)
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: x, y: y))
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
                    .dockClearance()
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
