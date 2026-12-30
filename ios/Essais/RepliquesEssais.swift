import Foundation

func builderTests(_ text: String) {
    var name = "", language = "", heard: [SpokenWord] = [], expected: [String] = [], wrong = 0, count = 0
    func close() {
        guard !name.isEmpty else { return }
        count += 1
        let cues = SubtitleBuilder.build(heard, language: language)
        let got = cues.map { "=|" + String(format: "%.2f|%.2f|", $0.start, $0.end) + $0.text }
        if got != expected { wrong += 1; print("       " + name); got.forEach { print($0) } }
        for (a, b) in zip(cues, cues.dropFirst()) where a.end > b.start { wrong += 1; print("       chevauchement : " + a.text) }
    }
    for row in text.split(separator: "\n").map(String.init) {
        let parts = row.components(separatedBy: "|")
        if row.hasPrefix("# ") {
            close()
            (language, name, heard, expected) = (String(parts[0].dropFirst(2)), parts[1], [], [])
        } else if parts[0] == "w" {
            heard.append(SpokenWord(start: Double(parts[1])!, end: Double(parts[2])!, text: parts[3]))
        } else {
            expected.append(row)
        }
    }
    close()
    check(count == 11 && wrong == 0, "répliques : \(count) cas communs, \(wrong) différent(s)")
    let pieces: [(text: String, start: Double, end: Double)] = [("Bon", 1, 1.2), ("jour", 1.2, 1.5), (" ", 1.5, 1.5), ("toi", 2, 2.3), (" ", 2.3, 2.3), ("?", 2.3, 2.3), (" Ça va", 3, 3.6)]
    let words = SubtitleBuilder.words(pieces, language: "fr")
    check(words.map(\.text) == ["Bonjour", "toi?", "Ça", "va"] && words[0].start == 1 && words[0].end == 1.5 && words[1].start == 2, "répliques : mots minutés du nouveau moteur d'Apple")
    check(SubtitleBuilder.isPhantom("Sous-titres réalisés par la communauté d’Amara.org", silence: 0) && !SubtitleBuilder.isPhantom("Merci d'avoir regardé dehors", silence: 0.1), "répliques : génériques imaginés écartés")
}
