import PhotosUI
import SwiftUI

// MARK: - Catalogues des styles du lecteur

/// Un style au choix (pochette, visualiseur ou fond) : identifiant, nom et icône.
struct PlayerStyleOption: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
}

enum PlayerStyles {
    static var covers: [PlayerStyleOption] {
        [
            .init(id: "square", name: L("Pochette"), icon: "square.fill"),
            .init(id: "vinyl", name: L("Vinyle qui tourne"), icon: "record.circle"),
            .init(id: "round", name: L("Rond qui pulse"), icon: "circle.fill"),
            .init(id: "neon", name: L("Néon"), icon: "light.max"),
            .init(id: "cd", name: L("CD irisé"), icon: "opticaldisc"),
            .init(id: "cassette", name: L("Cassette"), icon: "recordingtape"),
            .init(id: "polaroid", name: L("Polaroid"), icon: "photo"),
            .init(id: "floating", name: L("Reflet flottant"), icon: "square.on.square"),
            .init(id: "hexagon", name: L("Hexagone lumineux"), icon: "hexagon.fill"),
            .init(id: "halo", name: L("Halo qui respire"), icon: "sun.max.fill"),
            .init(id: "film", name: L("Pellicule"), icon: "film"),
            .init(id: "tv", name: L("Télé rétro"), icon: "tv"),
            .init(id: "phone", name: L("Écran de téléphone"), icon: "iphone"),
            .init(id: "card3d", name: L("Carte 3D"), icon: "rotate.3d"),
            .init(id: "fan", name: L("Éventail"), icon: "rectangle.stack.fill"),
            .init(id: "mosaic", name: L("Mosaïque"), icon: "square.grid.3x3.fill"),
            .init(id: "bubble", name: L("Bulle"), icon: "bubble.left.fill"),
            .init(id: "heart", name: L("Cœur"), icon: "heart.fill"),
            .init(id: "star", name: L("Étoile"), icon: "star.fill"),
            .init(id: "diamond", name: L("Losange"), icon: "diamond.fill"),
            .init(id: "goldframe", name: L("Cadre doré"), icon: "photo.artframe"),
            .init(id: "glass", name: L("Verre dépoli"), icon: "rectangle.portrait.on.rectangle.portrait"),
            .init(id: "split", name: L("Coupée en deux"), icon: "rectangle.split.2x1.fill"),
            .init(id: "orbit", name: L("Satellite"), icon: "circle.dashed"),
            .init(id: "spinner", name: L("Anneau qui tourne"), icon: "arrow.triangle.2.circlepath"),
            .init(id: "stamp", name: L("Timbre"), icon: "envelope.fill"),
            .init(id: "sticker", name: L("Autocollant"), icon: "seal.fill"),
            .init(id: "eclipse", name: L("Éclipse"), icon: "moon.fill"),
        ]
    }

    static var visualizers: [PlayerStyleOption] {
        [
            .init(id: "bars", name: L("Barres"), icon: "chart.bar.fill"),
            .init(id: "mirror", name: L("Barres miroir"), icon: "waveform"),
            .init(id: "wave", name: L("Onde"), icon: "waveform.path"),
            .init(id: "rainbow", name: L("Arc-en-ciel"), icon: "rainbow"),
            .init(id: "dots", name: L("Points"), icon: "circle.grid.3x3.fill"),
            .init(id: "leds", name: L("Vumètre à LED"), icon: "square.stack.3d.up.fill"),
            .init(id: "flame", name: L("Flammes"), icon: "flame.fill"),
            .init(id: "ribbons", name: L("Rubans"), icon: "scribble.variable"),
            .init(id: "heartbeat", name: L("Battement de cœur"), icon: "waveform.path.ecg"),
            .init(id: "bubbles", name: L("Bulles"), icon: "circle.circle"),
            .init(id: "stars", name: L("Étoiles filantes"), icon: "sparkles"),
            .init(id: "skyline", name: L("Ville la nuit"), icon: "building.2.fill"),
            .init(id: "neonwave", name: L("Onde néon"), icon: "water.waves"),
            .init(id: "dna", name: L("Double hélice"), icon: "allergens"),
            .init(id: "comet", name: L("Comète"), icon: "moon.stars.fill"),
            .init(id: "ripples", name: L("Ronds dans l'eau"), icon: "drop.fill"),
            .init(id: "confetti", name: L("Confettis"), icon: "party.popper.fill"),
            .init(id: "steps", name: L("Escalier"), icon: "stairs"),
            .init(id: "pulse", name: L("Pouls"), icon: "dot.radiowaves.left.and.right"),
            .init(id: "matrix", name: L("Pluie de points"), icon: "circle.grid.cross.fill"),
            .init(id: "zigzag", name: L("Éclair"), icon: "bolt.fill"),
            .init(id: "petals", name: L("Pétales"), icon: "camera.macro"),
            .init(id: "blocks", name: L("Blocs colorés"), icon: "square.split.2x2.fill"),
            .init(id: "spectrum", name: L("Spectre dégradé"), icon: "chart.xyaxis.line"),
            .init(id: "snake", name: L("Serpent"), icon: "point.3.connected.trianglepath.dotted"),
            .init(id: "none", name: L("Aucun"), icon: "nosign"),
        ]
    }

