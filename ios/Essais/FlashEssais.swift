func flashTests(_ text: String) {
    var finder = FlashFinder(cells: 8), count = 0, wrong = 0
    for row in text.split(separator: "\n") {
        let words = row.split(separator: " ").map(String.init)
        if words[0] == "case" { finder = FlashFinder(cells: 8) } else if words[0] == "expect" {
            count += 1
            let found = finder.spans.map { "\(Int(($0.start * 1000).rounded()))-\(Int(($0.end * 1000).rounded()))" }
            if found != Array(words.dropFirst()) { wrong += 1 }
        } else if let time = Int(words[0]) {
            finder.feed(Double(time) / 1000, words.dropFirst().map { UInt8($0)! })
        }
    }
    check(count == 12 && wrong == 0, "flashs : \(count) cas communs, \(wrong) différent(s)")
}
