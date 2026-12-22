import AVFoundation
import Foundation

/// Trouve automatiquement le générique d'une série, comme le « Passer l'intro » de Netflix.
///
/// Deux épisodes d'une même série partagent exactement la même musique de générique. On prend
/// l'empreinte sonore (la même technique que la reconnaissance de morceaux) des 8 premières
/// minutes de deux épisodes, puis on cherche les empreintes identiques. Celles du générique
/// tombent toutes avec le même décalage entre les deux épisodes et se suivent sans trou :
/// le plus gros paquet ainsi aligné, c'est l'intro. Les dialogues, eux, ne se ressemblent jamais.
///
/// (L'ancienne méthode comparait seulement le volume sonore : un silence ou un dialogue suffisait
/// à la tromper, et un seul instant différent cassait la recherche.)
enum IntroFinder {

    /// On ne regarde que le début : une intro ne se trouve jamais après 8 minutes.
    private static let lookahead: Double = 480

    /// Durées acceptables pour un générique.
    private static let shortest: Double = 10
    private static let longest: Double = 200

    /// Cherche l'intro commune à deux épisodes. Renvoie les secondes de début et de fin
    /// dans le premier épisode, ou `nil` si rien de convaincant n'a été trouvé.
    /// À appeler hors du fil principal (décodage du son).
    static func common(between first: URL, and second: URL) -> (start: Double, end: Double)? {
        let a = samples(first)
        guard a.count > Int(SoundPrint.rate * 30) else { return nil }
        let b = samples(second)
        guard b.count > Int(SoundPrint.rate * 30) else { return nil }
        return match(SoundPrint.hashes(a), SoundPrint.hashes(b))
    }

    /// Les deux décodages sont attendus ici (la fonction reste synchrone pour ses appelants).
    private final class Box: @unchecked Sendable {
        var value: [Float] = []
    }

    private static func samples(_ url: URL) -> [Float] {
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .utility) {
            box.value = (try? await SoundPrint.samples(of: url, start: 0, seconds: lookahead)) ?? []
            done.signal()
        }
        done.wait()
        return box.value
    }

    private static func match(_ a: [(hash: UInt32, time: UInt16)], _ b: [(hash: UInt32, time: UInt16)]) -> (start: Double, end: Double)? {
        guard a.count >= 50, b.count >= 50 else { return nil }
        var table: [UInt32: [UInt16]] = [:]
        for item in b { table[item.hash, default: []].append(item.time) }

        // Chaque empreinte commune vote pour un décalage (tranche dans A − tranche dans B).
        var votes: [Int: Int] = [:]
        var pairs: [(time: Int, offset: Int)] = []
        for item in a {
            guard let list = table[item.hash], list.count <= 40 else { continue }   // empreinte trop banale
            for other in list {
                let offset = Int(item.time) - Int(other)
                votes[offset, default: 0] += 1
                pairs.append((Int(item.time), offset))
            }
        }
        let frame = SoundPrint.frameSeconds
        let gap = Int(4 / frame)            // plus de 4 s sans empreinte commune : fin du passage
        var best: (start: Int, end: Int, count: Int)?
        // Les trois décalages les plus votés : le générique est presque toujours le premier.
        for (offset, _) in votes.sorted(by: { $0.value > $1.value }).prefix(3) {
            let times = pairs.filter { abs($0.offset - offset) <= 1 }.map(\.time).sorted()
            guard !times.isEmpty else { continue }
            var start = times[0], last = times[0], count = 1
            func close() {
                let duration = Double(last - start) * frame
                // Un vrai générique donne des dizaines d'empreintes communes par seconde ; le hasard, non.
                if duration >= shortest, duration <= longest, Double(count) / duration >= 5, count > (best?.count ?? 0) {
                    best = (start, last, count)
                }
            }
            for time in times.dropFirst() {
                if time - last > gap {
                    close()
                    start = time
                    count = 0
                }
                last = time
                count += 1
            }
            close()
        }
        guard let found = best, found.count >= 60 else { return nil }
        let start = Double(found.start) * frame
        let end = Double(found.end) * frame + 0.5
        // Une intro commence au début de l'épisode ou après un récapitulatif / une scène d'ouverture.
        guard start <= 300 else { return nil }
        return (start: max(0, start < 2 ? 0 : start), end: min(end, lookahead))
    }
}