    static var backgrounds: [PlayerStyleOption] {
        [
            .init(id: "artwork", name: L("Pochette floue"), icon: "photo.fill"),
            .init(id: "aurora", name: L("Aurore animée"), icon: "sparkles"),
            .init(id: "rainbow", name: L("Dégradé arc-en-ciel"), icon: "rainbow"),
            .init(id: "photo", name: L("Ma photo"), icon: "person.crop.square"),
            .init(id: "black", name: L("Noir profond"), icon: "moon.fill"),
        ]
    }

    /// Changement automatique : 0 = manuel, -1 = à chaque morceau, sinon un nombre de secondes.
    static let intervals: [(value: Int, name: String)] = [
        (0, "Manuel"), (-1, "À chaque morceau"), (10, "Toutes les 10 s"), (30, "Toutes les 30 s"),
        (60, "Toutes les minutes"), (300, "Toutes les 5 minutes"),
    ]

    static func next(after value: String, in list: [PlayerStyleOption]) -> String {
        let ids = list.map(\.id).filter { $0 != "none" }
        guard let index = ids.firstIndex(of: value) else { return ids.first ?? value }
        return ids[(index + 1) % ids.count]
    }

    static func random(other than: String, in list: [PlayerStyleOption]) -> String {
        list.map(\.id).filter { $0 != than && $0 != "none" && $0 != "photo" }.randomElement() ?? than
    }
}

// MARK: - Pochettes supplémentaires

/// Les 20 pochettes ajoutées : formes, cadres et objets autour de la pochette du morceau.
struct ExtraCoverView: View {
    static let ids: Set<String> = ["hexagon", "halo", "film", "tv", "phone", "card3d", "fan", "mosaic", "bubble", "heart",
                                   "star", "diamond", "goldframe", "glass", "split", "orbit", "spinner", "stamp", "sticker", "eclipse"]
    let track: Track
    let style: String
    let playing: Bool
    let size: CGFloat
    let bass: CGFloat
    let animated: Bool

    private func art(_ width: CGFloat, _ height: CGFloat? = nil, radius: CGFloat = 0) -> some View {
        TrackArtwork(track: track, width: width, height: height ?? width, radius: radius)
    }

