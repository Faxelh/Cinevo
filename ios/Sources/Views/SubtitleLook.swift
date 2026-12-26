import SwiftUI

/// Style des sous-titres : styles tout faits (Netflix, Cinéma…), police, graisse, fond,
/// contour et position. Réglé une fois, appliqué à toutes les vidéos.
enum SubtitleLook {
    struct Preset: Identifiable {
        let id: String
        let name: String
        let font: String
        let bold: Bool
        let color: String
        let background: Double
        let outline: Double
    }

    static let presets: [Preset] = [
        Preset(id: "netflix", name: "Netflix", font: "system", bold: true, color: "white", background: 0, outline: 1.4),
        Preset(id: "cinema", name: "Cinéma", font: "system", bold: true, color: "yellow", background: 0, outline: 1.2),
        Preset(id: "box", name: "Fond noir", font: "system", bold: false, color: "white", background: 0.75, outline: 0),
        Preset(id: "outline", name: "Contour épais", font: "rounded", bold: true, color: "white", background: 0, outline: 2.6),
        Preset(id: "minimal", name: "Minimal", font: "system", bold: false, color: "white", background: 0, outline: 0.6),
        Preset(id: "classic", name: "Classique", font: "serif", bold: false, color: "white", background: 0.35, outline: 0.8),
        Preset(id: "typewriter", name: "Machine à écrire", font: "mono", bold: false, color: "white", background: 0.55, outline: 0.5),
    ]

    static let fonts: [(id: String, name: String)] = [
        ("system", "Système"), ("rounded", "Arrondie"), ("serif", "Élégante (serif)"), ("mono", "Machine à écrire"),
    ]

    static let positions: [(id: String, name: String)] = [
        ("bottom", "En bas"), ("raised", "Plus haut"), ("top", "En haut"),
    ]

    static func design(_ id: String) -> Font.Design {
        switch id {
        case "rounded": return .rounded
        case "serif": return .serif
        case "mono": return .monospaced
        default: return .default
        }
    }
}

/// Réglages du style des sous-titres, avec un aperçu en direct sur une image de film.
struct SubtitleLookSettings: View {
    @AppStorage("subtitlePreset") private var preset = "netflix"
    @AppStorage("subtitleFontName") private var fontName = "system"
    @AppStorage("subtitleBold") private var bold = true
    @AppStorage("subtitleColor") private var color = "white"
    @AppStorage("subtitleBackgroundOpacity") private var background = 0.0
    @AppStorage("subtitleOutline") private var outline = 1.4
    @AppStorage("subtitlePosition") private var position = "bottom"
    @AppStorage("subtitleMargin") private var margin = 0.0
    @AppStorage("subtitlePoints") private var points = 15.0
    @AppStorage("subtitleAutoContrast") private var autoContrast = true

