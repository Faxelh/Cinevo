import SwiftUI

/// État du budget Internet, tenu par le moteur (budget.py) : le même calcul sur les trois systèmes.
struct BudgetState: Equatable {
    var on = false
    var limit = 0.0
    var used = 0.0
    var metered = false
    var reached = false
    var allowed = false

    init() {}

    init?(_ values: [String: Any]) {
        guard values["used"] != nil else { return nil }
        on = jsonBool(values["on"])
        limit = jsonDouble(values["limit"]) ?? 0
        used = jsonDouble(values["used"]) ?? 0
        metered = jsonBool(values["metered"])
        reached = jsonBool(values["reached"])
        allowed = jsonBool(values["allowed"])
    }
}

/// Réglages › Téléchargements › Budget Internet.
struct BudgetSettings: View {
    @State private var state = BudgetState()
    @State private var ready = false

    private static let mega = 1_048_576.0
    private static let choices = [250, 500, 1024, 2048, 3072, 5120, 10_240, 20_480, 51_200].map { Double($0) * mega }

    var body: some View {
        SettingsForm(page: .budget) {
            Section {
                HStack {
                    Text(L("Utilisé ce mois-ci"))
                    Spacer()
                    Text(state.used > 0 ? Fmt.size(state.used) : "0").foregroundColor(.secondary).monospacedDigit()
                }
                if state.on, state.limit > 0 {
                    ProgressView(value: min(1, state.used / state.limit))
                        .tint(state.used >= state.limit ? .red : state.used >= state.limit * 0.8 ? .orange : .brand)
                }
                Label(state.metered ? L("Connexion comptée en ce moment") : L("Connexion non comptée en ce moment (Wi-Fi)"),
                      systemImage: state.metered ? "antenna.radiowaves.left.and.right" : "wifi")
                    .foregroundColor(.secondary)
            } footer: {
                Text(L("Seuls les téléchargements de Cinevo sur une connexion comptée (données mobiles, partage de connexion) entrent dans ce total. La navigation et les vidéos regardées en ligne n'y sont pas."))
            }
            Section {
                Toggle(isOn: Binding(get: { state.on }, set: { on in
                    send(["on": on, "limit": state.limit > 0 ? state.limit : Self.choices[3]])
                })) {
                    SettingsLabel(title: L("Plafond mensuel"), icon: "gauge.with.dots.needle.67percent", color: .orange)
                }
                if state.on {
                    Picker(L("Plafond"), selection: Binding(get: { state.limit }, set: { send(["limit": $0]) })) {
                        ForEach(Self.choices, id: \.self) { Text(Fmt.size($0)).tag($0) }
                    }
                }
                if state.reached {
                    Label(L("Plafond Internet du mois atteint : la file attend le Wi-Fi ou le mois prochain."), systemImage: "pause.circle.fill")
                        .foregroundColor(.orange)
                    Button(L("Continuer quand même ce mois-ci")) { send(["allow": true]) }
                } else if state.allowed {
                    Button(L("Appliquer de nouveau le plafond")) { send(["allow": false]) }
                }
            } footer: {
                Text(L("Au plafond, la file s'arrête et repart toute seule en Wi-Fi ou le mois suivant."))
            }
            Section {
                Button(L("Remettre le compteur à zéro")) { send(["reset": true]) }.disabled(state.used <= 0)
            }
        }
        .disabled(!ready)
        .task {
            // Le total avance pendant un téléchargement.
            while !Task.isCancelled {
                send([:])
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    private func send(_ values: [String: Any]) {
        PythonEngine.shared.run("budget", values) { result in
            guard let found = BudgetState(result) else { return }
            ready = true
            if found != state { state = found }
        }
    }
}

/// Taille prévue, ce qui reste ce mois-ci, et la qualité conseillée.
struct SizeLine: View {
    let info: Analysis
    let media: String
    @Binding var quality: String

    private var size: Double? { info.sizes[media == "audio" ? "audio" : quality] }

    private var advice: String? {
        guard media == "video", let advice = info.advice, advice != quality, let size, let light = info.sizes[advice], light < size else { return nil }
        return advice
    }

    var body: some View {
        if let size {
            VStack(alignment: .leading, spacing: 6) {
                Text(info.left.map { L("Environ {size} · il reste {left} ce mois-ci", ["size": Fmt.size(size), "left": $0 > 0 ? Fmt.size($0) : "0"]) }
                     ?? L("Environ {size}", ["size": Fmt.size(size)]))
                    .foregroundColor(.secondary)
                if let left = info.left, size > left {
                    Label(L("Plus que ce qui reste : la file s'arrêtera au plafond."), systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                }
                if let advice {
                    Button(L("Qualité conseillée : {quality}", ["quality": qualityLabel(advice)])) { quality = advice }
                        .foregroundColor(.brand)
                }
            }
            .font(.ui(size: 13))
        }
    }
}