    var body: some View {
        let colors = artworkColors(track.id)
        let main = colors.first ?? .brand
        let pulse = animated && playing ? 1 + bass * 0.05 : 1
        TimelineView(.animation(minimumInterval: Energy.interval(1.0 / 30), paused: Energy.paused || !(animated && playing))) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Group {
                switch style {
                case "hexagon":
                    art(size * 0.86)
                        .clipShape(PolygonShape(sides: 6))
                        .overlay(PolygonShape(sides: 6).stroke(main, lineWidth: 4))
                        .shadow(color: main.opacity(0.4 + Double(bass) * 0.5), radius: 18 + bass * 24)
                        .scaleEffect(pulse)
                case "halo":
                    ZStack {
                        ForEach(0..<3) { ring in
                            Circle()
                                .stroke(main.opacity(0.5 - Double(ring) * 0.14), lineWidth: 2)
                                .frame(width: size * (0.82 + CGFloat(ring) * 0.07 + bass * 0.08))
                        }
                        art(size * 0.74).clipShape(Circle())
                    }
                case "film":
                    VStack(spacing: 0) {
                        sprockets
                        art(size * 0.8, size * 0.62)
                        sprockets
                    }
                    .padding(.horizontal, 8)
                    .background(Color(white: 0.08))
                    .rotationEffect(.degrees(playing ? -2 : 0))
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 10)
                case "tv":
                    VStack(spacing: 6) {
                        art(size * 0.72, size * 0.54, radius: 18)
                            .overlay(scanlines.clipShape(RoundedRectangle(cornerRadius: 18)))
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 26).fill(Color(red: 0.36, green: 0.22, blue: 0.14)))
                        HStack(spacing: size * 0.3) {
                            Capsule().fill(Color(white: 0.2)).frame(width: 8, height: 24).rotationEffect(.degrees(-25))
                            Capsule().fill(Color(white: 0.2)).frame(width: 8, height: 24).rotationEffect(.degrees(25))
                        }
                    }
                    .scaleEffect(pulse)
                case "phone":
                    art(size * 0.5, size * 0.86, radius: 26)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 32).fill(Color.black))
                        .overlay(Capsule().fill(Color.black).frame(width: size * 0.16, height: 10).padding(.top, 14), alignment: .top)
                        .shadow(color: main.opacity(0.5), radius: 22)
                        .scaleEffect(pulse)
                case "card3d":
                    art(size * 0.78, radius: 20)
                        .rotation3DEffect(.degrees(sin(time * 0.6) * 18), axis: (x: 0.2, y: 1, z: 0))
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                case "fan":
                    ZStack {
                        ForEach([-14.0, 0, 14.0], id: \.self) { angle in
                            art(size * 0.62, radius: 16)
                                .rotationEffect(.degrees(angle * (playing ? 1 + Double(bass) * 0.4 : 0.6)), anchor: .bottom)
                                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
                        }
                    }
                case "mosaic":
                    let tile = size * 0.84 / 3
                    VStack(spacing: 4) {
                        ForEach(0..<3) { row in
                            HStack(spacing: 4) {
                                ForEach(0..<3) { column in
                                    art(size * 0.84)
                                        .offset(x: size * 0.84 / 2 - tile * (CGFloat(column) + 0.5),
                                                y: size * 0.84 / 2 - tile * (CGFloat(row) + 0.5))
                                        .frame(width: tile, height: tile)
                                        .clipped()
                                        .scaleEffect((row + column) % 2 == 0 ? 1 + bass * 0.06 : 1)
                                }
                            }
                        }
                    }
                case "bubble":
                    art(size * 0.8)
                        .clipShape(Circle())
                        .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear],
                                                              startPoint: .topLeading, endPoint: .center)))
                        .scaleEffect(x: 1 + sin(time * 2) * 0.03, y: 1 - sin(time * 2) * 0.03)
                        .scaleEffect(pulse)
                case "heart":
                    art(size * 0.86).clipShape(HeartShape())
                        .shadow(color: Color.pink.opacity(0.6), radius: 16 + bass * 20)
                        .scaleEffect(pulse * (1 + (playing ? CGFloat(abs(sin(time * 2.4))) * 0.04 : 0)))
                case "star":
                    art(size * 0.9).clipShape(StarShape())
                        .rotationEffect(.degrees(playing ? time * 8 : 0))
                        .shadow(color: Color.yellow.opacity(0.5), radius: 16)
                case "diamond":
                    art(size * 0.64)
                        .rotationEffect(.degrees(45))
                        .clipShape(Rectangle().rotation(.degrees(0)))
                        .overlay(Rectangle().stroke(main, lineWidth: 3).rotationEffect(.degrees(45)))
                        .scaleEffect(pulse)
                case "goldframe":
                    art(size * 0.7)
                        .padding(size * 0.06)
                        .background(Rectangle().fill(LinearGradient(colors: [Color(red: 0.95, green: 0.8, blue: 0.4),
                                                                             Color(red: 0.6, green: 0.42, blue: 0.12),
                                                                             Color(red: 0.98, green: 0.88, blue: 0.55)],
                                                                    startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .shadow(color: .black.opacity(0.5), radius: 18, y: 12)
                case "glass":
                    ZStack {
                        art(size * 0.86, radius: 28).blur(radius: 18).opacity(0.7)
                        art(size * 0.66, radius: 20)
                            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.5), lineWidth: 1.5))
                    }
                    .scaleEffect(pulse)
                case "split":
                    HStack(spacing: 6 + bass * 30) {
                        art(size * 0.84, radius: 0)
                            .frame(width: size * 0.42, alignment: .leading).clipped()
                            .offset(y: -bass * 18)
                        art(size * 0.84, radius: 0)
                            .frame(width: size * 0.42, alignment: .trailing).clipped()
                            .offset(y: bass * 18)
                    }
                case "orbit":
                    ZStack {
                        art(size * 0.7).clipShape(Circle())
                        Circle().stroke(Color.white.opacity(0.18), lineWidth: 1).frame(width: size * 0.92)
                        Circle().fill(main).frame(width: 14, height: 14)
                            .shadow(color: main, radius: 8)
                            .offset(x: CGFloat(cos(time * 1.4)) * size * 0.46, y: CGFloat(sin(time * 1.4)) * size * 0.46)
                    }
                case "spinner":
                    ZStack {
                        art(size * 0.72).clipShape(Circle())
                        Circle()
                            .trim(from: 0, to: 0.75)
                            .stroke(AngularGradient(colors: colors + [colors.first ?? .brand], center: .center),
                                    style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [2, 10]))
                            .frame(width: size * 0.88)
                            .rotationEffect(.degrees(time * 60))
                    }
                case "stamp":
                    art(size * 0.68)
                        .padding(10)
                        .background(Color(white: 0.96))
                        .overlay(Rectangle().stroke(style: StrokeStyle(lineWidth: 6, dash: [2, 6])).foregroundColor(Color(white: 0.96)).padding(-3))
                        .rotationEffect(.degrees(3))
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
                case "sticker":
                    art(size * 0.74, radius: 24)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 30).fill(Color.white))
                        .rotationEffect(.degrees(-6 + sin(time) * 2))
                        .shadow(color: .black.opacity(0.35), radius: 10, x: 6, y: 10)
                default: // éclipse
                    ZStack {
                        Circle().fill(main.opacity(0.35)).frame(width: size * 0.9).blur(radius: 12 + bass * 20)
                        ZStack {
                            art(size * 0.76).clipShape(Circle())
                            Circle().fill(Color.black.opacity(0.75))
                                .frame(width: size * 0.76)
                                .offset(x: CGFloat(sin(time * 0.4)) * size * 0.5)
                        }
                        .frame(width: size * 0.76, height: size * 0.76)
                        .clipShape(Circle())
                    }
                }
            }
            .frame(width: size, height: size)
        }
    }

    private var sprockets: some View {
        HStack(spacing: 8) {
            ForEach(0..<8) { _ in RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.85)).frame(width: 12, height: 9) }
        }
        .padding(.vertical, 6)
    }

    private var scanlines: some View {
        VStack(spacing: 3) {
            ForEach(0..<40) { _ in Rectangle().fill(Color.black.opacity(0.18)).frame(height: 1) }
        }
    }
}