    var body: some View {
        Section {
            preview
                .listRowInsets(EdgeInsets())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SubtitleLook.presets) { item in
                        Button {
                            apply(item)
                        } label: {
                            Text(L(item.name))
                                .font(.system(size: 13, weight: .semibold, design: SubtitleLook.design(item.font)))
                                .foregroundColor(preset == item.id ? .black : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(preset == item.id ? Color.brand : Color.primary.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(L("Style des sous-titres"))
        }
        Section {
            Picker(L("Police"), selection: custom($fontName)) {
                ForEach(SubtitleLook.fonts, id: \.id) { Text(L($0.name)).tag($0.id) }
            }
            Toggle(L("Gras"), isOn: custom($bold))
            HStack(spacing: 12) {
                Text(L("Couleur du texte"))
                Spacer()
                ForEach(SubtitleColors.all, id: \.id) { option in
                    Circle()
                        .fill(option.color)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(color == option.id ? Color.brand : Color.primary.opacity(0.25),
                                                 lineWidth: color == option.id ? 3 : 1))
                        .onTapGesture { preset = "custom"; color = option.id }
                }
            }
            slider(L("Taille du texte"), value: $points, range: 10...36, step: 1, text: "\(Int(points))")
            slider(L("Fond"), value: custom($background), range: 0...0.9, step: 0.05,
                   text: background < 0.02 ? L("Aucun") : "\(Int(background * 100)) %")
            slider(L("Contour"), value: custom($outline), range: 0...3, step: 0.2,
                   text: outline < 0.1 ? L("Aucun") : outline.formatted(.number.precision(.fractionLength(1))))
            Toggle(L("Lisibilité automatique"), isOn: $autoContrast)
            Picker(L("Position"), selection: $position) {
                ForEach(SubtitleLook.positions, id: \.id) { Text(L($0.name)).tag($0.id) }
            }
            slider(L("Marge"), value: $margin, range: 0...120, step: 5, text: "\(Int(margin))")
        } header: {
            Text(L("Réglages fins"))
        }
    }

    /// Une retouche à la main passe le style en « personnalisé ».
    private func custom<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = $0; preset = "custom" })
    }

    private func apply(_ item: SubtitleLook.Preset) {
        preset = item.id
        fontName = item.font
        bold = item.bold
        color = item.color
        background = item.background
        outline = item.outline
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(text).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private var previewPadding: CGFloat {
        let raise: CGFloat = position == "raised" ? 30 : 0
        return 14 + CGFloat(margin) * 0.4 + raise
    }

    private var preview: some View {
        ZStack(alignment: position == "top" ? .top : .bottom) {
            LinearGradient(colors: [Color(red: 0.18, green: 0.28, blue: 0.42), Color(red: 0.62, green: 0.45, blue: 0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Taille réelle : l'aperçu montre ce que donnera « 10 » comme « 30 ».
            SubtitleText(text: L("- Tu viens ce soir ?\n- Oui, je serai là."), size: CGFloat(min(max(points, 10), 36)))
                .padding(.horizontal, 16)
                .padding(position == "top" ? .top : .bottom, previewPadding)
        }
        .frame(height: 170)
        .clipped()
    }
}

/// Une ligne de sous-titre avec le style choisi (utilisée par le lecteur et l'aperçu).
struct SubtitleText: View {
    let text: String
    let size: CGFloat
    var italic = false
    var colorOverride: Color?
    /// Image claire derrière : un fond discret est ajouté pour garder le texte lisible.
    var boost = false
    /// Mot en cours, mis en couleur.
    var word: Range<Int>?
    @AppStorage("subtitleFontName") private var fontName = "system"
    @AppStorage("subtitleBold") private var bold = true
    @AppStorage("subtitleColor") private var color = "white"
    @AppStorage("subtitleBackgroundOpacity") private var background = 0.0
    @AppStorage("subtitleOutline") private var outline = 1.4

    private var styled: AttributedString {
        var out = AttributedString(text)
        guard let word, word.upperBound <= text.count else { return out }
        let from = out.index(out.startIndex, offsetByCharacters: word.lowerBound)
        let to = out.index(out.startIndex, offsetByCharacters: word.upperBound)
        out[from..<to].foregroundColor = Color.brand
        return out
    }

    var body: some View {
        let stroke = CGFloat(outline)
        Text(styled)
            .font(.system(size: size, weight: bold ? .bold : .medium, design: SubtitleLook.design(fontName)))
            .italic(italic)
            .foregroundColor(colorOverride ?? SubtitleColors.color(color))
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .shadow(color: .black.opacity(stroke > 0 ? 1 : 0), radius: stroke * 0.45, x: 0, y: 0)
            .shadow(color: .black.opacity(stroke > 0 ? 1 : 0), radius: stroke * 0.9, x: 0, y: 0)
            .shadow(color: .black.opacity(stroke > 0 ? 0.8 : 0), radius: stroke * 1.8, x: 0, y: 1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.black.opacity(boost ? max(background, 0.42) : background))
                    .animation(.easeInOut(duration: 0.4), value: boost)
            )
            .fixedSize(horizontal: false, vertical: true)
    }
}
