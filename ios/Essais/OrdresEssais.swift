func ordersTests(_ text: String) {
    var count = 0, wrong = 0
    for row in text.split(separator: "\n") where !row.hasPrefix("#") {
        let parts = row.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        count += 1
        let found = VoiceOrders.parse(parts[1], parts[0]).map { "\($0.order) \($0.rank)" } ?? ""
        if found != parts[2] { wrong += 1; print("       \(parts[1]) → « \(found) » au lieu de « \(parts[2]) »") }
    }
    check(count == 26 && wrong == 0, "mains libres : \(count) phrases communes, \(wrong) différente(s)")
}
