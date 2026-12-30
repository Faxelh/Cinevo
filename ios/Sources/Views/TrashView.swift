import SwiftUI

/// Corbeille de 30 jours. `vault` : celle du Coffre, ouverte depuis le Coffre et fermée dès qu'il se verrouille.
struct TrashView: View {
    var vault = false
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Item] = []
    @State private var on = true
    @State private var loaded = false
    @State private var size: Double = 0
    @State private var emptying = false
    @State private var erasing: Item?

    private struct Item: Identifiable {
        let id: String
        let title: String
        let days: Int
        let size: Double
    }

    var body: some View {
        if vault {
            NavigationStack {
                List { content }
                    .navigationTitle(L("Corbeille du Coffre"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Fermer")) { dismiss() } } }
            }
            .onChange(of: model.vaultUnlocked) { open in if !open { dismiss() } }
        } else {
            SettingsForm(page: .trash) { content }
        }
    }

    @ViewBuilder private var content: some View {
        Section {
            if !vault {
                Toggle(isOn: Binding(get: { on }, set: { value in on = value; send("turn", ["on": value]) })) {
                    SettingsLabel(title: L("Garder 30 jours les fichiers supprimés"), icon: "trash.fill", color: .red)
                }
                .disabled(!loaded)
            }
            HStack {
                Text(L("Place occupée"))
                Spacer()
                Text(Fmt.size(size)).foregroundColor(.secondary)
            }
        } footer: {
            Text(vault ? L("Ces fichiers restent protégés dans le Coffre.")
                 : L("La place n'est libérée qu'après 30 jours, ou quand vous videz la corbeille. Les fichiers du Coffre ont leur propre corbeille, dans le Coffre."))
        }
        .confirmationDialog(L("Vider la corbeille ? Cette action est définitive."), isPresented: $emptying, titleVisibility: .visible) {
            Button(L("Vider la corbeille"), role: .destructive) { send("empty") }
            Button(L("Annuler"), role: .cancel) {}
        }
        Section {
            ForEach(items) { item in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).lineLimit(2)
                        Text(L("{n} jour(s) restant(s)", ["n": "\(item.days)"]) + " · " + Fmt.size(item.size))
                            .font(.ui(size: 12)).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(L("Récupérer")) { send("restore", ["ids": [item.id]]) }.buttonStyle(.bordered)
                }
                .swipeActions {
                    Button(L("Effacer")) { erasing = item }.tint(.red)
                }
            }
            if loaded && items.isEmpty { Text(L("La corbeille est vide.")).foregroundColor(.secondary) }
        }
        .onAppear { if !loaded { send("list") } }
        .confirmationDialog(L("Effacer ce fichier ? Cette action est définitive."), isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }),
                            titleVisibility: .visible, presenting: erasing) { item in
            Button(L("Effacer"), role: .destructive) { send("erase", ["ids": [item.id]]) }
            Button(L("Annuler"), role: .cancel) {}
        } message: { Text($0.title) }
        if !items.isEmpty {
            Section { Button(L("Vider la corbeille"), role: .destructive) { emptying = true } }
        }
    }

    private func send(_ what: String, _ values: [String: Any] = [:]) {
        var values = values
        values["do"] = what
        values["vault"] = vault
        PythonEngine.shared.run("trash", values) { result in
            if vault && !model.vaultUnlocked { return }
            if !jsonBool(result["ok"]) { model.show(L("Cela n'a pas marché pour tous les fichiers."), .error) }
            guard let list = result["items"] as? [[String: Any]] else { return }
            on = jsonBool(result["on"])
            size = jsonDouble(result["size"]) ?? 0
            items = list.map { Item(id: jsonString($0["id"]) ?? "", title: jsonString($0["title"]) ?? "", days: Int(jsonDouble($0["days"]) ?? 0), size: jsonDouble($0["size"]) ?? 0) }
            loaded = true
            if what == "restore" { model.refreshLibrary() }
        }
    }
}
