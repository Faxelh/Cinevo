import CoreTransferable
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Photos et vidéos choisies dans l'app Photos, copiées dans le dossier d'envoi du moteur. Le sélecteur d'Apple ne montre
/// à Cinevo que ce qui est coché : aucune autorisation n'est demandée.
enum NearPhotos {
    private struct Movie: Transferable {
        let url: URL
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { received in
                // Le fichier d'Apple disparaît dès la fin de ce bloc.
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + received.file.pathExtension)
                try FileManager.default.copyItem(at: received.file, to: copy)
                return Movie(url: copy)
            }
        }
    }

    /// Renvoie les chemins prêts à partir. `step` : nombre déjà traité, sur le fil principal.
    static func prepare(_ items: [PhotosPickerItem], in folder: URL, step: @escaping @MainActor (Int) -> Void) async -> [String] {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH-mm"
        let moment = stamp.string(from: Date())
        var ready: [String] = []
        for (index, item) in items.enumerated() {
            let name = "Cinevo \(moment) \(String(format: "%03d", index + 1))"
            if let path = await copy(item, name: name, folder: folder) { ready.append(path) }
            await step(index + 1)
        }
        return ready
    }

    private static func copy(_ item: PhotosPickerItem, name: String, folder: URL) async -> String? {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let movie = try? await item.loadTransferable(type: Movie.self) else { return nil }
            let kind = movie.url.pathExtension.lowercased()
            let target = folder.appendingPathComponent(name + "." + (["mp4", "mov", "m4v", "3gp"].contains(kind) ? kind : "mov"))
            return (try? FileManager.default.moveItem(at: movie.url, to: target)) != nil ? target.path : nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self), let (body, kind) = readable(data) else { return nil }
        let target = folder.appendingPathComponent(name + "." + kind)
        return (try? body.write(to: target, options: .atomic)) != nil ? target.path : nil
    }

    /// Le format HEIC d'Apple ne s'ouvre pas partout : il devient un JPEG, avec la date et l'orientation. Le reste part tel quel.
    private static func readable(_ data: Data) -> (Data, String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) else { return nil }
        if type.conforms(to: .jpeg) { return (data, "jpg") }
        if type.conforms(to: .png) { return (data, "png") }
        if type.conforms(to: .gif) { return (data, "gif") }
        if type.conforms(to: .webP) { return (data, "webp") }
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(target, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(target) ? (out as Data, "jpg") : nil
    }

    private static let thumbnails = NSCache<NSString, UIImage>()

    /// Petite vignette d'une photo prête à partir.
    static func thumbnail(_ path: String) -> UIImage? {
        guard !path.isEmpty else { return nil }
        if let known = thumbnails.object(forKey: path as NSString) { return known }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary) else { return nil }
        let small = UIImage(cgImage: image)
        thumbnails.setObject(small, forKey: path as NSString)
        return small
    }
}

/// « Envoyer des photos », dans Réglages › De téléphone à téléphone.
struct NearPhotosButton: View {
    @EnvironmentObject private var model: AppModel
    @State private var picked: [PhotosPickerItem] = []
    @State private var total = 0
    @State private var done = 0

    var body: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 200, selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible) {
            HStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundColor(.brand)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Envoyer des photos")).font(.ui(size: 17, weight: .bold)).foregroundColor(.primary)
                    Text(total > 0 ? L("Préparation : {n} sur {m}", ["n": "\(done)", "m": "\(total)"]) : L("Photos et vidéos de ce téléphone, vers un iPhone ou un Android"))
                        .font(.ui(size: 13)).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
                if total > 0 { ProgressView() }
            }
            .padding(.vertical, 6)
        }
        .disabled(total > 0)
        .onChange(of: picked) { items in
            guard !items.isEmpty, total == 0 else { return }
            total = items.count
            done = 0
            NearSend.shared.place { folder in
                guard let folder else { return finish() }
                Task {
                    let paths = await NearPhotos.prepare(items, in: folder) { done = $0 }
                    await MainActor.run {
                        let asked = items.count
                        finish()
                        NearSend.shared.offer(files: paths, asked: asked)
                    }
                }
            }
        }
    }

    private func finish() {
        total = 0
        picked = []
    }
}