struct PolygonShape: Shape {
    let sides: Int
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        for index in 0..<sides {
            let angle = Double(index) / Double(sides) * 2 * .pi - .pi / 2
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

struct StarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.5
        var path = Path()
        for index in 0..<10 {
            let radius = index.isMultiple(of: 2) ? outer : inner
            let angle = Double(index) / 10 * 2 * .pi - .pi / 2
            let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * 0.92))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.32),
                      control1: CGPoint(x: rect.minX + w * 0.18, y: rect.minY + h * 0.72),
                      control2: CGPoint(x: rect.minX, y: rect.minY + h * 0.55))
        path.addArc(center: CGPoint(x: rect.minX + w * 0.25, y: rect.minY + h * 0.3), radius: w * 0.25,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addArc(center: CGPoint(x: rect.minX + w * 0.75, y: rect.minY + h * 0.3), radius: w * 0.25,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addCurve(to: CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * 0.92),
                      control1: CGPoint(x: rect.maxX, y: rect.minY + h * 0.55),
                      control2: CGPoint(x: rect.minX + w * 0.82, y: rect.minY + h * 0.72))
        return path
    }
}

// MARK: - Visualiseurs supplémentaires

/// Les 20 visualiseurs ajoutés, dessinés dans un Canvas à partir du spectre.
struct ExtraVisualizerView: View {
    static let ids: Set<String> = ["leds", "flame", "ribbons", "heartbeat", "bubbles", "stars", "skyline", "neonwave", "dna", "comet",
                                   "ripples", "confetti", "steps", "pulse", "matrix", "zigzag", "petals", "blocks", "spectrum", "snake"]
    @ObservedObject var meter: SpectrumMeter
    let style: String
    let playing: Bool

