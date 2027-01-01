import Foundation

func ledgerTests() {
    var l = MonthLedger()
    l.add(month: "2027-01", path: "a", title: "A", video: false, seconds: 8, play: true)
    l.add(month: "2027-01", path: "a", title: "A", video: false, seconds: 60, play: false)
    l.add(month: "2027-01", path: "a", title: "A", video: false, seconds: 30, play: true)
    check(l.months["2027-01"]?["a"]?.seconds == 98 && l.months["2027-01"]?["a"]?.plays == 2, "bilan : temps et lectures d'un titre")
    l.forget(month: "2027-01", path: "a", seconds: 30)
    check(l.months["2027-01"]?["a"]?.plays == 1 && l.months["2027-01"]?["a"]?.seconds == 68, "bilan : une lecture retirée")
    l.forget(month: "2027-01", path: "a", seconds: 68)
    check(l.months["2027-01"]?["a"] == nil, "bilan : un titre oublié n'y est plus")
    for k in 0..<250 { l.add(month: "2027-02", path: "t\(k)", title: "T\(k)", video: true, seconds: 10 + Double(k), play: true) }
    check(l.months["2027-02"]?.count == 200 && l.months["2027-02"]?["t249"] != nil && l.months["2027-02"]?["t0"] == nil, "bilan : les moins lus laissent la place")
    for k in 1...30 { l.add(month: String(format: "20%02d-%02d", 30 + k / 12, k % 12 + 1), path: "x", title: "X", video: false, seconds: 9, play: true) }
    check(l.months.count == 25 && l.months["2027-01"] == nil, "bilan : vingt-cinq mois gardés")
    // L'ancien journal, sans relevé, se lit toujours.
    let old = Data(#"{"events":[{"path":"a","title":"A","video":true,"start":1798884000,"seconds":50}],"days":{},"video":50,"audio":0}"#.utf8)
    let journal = try? JSONDecoder().decode(PlayJournal.self, from: old)
    check(journal?.events.count == 1 && journal?.ledger == nil, "bilan : ancien journal relu")
    var played = PlayJournal()
    for t in 0...20 { played.touch(path: "p", title: "P", isVideo: true, now: 1_000_000 + Double(t) * 3, day: "2027-01-05") }
    let item = played.ledger?.months["2027-01"]?["p"]
    check(item?.plays == 1 && item?.seconds == played.events[0].seconds, "bilan : rempli pendant la lecture")
}
