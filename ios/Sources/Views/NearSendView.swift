import AVFoundation
import SwiftUI

/// De téléphone à téléphone : envoi en Wi-Fi local, QR code à usage unique, accord du destinataire. Le moteur (transfer.py) fait tout.
final class NearSend: ObservableObject {
    static let shared = NearSend()
    static let settingKey = "nearSend"
    static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    struct File: Equatable {
        let title: String, path: String
        let size: Double
        let audio: Bool
        let photo: Bool
    }

    struct State: Equatable {
        var phase = "idle", peer = "", failure = "", code = ""
        var files: [File] = []
        var total = 0.0, done = 0.0
        /// Fichier en cours, octets par seconde, secondes restantes, durée, minutes de vie du code, fichiers écartés.
        var index = 0, speed = 0.0, remaining = 0.0, seconds = 0.0, left = 0.0, skipped = 0
        var count = 0
        var qr: [String] = []
        /// Photos reçues, à ajouter à l'app Photos.
        var photos: [String] = []
    }

    @Published var shown = false
    @Published private(set) var state = State()
    private var timer: Timer?
    private var asking = false
    private var refreshed = false
    weak var model: AppModel?
    /// Gardés pour « Réessayer ».
    private(set) var offered: [Track] = []
    private var offeredFiles: [String] = []
    var offering: Bool { !offered.isEmpty || !offeredFiles.isEmpty }
    /// nil : rien reçu ou en cours ; sinon, les photos sont-elles dans l'app Photos ?
    @Published private(set) var photosSaved: Bool?

    func offer(_ tracks: [Track]) {
        open()
        offeredFiles = []
        offered = tracks
        send(["do": "offer", "paths": tracks.filter { $0.exists && !$0.isFolder }.map(\.path)])
    }

    /// Dossier vide où copier les photos choisies.
    func place(_ then: @escaping (URL?) -> Void) {
        PythonEngine.shared.run("transfer", ["do": "place"]) { then(jsonString($0["folder"]).map { URL(fileURLWithPath: $0, isDirectory: true) }) }
    }

    /// Photos et vidéos déjà copiées dans ce dossier.
    func offer(files: [String], asked: Int) {
        open()
        offered = []
        offeredFiles = files
        send(["do": "offer", "picked": files, "asked": asked])
    }

    func again() { if offeredFiles.isEmpty { offer(offered) } else { offer(files: offeredFiles, asked: offeredFiles.count) } }

    private func keepPhotos(_ paths: [String]) {
        PhotoSaver.saveMany(videos: [], images: paths.map { URL(fileURLWithPath: $0) }) { [weak self] ok, _ in
            DispatchQueue.main.async {
                if ok { paths.forEach { try? FileManager.default.removeItem(atPath: $0) } }
                self?.photosSaved = ok
            }
        }
    }

    /// Lien `faxel://recevoir?…` lu par l'appareil photo. Renvoie false si ce n'en est pas un.
    func receive(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "faxel", url.host?.lowercased() == "recevoir" else { return false }
        if Self.isOn && !KidsSpace.shared.active { receive(url.absoluteString) }
        return true
    }

    func receive(_ code: String) {
        open()
        offered = []
        offeredFiles = []
        send(["do": "receive", "code": code])
    }

    func reply(_ accept: Bool) { send(["do": "reply", "accept": accept]) }

    func close() {
        timer?.invalidate()
        timer = nil
        shown = false
        ScreenAwake.set("near", false)
        send(["do": "cancel"])
    }

