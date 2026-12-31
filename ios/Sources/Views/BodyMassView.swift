import SwiftUI

/// Calcul de l'IMC (adultes), seuils de l'Organisation mondiale de la santé. Même calcul que src/faxel/core/bmi.py.
enum BodyMass {
    static let limits: [Double] = [18.5, 25.0, 30.0]
    static let heights = 100.0...250.0      // cm
    static let weights = 20.0...400.0       // kg
    static let scale = 15.0...40.0          // bornes de la jauge
    static let pound = 0.45359237
    static let inch = 2.54

    static func index(height: Double, weight: Double) -> Double? {
        guard heights.contains(height), weights.contains(weight) else { return nil }
        let metres = height / 100
        return (weight / (metres * metres) * 10).rounded() / 10
    }

    /// 0 : insuffisant, 1 : normal, 2 : surpoids, 3 : obésité.
    static func category(_ value: Double) -> Int { limits.filter { value >= $0 }.count }

    static func usual(height: Double) -> (Double, Double) {
        let square = height / 100 * height / 100
        return (limits[0] * square, 24.9 * square)
    }

    static func place(_ value: Double) -> Double {
        min(1, max(0, (value - scale.lowerBound) / (scale.upperBound - scale.lowerBound)))
    }

    static let colors: [Color] = [.blue, .green, .orange, .red]

    static func name(_ category: Int) -> String {
        [L("Poids insuffisant"), L("Corpulence normale"), L("Surpoids"), L("Obésité")][category]
    }
}

/// Réglages › Extras › Calculer mon IMC.
struct BodyMassView: View {
    /// La taille est retenue ; le poids ne l'est jamais.
    @AppStorage("bodyHeight") private var savedHeight = 0.0
    @AppStorage("bodyImperial") private var imperial = Locale.current.measurementSystem == .us
    @State private var height = ""
    @State private var inches = ""
    @State private var weight = ""
    @FocusState private var typing: Bool

    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private var centimetres: Double? {
        guard let value = number(height) else { return nil }
        guard imperial else { return value }
        return (value * 12 + (number(inches) ?? 0)) * BodyMass.inch
    }

    private var kilos: Double? { number(weight).map { imperial ? $0 * BodyMass.pound : $0 } }

    private var value: Double? {
        guard let centimetres, let kilos else { return nil }
        return BodyMass.index(height: centimetres, weight: kilos)
    }

    var body: some View {
        SettingsForm(page: .bodyMass) {
            Section {
                Picker(L("Unités"), selection: $imperial) {
                    Text(L("cm et kg")).tag(false)
                    Text(L("pieds et livres")).tag(true)
                }
                .pickerStyle(.segmented)
                if imperial {
                    field(L("Votre taille"), $height, L("pieds"))
                    field("", $inches, L("pouces"))
                } else {
                    field(L("Votre taille"), $height, "cm")
                }
                field(L("Votre poids"), $weight, imperial ? "lb" : "kg")
            } footer: {
                Text(L("Votre taille est retenue sur cet appareil. Votre poids n'est jamais enregistré."))
            }
            if let value, let centimetres {
                Section { result(value, centimetres) }
            } else if centimetres != nil, kilos != nil {
                Section { Text(L("Vérifiez la taille et le poids.")).foregroundColor(.secondary) }
            }
            Section {
                Text(L("L'IMC est un repère pour les adultes, pas un diagnostic. Il ne convient pas aux moins de 18 ans, pendant une grossesse, ni aux personnes très musclées. Pour une question de santé, parlez-en à un médecin."))
                    .font(.ui(size: 13)).foregroundColor(.secondary)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(L("OK")) { typing = false }
            }
        }
        .onAppear(perform: fillHeight)
        .onChange(of: imperial) { _ in
            weight = ""
            fillHeight()
        }
        .onChange(of: height + "/" + inches) { _ in
            if let centimetres, BodyMass.heights.contains(centimetres) { savedHeight = centimetres }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ unit: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($typing)
                .accessibilityLabel(title.isEmpty ? unit : title)
            Text(unit).foregroundColor(.secondary)
        }
    }

    private func fillHeight() {
        guard savedHeight > 0 else { return }
        if imperial {
            let total = Int((savedHeight / BodyMass.inch).rounded())
            height = "\(total / 12)"
            inches = "\(total % 12)"
        } else {
            height = "\(Int(savedHeight.rounded()))"
        }
    }

    private func shown(_ kilos: Double) -> String {
        "\(Int((imperial ? kilos / BodyMass.pound : kilos).rounded())) \(imperial ? "lb" : "kg")"
    }

    private func result(_ value: Double, _ centimetres: Double) -> some View {
        let category = BodyMass.category(value)
        let usual = BodyMass.usual(height: centimetres)
        return VStack(spacing: 12) {
            Text(L("Votre IMC")).font(.ui(size: 14)).foregroundColor(.secondary)
            Text(value.formatted(.number.precision(.fractionLength(1))))
                .font(.ui(size: 46, weight: .bold)).monospacedDigit()
            Text(BodyMass.name(category))
                .font(.ui(size: 15, weight: .semibold))
                .foregroundColor(BodyMass.colors[category])
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(BodyMass.colors[category].opacity(0.14), in: Capsule())
            gauge(value)
            Text(L("Pour votre taille, la zone normale va de {low} à {high}.", ["low": shown(usual.0), "high": shown(usual.1)]))
                .font(.ui(size: 13)).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func gauge(_ value: Double) -> some View {
        let edges: [Double] = [0] + BodyMass.limits.map(BodyMass.place) + [1]
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { i in
                        BodyMass.colors[i].opacity(0.75).frame(width: geo.size.width * (edges[i + 1] - edges[i]))
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
                .offset(y: 5)
                Circle()
                    .fill(Color(.systemBackground))
                    .overlay(Circle().stroke(Color.primary, lineWidth: 3))
                    .frame(width: 20, height: 20)
                    .offset(x: (geo.size.width - 20) * BodyMass.place(value))
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}
