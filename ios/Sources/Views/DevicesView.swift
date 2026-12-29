import SwiftUI

/// Réglages › Mes appareils : association par code, et « Reprise partout ».
struct DevicesSettings: View {
    @ObservedObject private var link = DeviceLink.shared
    @State private var name = ""
    @State private var typed = ""
    @State private var message = ""
    @State private var failed = false

    var body: some View {
        SettingsForm(page: .devices) {
            Section {
                Toggle(isOn: Binding(get: { link.isOn }, set: { link.set(on: $0) })) {
                    SettingsLabel(title: L("Reprise partout"), icon: "arrow.triangle.2.circlepath", color: .brand)
                }
                if link.isOn {
                    HStack {
                        Text(L("Nom de cet appareil"))
                        TextField(link.name, text: $name)
                            .multilineTextAlignment(.trailing)
                            .submitLabel(.done)
                            .onSubmit { link.set(name: name) }
                    }
                }
            } footer: {
                Text(L("Commencez une vidéo sur un appareil et continuez-la sur l'autre, au même endroit, avec la même langue et les mêmes sous-titres. La vidéo doit être sur les deux appareils, avec le même nom."))
            }
            if link.isOn {
                devices
                pairing
            }
            if !message.isEmpty {
                Section {
                    Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundColor(failed ? .orange : .green)
                }
            }
        }
        .task {
            // Le code s'efface dès que l'autre appareil l'a utilisé.
            while !Task.isCancelled {
                link.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .onDisappear { if !link.code.isEmpty { link.hideCode() } }
    }

    private var devices: some View {
        Section {
            ForEach(link.peers) { peer in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(peer.name)
                        Text(L("Vu le {date}", ["date": Date(timeIntervalSince1970: peer.seen).formatted(.dateTime.day().month().hour().minute().locale(Lang.locale))]))
                            .font(.ui(size: 12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(L("Oublier"), role: .destructive) { link.forget(peer) }.buttonStyle(.borderless)
                }
            }
            if link.peers.isEmpty {
                Text(L("Aucun appareil associé.")).foregroundColor(.secondary)
            } else {
                Button(L("Synchroniser maintenant")) {
                    link.sync { count in
                        failed = count == 0
                        message = count == 0 ? L("Aucun appareil trouvé. Ouvrez Cinevo sur l'autre appareil, sur le même Wi-Fi.") : L("Synchronisé.")
                    }
                }
            }
        } header: { Text(L("Appareils associés")) }
    }

    private var pairing: some View {
        Section {
            if link.code.isEmpty {
                Button(L("Afficher un code")) {
                    message = ""
                    link.showCode()
                }
            } else {
                VStack(spacing: 6) {
                    Text(link.code).font(.system(size: 24, weight: .bold, design: .monospaced)).textSelection(.enabled)
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text(L("Tapez ce code sur l'autre appareil. Il sert une seule fois, pendant {n} min.", ["n": "\(max(1, (link.codeLeft + 59) / 60))"]))
                        .font(.ui(size: 13)).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            HStack {
                TextField(L("Code de l'autre appareil"), text: $typed)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(size: 17, design: .monospaced))
                    // Les tirets se mettent tout seuls, tous les quatre signes.
                    .onChange(of: typed) { text in
                        let signs = Array(text.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(16))
                        let shown = stride(from: 0, to: signs.count, by: 4).map { String(signs[$0..<min($0 + 4, signs.count)]) }.joined(separator: "-")
                        if shown != text { typed = shown }
                    }
                if link.busy { ProgressView() } else {
                    Button(L("Associer"), action: join).disabled(typed.count < 19)
                }
            }
        } header: {
            Text(L("Associer un appareil"))
        } footer: {
            Text(L("Les deux appareils doivent être sur le même Wi-Fi, avec Cinevo ouvert. Les échanges sont chiffrés et ne passent par aucun serveur. Le Coffre n'est jamais partagé."))
        }
    }

    private func join() {
        message = ""
        link.join(typed) { found, badCode in
            failed = found == nil
            if let found {
                typed = ""
                message = L("Associé à « {name} ».", ["name": found])
            } else {
                message = badCode ? L("Ce code n'est pas complet.") : L("Appareil introuvable. Vérifiez le code, le Wi-Fi, et que Cinevo est ouvert sur l'autre appareil.")
            }
        }
    }
}