    func open() {
        state = State()
        refreshed = false
        photosSaved = nil
        shown = true
        ScreenAwake.set("near", true)
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, !self.asking else { return }
            self.asking = true
            self.send(["do": "status"]) { self.asking = false }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func send(_ values: [String: Any], then: (() -> Void)? = nil) {
        var values = values
        values["device"] = UIDevice.current.name
        PythonEngine.shared.run("transfer", values) { [weak self] result in
            then?()
            guard let self, let phase = jsonString(result["phase"]) else { return }
            let files = result["files"] as? [[String: Any]] ?? []
            let new = State(phase: phase, peer: jsonString(result["peer"]) ?? "", failure: jsonString(result["failure"]) ?? "", code: jsonString(result["code"]) ?? "",
                            files: files.map { File(title: jsonString($0["title"]) ?? "", path: jsonString($0["path"]) ?? "", size: jsonDouble($0["size"]) ?? 0, audio: jsonBool($0["audio"]), photo: jsonBool($0["photo"])) },
                            total: jsonDouble(result["total"]) ?? 0, done: jsonDouble(result["done"]) ?? 0,
                            index: Int(jsonDouble(result["index"]) ?? 0), speed: jsonDouble(result["speed"]) ?? 0, remaining: jsonDouble(result["remaining"]) ?? 0,
                            seconds: jsonDouble(result["seconds"]) ?? 0, left: jsonDouble(result["left"]) ?? 0, skipped: Int(jsonDouble(result["skipped"]) ?? 0),
                            count: Int(jsonDouble(result["count"]) ?? 0), qr: (result["qr"] as? [Any] ?? []).compactMap { jsonString($0) },
                            photos: (result["photos"] as? [Any] ?? []).compactMap { jsonString($0) })
            if new != self.state { self.state = new }
            if ["done", "failed"].contains(phase), new.count > 0, !self.refreshed {
                self.refreshed = true
                if !new.photos.isEmpty { self.keepPhotos(new.photos) }
                self.model?.refreshLibrary()
            }
        }
    }
}

extension View {
    func nearSend(_ model: AppModel) -> some View { modifier(NearSendSheet(model: model)) }
}

private struct NearSendSheet: ViewModifier {
    @ObservedObject var model: AppModel
    @ObservedObject private var near = NearSend.shared

    func body(content: Content) -> some View {
        content
            .onAppear { near.model = model }
            .sheet(isPresented: Binding(get: { near.shown && !model.appLocked }, set: { if !$0 && !model.appLocked { near.close() } })) { NearSendView() }
    }
}

private struct QRCode: View {
    let rows: [String]

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let step = size.width / CGFloat(rows.count + 8)        // quatre cases blanches autour
            var path = Path()
            for (y, row) in rows.enumerated() {
                for (x, sign) in row.enumerated() where sign == "1" {
                    path.addRect(CGRect(x: CGFloat(x + 4) * step, y: CGFloat(y + 4) * step, width: step + 0.3, height: step + 0.3))
                }
            }
            context.fill(path, with: .color(.black))
        }
        .frame(width: 232, height: 232)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(L("QR code à scanner avec l'autre téléphone"))
    }
}

/// Lecteur de QR code. Seuls les codes d'envoi de Cinevo sont acceptés ; aucune image n'est gardée.
private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void
    let refused: () -> Void

    func makeUIViewController(context: Context) -> Scanner { Scanner(found: found, refused: refused) }
    func updateUIViewController(_ controller: Scanner, context: Context) {}

    final class Scanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "cinevo.scan")
        private var preview: AVCaptureVideoPreviewLayer?
        private let found: (String) -> Void
        private let refused: () -> Void
        private var finished = false

        init(found: @escaping (String) -> Void, refused: @escaping () -> Void) {
            self.found = found
            self.refused = refused
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { [weak self] in ok ? self?.start() : self?.refused() }
            }
        }

        private func start() {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return refused() }
            let output = AVCaptureMetadataOutput()
            session.addInput(input)
            guard session.canAddOutput(output) else { return refused() }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)
            preview = layer
            queue.async { [session] in session.startRunning() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            queue.async { [session] in session.stopRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !finished, let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, text.hasPrefix("faxel://recevoir") else { return }
            finished = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            found(text)
        }
    }
}

private struct NearSendView: View {
    @ObservedObject private var near = NearSend.shared
    @State private var typed = ""
    @State private var scanning = false
    @State private var noCamera = false