    private var values: [CGFloat] {
        let spectrum = meter.spectrum
        let count = 28
        guard spectrum.count > count else { return spectrum.map { CGFloat($0) } }
        let step = max(1, spectrum.count / count)
        return stride(from: 0, to: spectrum.count, by: step).prefix(count).map { CGFloat(spectrum[$0]) }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: Energy.interval(1.0 / 30), paused: Energy.paused || !playing)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let list = values
            let bass = CGFloat(meter.bass)
            Canvas { canvas, size in
                draw(canvas, size: size, time: time, values: list, bass: bass)
            }
        }
        .opacity(playing ? 1 : 0.35)
    }

    private func color(_ index: Int, _ count: Int, saturation: Double = 0.85) -> Color {
        Color(hue: Double(index) / Double(max(count, 1)), saturation: saturation, brightness: 1)
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func draw(_ canvas: GraphicsContext, size: CGSize, time: Double, values: [CGFloat], bass: CGFloat) {
        guard !values.isEmpty else { return }
        let count = values.count
        let w = size.width, h = size.height
        let step = w / CGFloat(count)
        switch style {
        case "leds":
            for (i, v) in values.enumerated() {
                let lit = Int(v * 6)
                for level in 0..<6 {
                    let rect = CGRect(x: CGFloat(i) * step + 1, y: h - CGFloat(level + 1) * h / 6 + 1, width: step - 2, height: h / 6 - 2)
                    let tint: Color = level > 4 ? .red : level > 2 ? .yellow : .green
                    canvas.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint.opacity(level < lit ? 0.95 : 0.12)))
                }
            }
        case "flame":
            for (i, v) in values.enumerated() {
                let height = max(3, v * h * (0.8 + 0.2 * CGFloat(sin(time * 9 + Double(i)))))
                let rect = CGRect(x: CGFloat(i) * step + 1, y: h - height, width: step - 2, height: height)
                canvas.fill(Path(roundedRect: rect, cornerRadius: step / 2),
                            with: .linearGradient(Gradient(colors: [.yellow, .orange, .red.opacity(0.6)]),
                                                  startPoint: CGPoint(x: 0, y: h), endPoint: CGPoint(x: 0, y: h - height)))
            }
        case "ribbons":
            for ribbon in 0..<3 {
                var path = Path()
                for x in stride(from: 0, through: w, by: 3) {
                    let y = h / 2 + CGFloat(sin(Double(x) / 22 + time * (1.5 + Double(ribbon)) + Double(ribbon))) * h * 0.35 * (0.3 + bass)
                    if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                canvas.stroke(path, with: .color(color(ribbon, 3).opacity(0.85)), lineWidth: 2)
            }
        case "heartbeat":
            var path = Path()
            let shift = CGFloat(time * 80).truncatingRemainder(dividingBy: w)
            for x in stride(from: 0, through: w, by: 2) {
                let local = (x + shift).truncatingRemainder(dividingBy: 70)
                var y = h / 2
                if local > 30 && local < 34 { y -= h * 0.45 * (0.4 + bass) }
                if local >= 34 && local < 38 { y += h * 0.3 * (0.4 + bass) }
                if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            canvas.stroke(path, with: .color(.green), lineWidth: 2)
        case "bubbles":
            for (i, v) in values.enumerated() {
                let rise = CGFloat((time * 18 + Double(i) * 13).truncatingRemainder(dividingBy: Double(h + 20)))
                let r = 2 + v * 7
                canvas.stroke(Path(ellipseIn: CGRect(x: CGFloat(i) * step, y: h - rise, width: r * 2, height: r * 2)),
                              with: .color(color(i, count).opacity(0.8)), lineWidth: 1.2)
            }
        case "stars":
            for i in 0..<14 {
                let x = CGFloat((time * 60 + Double(i) * 47).truncatingRemainder(dividingBy: Double(w + 40))) - 20
                let y = CGFloat(i) / 14 * h
                var trail = Path()
                trail.move(to: CGPoint(x: x, y: y))
                trail.addLine(to: CGPoint(x: x - 14 - bass * 30, y: y))
                canvas.stroke(trail, with: .linearGradient(Gradient(colors: [.white, .clear]),
                                                          startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x - 30, y: y)), lineWidth: 1.5)
            }
        case "skyline":
            for (i, v) in values.enumerated() {
                let height = max(6, v * h)
                let rect = CGRect(x: CGFloat(i) * step, y: h - height, width: step - 1, height: height)
                canvas.fill(Path(rect), with: .color(Color(white: 0.15)))
                if height > 12 {
                    for row in stride(from: h - height + 4, to: h - 2, by: 5) {
                        canvas.fill(Path(CGRect(x: rect.minX + 2, y: row, width: max(1, step - 5), height: 2)),
                                    with: .color(.yellow.opacity(v > 0.3 ? 0.9 : 0.3)))
                    }
                }
            }
        case "neonwave":
            var path = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * step + step / 2, y: h - v * h * 0.9 - 2)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            canvas.stroke(path, with: .color(.cyan.opacity(0.35)), lineWidth: 7)
            canvas.stroke(path, with: .color(.cyan), lineWidth: 2)
        case "dna":
            for i in 0..<count {
                let x = CGFloat(i) * step + step / 2
                let phase = Double(i) / 3 + time * 3
                let a = h / 2 + CGFloat(sin(phase)) * h * 0.4
                let b = h / 2 - CGFloat(sin(phase)) * h * 0.4
                var bar = Path(); bar.move(to: CGPoint(x: x, y: a)); bar.addLine(to: CGPoint(x: x, y: b))
                canvas.stroke(bar, with: .color(.white.opacity(0.25 + Double(values[i]) * 0.6)), lineWidth: 1)
                canvas.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: a - 2.5, width: 5, height: 5)), with: .color(.pink))
                canvas.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: b - 2.5, width: 5, height: 5)), with: .color(.cyan))
            }
        case "comet":
            let x = CGFloat((time * 0.4).truncatingRemainder(dividingBy: 1)) * w
            let y = h / 2 + CGFloat(sin(time * 3)) * h * 0.3
            for tail in 0..<20 {
                let tx = x - CGFloat(tail) * (4 + bass * 6)
                let r = max(0.5, 5 - CGFloat(tail) * 0.25)
                canvas.fill(Path(ellipseIn: CGRect(x: tx - r, y: y - r, width: r * 2, height: r * 2)),
                            with: .color(.orange.opacity(1 - Double(tail) / 20)))
            }
        case "ripples":
            for ring in 0..<4 {
                let grow = CGFloat((time * 0.8 + Double(ring) * 0.25).truncatingRemainder(dividingBy: 1))
                let r = grow * w / 2 * (0.6 + bass)
                canvas.stroke(Path(ellipseIn: CGRect(x: w / 2 - r, y: h / 2 - r * 0.25, width: r * 2, height: r * 0.5)),
                              with: .color(.cyan.opacity(Double(1 - grow))), lineWidth: 1.5)
            }
        case "confetti":
            for i in 0..<36 {
                let fall = CGFloat((time * 25 + Double(i * 17)).truncatingRemainder(dividingBy: Double(h + 10))) - 5
                let x = CGFloat((i * 37) % Int(max(w, 1)))
                let rect = CGRect(x: x, y: fall, width: 4, height: 2 + bass * 4)
                canvas.fill(Path(rect), with: .color(color(i, 36)))
            }
        case "steps":
            var path = Path()
            path.move(to: CGPoint(x: 0, y: h))
            for (i, v) in values.enumerated() {
                let y = h - v * h
                path.addLine(to: CGPoint(x: CGFloat(i) * step, y: y))
                path.addLine(to: CGPoint(x: CGFloat(i + 1) * step, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            canvas.fill(path, with: .linearGradient(Gradient(colors: [.purple, .blue]), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
        case "pulse":
            let r = (0.2 + bass * 0.8) * h
            for ring in 0..<3 {
                let rr = r + CGFloat(ring) * 6
                canvas.stroke(Path(ellipseIn: CGRect(x: w / 2 - rr, y: h / 2 - rr, width: rr * 2, height: rr * 2)),
                              with: .color(.white.opacity(0.6 - Double(ring) * 0.18)), lineWidth: 2)
            }
        case "matrix":
            for (i, v) in values.enumerated() {
                let drops = Int(2 + v * 6)
                for d in 0..<drops {
                    let y = CGFloat((time * 30 + Double(d * 9 + i * 5)).truncatingRemainder(dividingBy: Double(h)))
                    canvas.fill(Path(ellipseIn: CGRect(x: CGFloat(i) * step + step / 2 - 1.5, y: y, width: 3, height: 3)),
                                with: .color(.green.opacity(0.4 + Double(v) * 0.6)))
                }
            }
        case "zigzag":
            var path = Path()
            for (i, v) in values.enumerated() {
                let y = i.isMultiple(of: 2) ? h / 2 - v * h * 0.48 : h / 2 + v * h * 0.48
                let point = CGPoint(x: CGFloat(i) * step, y: y)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            canvas.stroke(path, with: .color(.yellow.opacity(0.4)), lineWidth: 5)
            canvas.stroke(path, with: .color(.white), lineWidth: 1.5)
        case "petals":
            let center = CGPoint(x: w / 2, y: h / 2)
            for (i, v) in values.enumerated() {
                let angle = Double(i) / Double(count) * 2 * .pi + time * 0.5
                let length = h * 0.15 + v * h * 0.45
                var petal = Path()
                petal.move(to: center)
                petal.addLine(to: CGPoint(x: center.x + CGFloat(cos(angle)) * length * 3, y: center.y + CGFloat(sin(angle)) * length))
                canvas.stroke(petal, with: .color(color(i, count).opacity(0.8)), lineWidth: 2)
            }
        case "blocks":
            for (i, v) in values.enumerated() {
                let side = max(3, v * h)
                let rect = CGRect(x: CGFloat(i) * step + (step - min(step - 1, side)) / 2, y: (h - side) / 2,
                                  width: min(step - 1, side), height: side)
                canvas.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color(i, count)))
            }
        case "spectrum":
            var path = Path()
            path.move(to: CGPoint(x: 0, y: h))
            for (i, v) in values.enumerated() {
                path.addLine(to: CGPoint(x: CGFloat(i) * step + step / 2, y: h - v * h))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()
            canvas.fill(path, with: .linearGradient(Gradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple]),
                                                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0)))
        default: // serpent
            var path = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * step + step / 2,
                                    y: h / 2 + CGFloat(sin(time * 4 + Double(i) / 2)) * h * 0.3 * (0.4 + v))
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            canvas.stroke(path, with: .linearGradient(Gradient(colors: [.green, .yellow]), startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                          style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Changement automatique

/// Fait tourner pochette, visualiseur et fond selon les réglages (manuel, à chaque morceau, ou toutes les N secondes).
struct PlayerStyleRotation: ViewModifier {
    @Binding var cover: String
    @Binding var visualizer: String
    @Binding var background: String
    let trackIndex: Int
    @AppStorage("faxelAutoCover") private var coverEvery = 0
    @AppStorage("faxelAutoVisualizer") private var visualizerEvery = 0
    @AppStorage("faxelAutoBackground") private var backgroundEvery = 0
    @State private var elapsed = 0
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .onReceive(tick) { _ in
                elapsed += 1
                change(when: { $0 > 0 && elapsed % $0 == 0 })
            }
            .onChange(of: trackIndex) { _ in change(when: { $0 == -1 }) }
    }

    private func change(when rule: (Int) -> Bool) {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
            if rule(coverEvery) { cover = PlayerStyles.random(other: cover, in: PlayerStyles.covers) }
            if rule(visualizerEvery) { visualizer = PlayerStyles.random(other: visualizer, in: PlayerStyles.visualizers) }
            // Une photo personnelle choisie comme fond n'est jamais remplacée automatiquement.
            if rule(backgroundEvery) && background != "photo" { background = PlayerStyles.random(other: background, in: PlayerStyles.backgrounds) }
        }
    }
}

// MARK: - Réglages : fond, pochette, visualiseur, changement automatique

/// Page « Fond du lecteur », comme dans Music : un aperçu de chaque fond, et « Ma photo ».
struct PlayerLookSettings: View {
    @AppStorage("faxelBackground") private var background = "artwork"
    @AppStorage("faxelCoverStyle") private var cover = "cassette"
    @AppStorage("faxelVisualizer") private var visualizer = "bars"
    @AppStorage("faxelAutoCover") private var coverEvery = 0
    @AppStorage("faxelAutoVisualizer") private var visualizerEvery = 0
    @AppStorage("faxelAutoBackground") private var backgroundEvery = 0
    @Binding var photoItem: PhotosPickerItem?
    @State private var choosingPhoto = false
    @State private var askingPhoto = false
    @AppStorage("faxelPlayerPhotoPath") private var photoPath = ""
    @AppStorage("faxelHideCover") private var hideCover = false
    @StateObject private var meter = SpectrumMeter()

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                    ForEach(PlayerStyles.backgrounds) { option in
                        Button {
                            if option.id == "photo" {
                                // Une photo existe déjà : la reprendre ou en choisir une autre.
                                if resolvedPhotoURL(photoPath) != nil { askingPhoto = true } else { choosingPhoto = true }
                            } else { background = option.id }
                        } label: {
                            VStack(spacing: 6) {
                                PlayerBackground(track: nil, meter: meter, style: option.id)
                                    .frame(height: 130)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(background == option.id ? Color.brand : .clear, lineWidth: 3))
                                Label(option.name, systemImage: option.icon)
                                    .font(.ui(size: 12, weight: .semibold))
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            } header: { Text(L("Fond du lecteur")) }

            Section {
                Picker(L("Pochette"), selection: $cover) {
                    ForEach(PlayerStyles.covers) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                }
                Picker(L("Visualiseur"), selection: $visualizer) {
                    ForEach(PlayerStyles.visualizers) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                }
                Toggle(L("Cacher la pochette"), isOn: $hideCover)
            } footer: {
                Text(L("Pochette cachée : le fond (ta photo, par exemple) se voit en entier. Touche deux fois la pochette dans le lecteur pour la cacher ou la remontrer."))
            }

            Section {
                intervalPicker(L("Pochette"), $coverEvery)
                intervalPicker(L("Visualiseur"), $visualizerEvery)
                intervalPicker(L("Fond"), $backgroundEvery)
            } header: {
                Text(L("Changement automatique"))
            } footer: {
                Text(L("Manuel : rien ne change tout seul. Sinon, un nouveau style est choisi au hasard à chaque morceau ou à l'intervalle choisi."))
            }
        }
        .navigationTitle(L("Apparence du lecteur"))
        .photosPicker(isPresented: $choosingPhoto, selection: $photoItem, matching: .images)
        .confirmationDialog(L("Ma photo"), isPresented: $askingPhoto, titleVisibility: .visible) {
            Button(L("Utiliser la photo actuelle")) { background = "photo" }
            Button(L("Changer de photo")) { choosingPhoto = true }
            Button(L("Annuler"), role: .cancel) {}
        }
    }

    private func intervalPicker(_ title: String, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(PlayerStyles.intervals, id: \.value) { Text(L($0.name)).tag($0.value) }
        }
    }
}
