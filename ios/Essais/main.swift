// Essais du code iPhone, lancés avant chaque publication : ios/Essais/lancer.sh
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "ok     " : "ÉCHEC  ") + name)
    if !ok { failures += 1 }
}

/// Une enveloppe comme celle d'Apple : octets binaires, fiche XML, octets binaires.
func envelope(_ body: String) -> Data {
    var data = Data([0x30, 0x82, 0x2F, 0x0A, 0x06, 0x09, 0x00, 0xFF, 0x3C, 0x3F])
    data.append(Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict>\(body)</dict></plist>".utf8))
    data.append(Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
    return data
}

let end = Date(timeIntervalSince1970: 1_798_884_000) // 2027-01-02 10:00 UTC
let created = "<key>CreationDate</key><date>2026-12-26T10:00:00Z</date>"
let good = envelope(created + "<key>TimeToLive</key><integer>7</integer><key>ExpirationDate</key><date>2027-01-02T10:00:00Z</date>")

check(SignatureDate.read(good) == .until(end), "date lue")
check(SignatureDate.read(Data([1, 2, 3]) + good.dropFirst(0)) == .until(end), "date lue après d'autres octets")
check(SignatureDate.read((Data([9, 9]) + good).dropFirst(2)) == .until(end), "date lue dans une tranche de données")
check(SignatureDate.read(nil) == .missing, "fichier absent")
check(SignatureDate.read(Data()) == .unreadable, "fichier vide")
check(SignatureDate.read(Data("n'importe quoi".utf8)) == .unreadable, "fichier sans fiche")
check(SignatureDate.read(good.prefix(120)) == .unreadable, "fichier coupé")
check(SignatureDate.read(envelope(created)) == .unreadable, "pas de date de fin")
check(SignatureDate.read(envelope("<key>ExpirationDate</key><string>demain</string>")) == .unreadable, "date écrite en texte")
check(SignatureDate.read(envelope(created + "<key>ExpirationDate</key><date>2020-01-01T00:00:00Z</date>")) == .unreadable, "fin avant le début")

func before(_ hours: Double) -> Date { end.addingTimeInterval(-hours * 3600) }
check(SignatureDate.reminders(until: end, now: before(100)).map(\.date) == [before(48), before(24)], "deux rappels, 48 h et 24 h avant")
check(SignatureDate.reminders(until: end, now: before(30)).map(\.hours) == [24], "un seul rappel à 30 h de la fin")
check(SignatureDate.reminders(until: end, now: before(24)).isEmpty, "aucun rappel à 24 h pile")
check(SignatureDate.reminders(until: end, now: before(-5)).isEmpty, "aucun rappel après la fin")
check(SignatureDate.daysLeft(until: end, now: before(24 * 7)) == 7, "7 jours")
check(SignatureDate.daysLeft(until: end, now: before(47)) == 1, "47 h : 1 jour entier")
check(SignatureDate.daysLeft(until: end, now: before(-50)) == 0, "jamais de jours négatifs")

let start = Date()
for _ in 0..<100 { _ = SignatureDate.read(good) }
print("lecture : \(Int(Date().timeIntervalSince(start) * 10_000)) µs en moyenne")
kidsTests()
voiceTests()
ledgerTests()
if CommandLine.arguments.count > 1, let cases = try? String(contentsOfFile: CommandLine.arguments[1] + "/recall.txt", encoding: .utf8) {
    recallTests(cases)
    sweepTests()
    builderTests((try? String(contentsOfFile: CommandLine.arguments[1] + "/builder.txt", encoding: .utf8)) ?? "")
    ordersTests((try? String(contentsOfFile: CommandLine.arguments[1] + "/orders.txt", encoding: .utf8)) ?? "")
    flashTests((try? String(contentsOfFile: CommandLine.arguments[1] + "/flashes.txt", encoding: .utf8)) ?? "")
} else {
    check(false, "cas communs du rappel introuvables")
}
print(failures == 0 ? "Tous les essais passent." : "\(failures) échec(s).")
exit(failures == 0 ? 0 : 1)
