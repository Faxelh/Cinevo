import Foundation

/// Les mêmes cas que Python et Kotlin.
func recallTests(_ text: String) {
    var stop = 0.0, lines: [Recall.Line] = [], chapters: [Double] = [], count = 0, wrong = 0
    for row in text.split(separator: "\n") {
        let words = row.split(separator: " ").map(String.init)
        switch words[0] {
        case "stop": stop = Double(words[1])!; lines = []; chapters = []
        case "cue": lines.append(.init(start: Double(words[1])!, end: Double(words[2])!, letters: Int(words[3])!))
        case "chapter": chapters.append(Double(words[1])!)
        case "expect":
            let clips = Recall.plan(stop: stop, lines: lines, chapters: chapters)
            count += 1
            if clips.map({ Int(($0.start * 1000).rounded()) }) != words.dropFirst().map({ Int($0)! }) || clips.contains(where: { $0.end > stop }) { wrong += 1 }
        default: break
        }
    }
    check(count == 40 && wrong == 0, "rappel : \(count) cas communs, \(wrong) différent(s)")
    check(Recall.spoken("[rires] Déjà là ?") == 6 && Recall.spoken("♪ La vie ♪") == 0, "rappel : seulement ce qui est dit")
    check(!Recall.due(lastSeen: nil, now: 1e9) && !Recall.due(lastSeen: 1e9 - 200_000, now: 1e9) && Recall.due(lastSeen: 1e9 - 259_200, now: 1e9), "rappel : après trois jours")
}