    var body: some View {
        let state = near.state
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    switch state.phase {
                    case "waiting": waiting(state)
                    case "asked": people(state.peer, L("{name} regarde la liste. Rien ne part avant son accord.", ["name": state.peer]), busy: true); files(state)
                    case "looking": people("", L("Recherche de l'autre téléphone…"), busy: true)
                    case "asking": asking(state)
                    case "sending", "receiving": moving(state)
                    case "done": finished(state)
                    case "refused": result("hand.raised.fill", .orange, L("L'autre téléphone a refusé."), ""); retry
                    default:
                        if !state.failure.isEmpty { result("exclamationmark.triangle.fill", .orange, problem(state), "") }
                        if !near.offering { receiving } else if state.failure != "fichiers", state.failure != "apps" { retry }
                    }
                }
                .padding(16)
                .animation(.easeInOut(duration: 0.25), value: state.phase)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L("De téléphone à téléphone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(["done", "refused", "failed", "idle"].contains(state.phase) ? L("Fermer") : L("Annuler")) { near.close() }
                }
            }
        }
        .interactiveDismissDisabled(["sending", "receiving"].contains(state.phase))
        .sheet(isPresented: $scanning) { scanner }
    }

    // MARK: Étapes

    private func waiting(_ state: NearSend.State) -> some View {
        Group {
            card {
                VStack(spacing: 14) {
                    QRCode(rows: state.qr)
                    Text(state.code).font(.system(size: 20, weight: .bold, design: .monospaced)).minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled)
                    Label(L("Encore {t} · sert une seule fois", ["t": Fmt.clock(state.left)]), systemImage: "timer").font(.ui(size: 13)).foregroundColor(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
            card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Sur l'autre téléphone")).font(.ui(size: 17, weight: .bold))
                    step(1, L("Même Wi-Fi que celui-ci, et Cinevo ouvert."))
                    step(2, L("Réglages › De téléphone à téléphone › Recevoir."))
                    step(3, L("Scanner ce code, puis accepter."))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if state.skipped > 0 { note(L("{n} fichier(s) n'ont pas pu être préparés pour l'envoi.", ["n": "\(state.skipped)"])) }
            files(state)
        }
    }

    private func asking(_ state: NearSend.State) -> some View {
        Group {
            people(state.peer, L("« {name} » veut vous envoyer {n} fichier(s), {size}.", ["name": state.peer, "n": "\(state.files.count)", "size": Fmt.size(state.total)]), busy: false)
            HStack(spacing: 12) {
                Button(L("Refuser")) { near.reply(false) }.buttonStyle(PrimaryButtonStyle(filled: false))
                Button(L("Accepter")) { near.reply(true) }.buttonStyle(PrimaryButtonStyle())
            }
            files(state)
        }
    }

    private func moving(_ state: NearSend.State) -> some View {
        let part = state.total > 0 ? min(1, state.done / state.total) : 0
        return Group {
            card {
                VStack(spacing: 14) {
                    Text(state.phase == "sending" ? L("Envoi à {name}", ["name": state.peer]) : L("Réception depuis {name}", ["name": state.peer])).font(.ui(size: 18, weight: .bold))
                    ZStack {
                        Circle().stroke(Color.brand.opacity(0.15), lineWidth: 14)
                        Circle().trim(from: 0, to: part).stroke(Color.brand, style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: part)
                        VStack(spacing: 2) {
                            Text("\(Int(part * 100)) %").font(.ui(size: 36, weight: .heavy)).monospacedDigit()
                            Text("\(min(state.index + 1, state.files.count)) / \(state.files.count)").font(.ui(size: 14)).foregroundColor(.secondary).monospacedDigit()
                        }
                    }
                    .frame(width: 172, height: 172)
                    .accessibilityElement(children: .combine)
                    HStack {
                        fact(Fmt.size(state.done) + " / " + Fmt.size(state.total), "internaldrive")
                        if state.speed > 0 { fact(Fmt.size(state.speed) + "/s", "speedometer") }
                        if state.remaining > 0 { fact(Fmt.clock(state.remaining), "timer") }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            note(L("Gardez Cinevo ouvert sur les deux téléphones."))
            files(state)
        }
    }

    private func finished(_ state: NearSend.State) -> some View {
        Group {
            result("checkmark.circle.fill", .green, state.count > 0 ? (state.photos.isEmpty ? L("{n} fichier(s) reçu(s), dans votre bibliothèque.", ["n": "\(state.count)"]) : L("{n} fichier(s) reçu(s).", ["n": "\(state.count)"])) : L("Tout est envoyé."),
                   Fmt.size(state.total) + (state.seconds >= 1 ? " · " + Fmt.clock(state.seconds) : ""))
            if !state.photos.isEmpty {
                switch near.photosSaved {
                case true?: note(L("{n} photo(s) ajoutée(s) à l'app Photos.", ["n": "\(state.photos.count)"]))
                case false?: note(L("Certaines photos n'ont pas pu être ajoutées à l'app Photos. Elles restent dans l'app Fichiers, dossier Cinevo › Photos reçues."))
                case nil: ProgressView()
                }
            }
            if state.count > state.photos.count {
                Button(L("Voir dans la bibliothèque")) {
                    let model = near.model
                    near.close()
                    model?.libraryPath = []
                    model?.tab = .library
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            files(state)
        }
    }

    private var receiving: some View {
        Group {
            card {
                VStack(spacing: 14) {
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 58, weight: .light)).foregroundColor(.brand)
                    Text(L("Scannez le code affiché sur l'autre téléphone.")).font(.ui(size: 15)).multilineTextAlignment(.center)
                    Button { scanning = true } label: { Label(L("Scanner le code"), systemImage: "camera.fill") }.buttonStyle(PrimaryButtonStyle())
                    if noCamera { Text(L("Appareil photo indisponible : autorisez-le dans Réglages › Cinevo, ou tapez le code.")).font(.ui(size: 13)).foregroundColor(.orange).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: .infinity)
            }
            card {
                VStack(spacing: 12) {
                    CodeField(text: $typed).padding(12).background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Button(L("Recevoir")) { near.receive(typed) }.buttonStyle(PrimaryButtonStyle(filled: false)).disabled(typed.count < 19)
                }
            }
        }
    }

    private var scanner: some View {
        NavigationStack {
            CodeScanner(found: { text in
                scanning = false
                near.receive(text)
            }, refused: {
                scanning = false
                noCamera = true
            })
            .ignoresSafeArea(edges: .bottom)
            .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white, lineWidth: 4).frame(width: 250, height: 250) }
            .navigationTitle(L("Scanner le code"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { scanning = false } } }
        }
    }

    @ViewBuilder private var retry: some View {
        if near.offering {
            Button(L("Réessayer")) { near.again() }.buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: Morceaux

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(18).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Les deux téléphones, reliés.
    private func people(_ name: String, _ text: String, busy: Bool) -> some View {
        card {
            VStack(spacing: 14) {
                HStack(spacing: 18) {
                    Image(systemName: "iphone").font(.system(size: 40, weight: .light))
                    if busy { ProgressView() } else { Image(systemName: "arrow.left.arrow.right").foregroundColor(.brand) }
                    ZStack {
                        Circle().fill(Color.brand.opacity(0.15)).frame(width: 56, height: 56)
                        if let first = name.first { Text(String(first).uppercased()).font(.ui(size: 24, weight: .bold)).foregroundColor(.brand) } else { Image(systemName: "questionmark").foregroundColor(.brand) }
                    }
                }
                .accessibilityHidden(true)
                Text(text).font(.ui(size: 17, weight: .semibold)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func result(_ icon: String, _ color: Color, _ text: String, _ detail: String) -> some View {
        card {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 54)).foregroundColor(color)
                Text(text).font(.ui(size: 17, weight: .semibold)).multilineTextAlignment(.center)
                if !detail.isEmpty { Text(detail).font(.ui(size: 14)).foregroundColor(.secondary) }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.ui(size: 14, weight: .bold)).foregroundColor(.white).frame(width: 26, height: 26).background(Color.brand, in: Circle())
            Text(text).font(.ui(size: 15)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fact(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon).font(.ui(size: 13, weight: .medium)).foregroundColor(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "info.circle").font(.ui(size: 13)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }

    /// Les fichiers, avec leur vignette ; pendant l'envoi, une coche sur ceux qui sont passés.
    private func files(_ state: NearSend.State) -> some View {
        let going = ["sending", "receiving", "done"].contains(state.phase)
        return card {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text(L("{n} fichier(s), {size}", ["n": "\(state.files.count)", "size": Fmt.size(state.total)])).font(.ui(size: 15, weight: .bold))
                ForEach(Array(state.files.enumerated()), id: \.offset) { index, file in
                    HStack(spacing: 12) {
                        if file.photo, let image = NearPhotos.thumbnail(file.path) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else if let track = near.model?.track(path: file.path) {
                            TrackArtwork(track: track, width: file.audio ? 44 : 70, height: 44)
                        } else {
                            Artwork(url: nil, seed: file.title, icon: file.audio ? "music.note" : file.photo ? "photo" : "film", width: file.audio || file.photo ? 44 : 70, height: 44, radius: 8)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.title).font(.ui(size: 15, weight: .medium)).lineLimit(2)
                            Text(Fmt.size(file.size)).font(.ui(size: 12)).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        if going, index < state.index { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                        if state.phase != "done", going, index == state.index { ProgressView() }
                    }
                }
            }
        }
    }

    private func problem(_ state: NearSend.State) -> String {
        switch state.failure {
        case "code": return L("Ce code n'est pas complet, ou il n'est plus valable.")
        case "introuvable": return L("Téléphone introuvable. Les deux doivent être sur le même Wi-Fi, avec le code encore affiché.")
        case "place": return L("Pas assez de place libre pour recevoir ces fichiers.")
        case "délai": return L("Pas de réponse à temps. Recommencez.")
        case "fichiers": return L("{n} fichier(s) n'ont pas pu être préparés pour l'envoi.", ["n": "\(state.skipped)"])
        case "apps": return L("Ce sont des applications Android : un iPhone ne peut pas les installer. Envoyez-les à un Android.")
        case "réseau": return L("Impossible d'ouvrir l'envoi sur ce réseau. Vérifiez le Wi-Fi, puis réessayez.")
        default: return L("La connexion a été coupée. Les fichiers déjà reçus en entier sont gardés.")
        }
    }
}

/// Réglages › De téléphone à téléphone.
struct NearSettings: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(NearSend.settingKey) private var on = true
    @State private var choosing = false

    var body: some View {
        SettingsForm(page: .near) {
            if on {
                Section {
                    HStack(spacing: 12) {
                        choice("arrow.up.circle.fill", L("Envoyer"), L("Choisir des vidéos et de la musique")) { choosing = true }
                        choice("arrow.down.circle.fill", L("Recevoir"), L("Scanner le code de l'autre téléphone")) { NearSend.shared.open() }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section { NearPhotosButton() } footer: {
                    Text(L("L'autre appareil doit avoir la dernière version de Cinevo pour recevoir des photos."))
                }
            }
            Section {
                Toggle(isOn: $on) { SettingsLabel(title: L("De téléphone à téléphone"), icon: "iphone.radiowaves.left.and.right", color: .blue) }
            } footer: {
                Text(L("Entre deux téléphones sur le même Wi-Fi, iPhone ou Android, sans Internet ni compte. Tout est chiffré, rien ne part sans l'accord de l'autre, et le Coffre n'est jamais proposé."))
            }
        }
        .sheet(isPresented: $choosing) { NearChooser(tracks: (model.videos + model.songs).filter { $0.exists && !$0.isFolder }) }
    }

    private func choice(_ icon: String, _ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 40)).foregroundColor(.brand)
                Text(title).font(.ui(size: 18, weight: .bold)).foregroundColor(.primary)
                Text(detail).font(.ui(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center).lineLimit(3)
            }
            .frame(maxWidth: .infinity, minHeight: 138)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct NearChooser: View {
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var chosen: Set<String> = []
    @StateObject private var sweep = Sweep()

    var body: some View {
        NavigationStack {
            List(tracks.filter { Find(search).hits($0.title) }) { track in
                Button {
                    if chosen.contains(track.path) { chosen.remove(track.path) } else { chosen.insert(track.path) }
                } label: {
                    HStack(spacing: 12) {
                        Artwork(url: track.thumbnail, seed: track.path, width: 72, height: 44)
                        Text(track.title).foregroundColor(.primary).lineLimit(2)
                        Spacer()
                        Image(systemName: chosen.contains(track.path) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(chosen.contains(track.path) ? .brand : .secondary)
                    }
                }
                .sweepItem(track.path, sweep, active: true)
            }
            .sweep(sweep, active: true, ids: $chosen) { tracks.filter { Find(search).hits($0.title) }.map(\.path) }
            .searchable(text: $search)
            .safeAreaInset(edge: .bottom) {
                if !chosen.isEmpty {
                    let list = tracks.filter { chosen.contains($0.path) }
                    HStack {
                        Text(L("{n} fichier(s), {size}", ["n": "\(list.count)", "size": Fmt.size(list.reduce(0) { $0 + ($1.filesize ?? 0) })])).font(.ui(size: 15, weight: .semibold))
                        Spacer()
                        Button(L("Tout décocher")) { chosen = [] }.font(.ui(size: 14))
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12).background(.ultraThinMaterial)
                }
            }
            .navigationTitle(L("Envoyer des fichiers…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? L("Envoyer") : L("Envoyer") + " (\(chosen.count))") {
                        let list = tracks.filter { chosen.contains($0.path) }
                        dismiss()
                        // La feuille d'envoi s'ouvre une fois celle-ci fermée.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NearSend.shared.offer(list) }
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
    }
}
