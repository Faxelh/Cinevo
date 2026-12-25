import Foundation

/// Calcul d'une compression : définition, images par seconde et débit à demander, taille annoncée.
/// Le même calcul que CompressionPlan.kt et squeeze.py.
struct CompressionPlan: Equatable {
    /// Vidéo de départ, telle qu'on la regarde. Débits en kb/s.
    struct Source: Equatable {
        var width = 0
        var height = 0
        var fps = 30.0
        var duration = 0.0
        var bytes = 0.0
        var video = 0.0
        var audio = 0.0
        var hevc = false

        var short: Int { min(width, height) }
    }

    enum Level: String, CaseIterable {
        case light, balanced, high, same

        /// Petit côté voulu (0 : celui de la vidéo), exigence, son (0 : inchangé), images par seconde au plus.
        var rule: (short: Int, quality: Double, sound: Double, fps: Double) {
            switch self {
            case .light: return (480, 0.8, 96, 30)
            case .balanced: return (720, 1.0, 128, 60)
            case .high: return (1080, 1.35, 160, 60)
            case .same: return (0, 1.1, 0, 60)
            }
        }
    }

    var width: Int
    var height: Int
    var fps: Double
    var video: Int
    var audio: Int
    var hevc: Bool
    var bytes: Double
    /// Vraiment plus léger que l'original.
    var useful: Bool
    var possible = true

    /// Débit (kb/s) d'une image propre à cette définition.
    static func need(_ pixels: Int, _ fps: Double, _ hevc: Bool) -> Double {
        4500 * pow(Double(pixels) / 2_073_600, 0.8) * pow(max(fps, 1) / 30, 0.5) * (hevc ? 0.62 : 1)
    }

    static func level(_ source: Source, _ level: Level, hevc: Bool) -> CompressionPlan {
        let rule = level.rule
        let (width, height) = size(source, rule.short)
        let fps = min(source.fps, rule.fps)
        let video = min(need(width * height, fps, hevc) * rule.quality, ceiling(source, width, height, fps, hevc))
        return plan(source, width, height, fps, video, min(source.audio, rule.sound > 0 ? rule.sound : source.audio), hevc)
    }

    /// La meilleure image possible sous `limit` octets.
    static func fit(_ source: Source, limit: Double, hevc: Bool) -> CompressionPlan {
        let total = limit * 8 * 0.96 / 1000 / max(source.duration, 0.5)
        let fps = min(source.fps, 30)
        let audio = min(source.audio, total > 800 ? 128 : (total > 300 ? 96 : 48))
        let video = total - audio
        var (width, height) = size(source, 0)
        for short in [source.short] + [1080, 720, 540, 480, 360, 240].filter({ $0 < source.short }) {
            (width, height) = size(source, short)
            if video >= 0.4 * need(width * height, fps, hevc) { break }
        }
        return plan(source, width, height, fps, min(video, ceiling(source, width, height, fps, hevc)), audio, hevc, video >= 60)
    }

    /// Débit à redemander quand l'encodeur a dépassé la taille voulue.
    func again(limit: Double, got: Double) -> Int {
        max(60, Int(Double(video + audio) * limit / max(got, 1) * 0.95 - Double(audio)))
    }

    private static func even(_ value: Double) -> Int { max(2, Int(value / 2 + 0.5) * 2) }

    private static func size(_ source: Source, _ short: Int) -> (Int, Int) {
        if short <= 0 || source.short <= short { return (even(Double(source.width)), even(Double(source.height))) }
        let scale = Double(short) / Double(source.short)
        return (even(Double(source.width) * scale), even(Double(source.height) * scale))
    }

    /// Débit au-delà duquel on ne gagne plus rien : la vidéo de départ n'a pas plus de détails à donner.
    private static func ceiling(_ source: Source, _ width: Int, _ height: Int, _ fps: Double, _ hevc: Bool) -> Double {
        let ratio = pow(Double(width * height) / Double(max(1, source.width * source.height)), 0.8) * pow(fps / max(1, source.fps), 0.5)
        let codec = hevc == source.hevc ? 1 : (hevc ? 0.65 : 1.5)
        return source.video * ratio * codec * 0.9
    }

    private static func plan(_ source: Source, _ width: Int, _ height: Int, _ fps: Double, _ video: Double, _ audio: Double,
                             _ hevc: Bool, _ possible: Bool = true) -> CompressionPlan {
        let video = max(60, Int(video)), audio = Int(audio)
        let bytes = Double(video + audio) * 125 * source.duration * 1.01
        return CompressionPlan(width: width, height: height, fps: fps, video: video, audio: audio, hevc: hevc, bytes: bytes,
                               useful: possible && bytes < 0.93 * source.bytes, possible: possible)
    }
}
