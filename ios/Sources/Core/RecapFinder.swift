import AVFoundation
import Foundation

/// « Passer le récapitulatif » : le passage avant l'intro est-il un récapitulatif ?
///
/// Un récapitulatif (« Précédemment dans… ») est fait de courts extraits de l'épisode précédent.
/// On prend l'empreinte sonore de ce passage et celle de tout l'épisode précédent : chaque extrait
/// repris forme un petit paquet d'empreintes identiques, alignées. S'ils couvrent une bonne part
/// du passage, c'est un récapitulatif. Sinon, c'est une scène d'ouverture, à ne pas sauter.
enum RecapFinder {
    private static let chunk: Double = 120

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Attend une tâche asynchrone (les appelants travaillent déjà hors du fil principal).
    private static func wait<T>(_ fallback: T, _ work: @escaping @Sendable () async -> T) -> T {
        let box = Box(fallback)
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .utility) {
            box.value = await work()
            done.signal()
        }
        done.wait()
        return box.value
    }

    private static func samples(_ url: URL, start: Double, seconds: Double) -> [Float] {
        wait([Float]()) { (try? await SoundPrint.samples(of: url, start: start, seconds: seconds)) ?? [] }
    }

    /// true si le passage [0, introStart] reprend l'épisode précédent ; nil si l'analyse a échoué.
    static func isRecap(episode: URL, introStart: Double, previous: URL) -> Bool? {
        guard introStart >= 15 else { return false }
        let opening = samples(episode, start: 0, seconds: introStart)
        let query = SoundPrint.hashes(opening)
        guard query.count >= 30 else { return nil }
        let duration = wait(0.0) { (try? await AVURLAsset(url: previous).load(.duration).seconds) ?? 0 }
        guard duration > 60 else { return nil }
        let wanted = Set(query.map(\.hash))
        var table: [UInt32: [Int]] = [:]
        var start = 0.0
        // Tout l'épisode précédent, par tranches de 2 minutes (peu de mémoire).
        while start < duration {
            let part = samples(previous, start: start, seconds: chunk)
            if part.isEmpty { break }
            let shift = Int(start / SoundPrint.frameSeconds)
            for item in SoundPrint.hashes(part) where wanted.contains(item.hash) {
                table[item.hash, default: []].append(Int(item.time) + shift)
            }
            start += chunk
        }
        // Paquets : au moins 4 empreintes au même décalage, à moins de 2 s les unes des autres.
        var byOffset: [Int: [Int]] = [:]
        for item in query {
            guard let list = table[item.hash], list.count <= 40 else { continue }
            for other in list { byOffset[(other - Int(item.time)) / 2, default: []].append(Int(item.time)) }
        }
        let gap = Int(2 / SoundPrint.frameSeconds)
        var covered = [Bool](repeating: false, count: Int(introStart / SoundPrint.frameSeconds) + 1)
        for (_, list) in byOffset where list.count >= 60 {
            let times = list.sorted()
            var first = times[0], last = times[0], count = 1
            // Un extrait repris donne des dizaines d'empreintes alignées par seconde ; une simple
            // ressemblance de sons, quelques-unes seulement.
            func close() {
                let span = max(1, Double(last - first) * SoundPrint.frameSeconds)
                guard count >= 60, Double(count) / span >= 15 else { return }
                for i in first...last where i < covered.count { covered[i] = true }
            }
            for time in times.dropFirst() {
                if time - last > gap { close(); first = time; count = 0 }
                last = time
                count += 1
            }
            close()
        }
        let share = Double(covered.filter { $0 }.count) / Double(covered.count)
        return share >= 0.2
    }
}
