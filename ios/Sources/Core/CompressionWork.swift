import AVFoundation

/// Ce que la personne a choisi : un niveau, ou une taille à ne pas dépasser.
enum CompressionChoice: Equatable {
    case level(CompressionPlan.Level)
    /// Octets.
    case limit(Double)

    func plan(_ source: CompressionPlan.Source, hevc: Bool) -> CompressionPlan {
        switch self {
        case .level(let level): return .level(source, level, hevc: hevc)
        case .limit(let bytes): return .fit(source, limit: bytes, hevc: hevc)
        }
    }
}

enum CompressionWork {
    enum Outcome: Equatable {
        /// Taille obtenue, en octets.
        case done(Double)
        /// Déjà aussi légère que possible : aucune copie n'est gardée.
        case alreadyLight
        /// La taille demandée est trop petite pour cette durée.
        case tooLong
    }

    /// Compresse une vidéo. À appeler hors du fil principal.
    static func run(_ asset: AVAsset, bytes: Double, choice: CompressionChoice, hevc: Bool, to url: URL, pipe: VideoPipe,
                    progress: @escaping (Double) -> Void) throws -> Outcome {
        let source = CompressionPlan.Source(asset, bytes: bytes)
        guard source.width > 0 else { throw VideoPipeError.unreadable }
        var plan = choice.plan(source, hevc: hevc)
        guard plan.possible else { return .tooLong }
        guard plan.useful else { return .alreadyLight }
        for attempt in 0..<3 {
            try? FileManager.default.removeItem(at: url)
            try pipe.run(asset, to: url, plan: .init(width: plan.width, height: plan.height, video: plan.video, audio: plan.audio,
                                                     hevc: plan.hevc, fps: plan.fps), progress: progress)
            let size = fileSize(url.path)
            // L'encodeur vise un débit moyen : s'il dépasse la taille voulue, on recommence un peu plus bas.
            if case .limit(let most) = choice, size > most, attempt < 2 {
                plan.video = plan.again(limit: most, got: size)
                continue
            }
            // Jamais une copie plus lourde que l'original.
            if size <= 0 || size > bytes * 0.97 {
                try? FileManager.default.removeItem(at: url)
                return .alreadyLight
            }
            return .done(size)
        }
        return .alreadyLight
    }
}
