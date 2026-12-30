import SwiftUI

/// De téléphone à téléphone : envoi en Wi-Fi local, QR code à usage unique, accord du destinataire. Le moteur (transfer.py) fait tout.
final class NearSend: ObservableObject {
    static let shared = NearSend()
    static let settingKey = "nearSend"
    static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    struct State: Equatable {
        var phase = "idle", peer = "", failure = "", code = ""
        var titles: [String] = []
        var total = 0.0, done = 0.0
        var count = 0
        var qr: [String] = []
    }

    @Published var shown = false
    @Published private(set) var state = State()
    private var timer: Timer?
    private var asking = false
    private var refreshed = false
    weak var model: AppModel?

    func offer(_ tracks: [Track]) {
        open()
        send(["do": "offer", "paths": tracks.filter { $0.exists && !$0.isFolder }.map(\.path)])
    }

    /// Lien `faxel://recevoir?…` lu par l'appareil photo. Renvoie false si ce n'en est pas un.
    func receive(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "faxel", url.host?.lowercased() == "recevoir" else { return false }
        if Self.isOn && !KidsSpace.shared.active { receive(url.absoluteString) }
        return true
    }

    func receive(_ code: String) {
        open()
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
                            titles: files.map { jsonString($0["title"]) ?? "" }, total: jsonDouble(result["total"]) ?? 0, done: jsonDouble(result["done"]) ?? 0,
                            count: Int(jsonDouble(result["count"]) ?? 0), qr: (result["qr"] as? [Any] ?? []).compactMap { jsonString($0) })
            if new != self.state { self.state = new }
            if ["done", "failed"].contains(phase), new.count > 0, !self.refreshed {
                self.refreshed = true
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
        .frame(width: 260, height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(L("QR code à scanner avec l'autre téléphone"))
    }
}

private struct NearSendView: View {
    @ObservedObject private var near = NearSend.shared
    @State private var typed = ""

    var body: some View {
        let state = near.state
        NavigationStack {
            Form {
                switch state.phase {
                case "waiting":
                    Section {
                        VStack(spacing: 14) {
                            QRCode(rows: state.qr)
                            Text(state.code).font(.system(size: 19, weight: .bold, design: .monospaced)).minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity)
                    } footer: {
                        Text(L("Sur l'autre téléphone : scannez ce code avec l'appareil photo, ou tapez-le dans Réglages › De téléphone à téléphone. Il sert une seule fois."))
                    }
                    files(state)
                case "asked":
                    waiting(L("{name} regarde la liste. Rien ne part avant son accord.", ["name": state.peer]))
                case "looking":
                    waiting(L("Recherche de l'autre téléphone…"))
                case "asking":
                    Section {
                        Text(L("« {name} » veut vous envoyer {n} fichier(s), {size}.", ["name": state.peer, "n": "\(state.titles.count)", "size": Fmt.size(state.total)])).font(.headline)
                        Button(L("Accepter")) { near.reply(true) }
                        Button(L("Refuser"), role: .destructive) { near.reply(false) }
                    }
                    files(state)
                case "sending", "receiving":
                    Section {
                        ProgressView(value: min(state.done, state.total), total: max(state.total, 1))
                        Text("\(Fmt.size(state.done)) / \(Fmt.size(state.total))").monospacedDigit().foregroundColor(.secondary)
                    } header: {
                        Text(state.phase == "sending" ? L("Envoi à {name}", ["name": state.peer]) : L("Réception depuis {name}", ["name": state.peer]))
                    } footer: {
                        Text(L("Gardez Cinevo ouvert sur les deux téléphones."))
                    }
                case "done":
                    Section { Label(state.count > 0 ? L("{n} fichier(s) reçu(s), dans votre bibliothèque.", ["n": "\(state.count)"]) : L("Tout est envoyé."), systemImage: "checkmark.circle.fill").foregroundColor(.green) }
                case "refused":
                    Section { Label(L("L'autre téléphone a refusé."), systemImage: "hand.raised.fill").foregroundColor(.orange) }
                default:
                    if !state.failure.isEmpty { Section { Label(problem(state), systemImage: "exclamationmark.triangle").foregroundColor(.orange) } }
                    Section(L("Recevoir")) {
                        CodeField(text: $typed)
                        Button(L("Recevoir")) { near.receive(typed) }.disabled(typed.count < 19)
                    }
                }
            }
            .navigationTitle(L("De téléphone à téléphone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(["done", "refused", "failed", "idle"].contains(state.phase) ? L("Fermer") : L("Annuler")) { near.close() }
                }
            }
        }
        .interactiveDismissDisabled(["sending", "receiving"].contains(state.phase))
    }

    private func waiting(_ text: String) -> some View {
        Section { HStack(spacing: 12) { ProgressView(); Text(text) } }
    }

    private func files(_ state: NearSend.State) -> some View {
        Section(L("{n} fichier(s), {size}", ["n": "\(state.titles.count)", "size": Fmt.size(state.total)])) {
            ForEach(Array(state.titles.enumerated()), id: \.offset) { Text($0.element).lineLimit(2) }
        }
    }

    private func problem(_ state: NearSend.State) -> String {
        switch state.failure {
        case "code": return L("Ce code n'est pas complet, ou il n'est plus valable.")
        case "introuvable": return L("Téléphone introuvable. Les deux doivent être sur le même Wi-Fi, avec le code encore affiché.")
        case "place": return L("Pas assez de place libre pour recevoir ces fichiers.")
        case "délai": return L("Pas de réponse à temps. Recommencez.")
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
            Section {
                Toggle(isOn: $on) { SettingsLabel(title: L("De téléphone à téléphone"), icon: "iphone.radiowaves.left.and.right", color: .blue) }
                if on {
                    Button(L("Envoyer des fichiers…")) { choosing = true }
                    Button(L("Recevoir")) { NearSend.shared.open() }
                }
            } footer: {
                Text(L("Entre deux téléphones sur le même Wi-Fi, iPhone ou Android, sans Internet ni compte. Tout est chiffré, rien ne part sans l'accord de l'autre, et le Coffre n'est jamais proposé."))
            }
        }
        .sheet(isPresented: $choosing) { NearChooser(tracks: (model.videos + model.songs).filter { $0.exists && !$0.isFolder }) }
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
            .navigationTitle(L("Envoyer des fichiers…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Envoyer")) {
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
