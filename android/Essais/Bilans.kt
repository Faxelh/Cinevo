import com.faxel.app.data.MonthLedger

fun ledgerTests() {
    val l = MonthLedger()
    l.add("2027-01", "a", "A", false, 8.0, true)
    l.add("2027-01", "a", "A", false, 60.0, false)
    l.add("2027-01", "a", "A", false, 30.0, true)
    val a = l.months["2027-01"]!!["a"]!!
    check(a.seconds == 98.0 && a.plays == 2, "bilan : temps et lectures d'un titre")
    l.forget("2027-01", "a", 30.0)
    check(a.plays == 1 && a.seconds == 68.0, "bilan : une lecture retirée")
    l.forget("2027-01", "a", 68.0)
    check(l.months["2027-01"]!!.isEmpty(), "bilan : un titre oublié n'y est plus")
    for (k in 0 until 250) l.add("2027-02", "t$k", "T$k", true, 10.0 + k, true)
    val kept = l.months["2027-02"]!!
    check(kept.size == 200 && "t249" in kept && "t0" !in kept, "bilan : les moins lus laissent la place")
    for (k in 1..30) l.add("20${30 + k / 12}-${(k % 12 + 1).toString().padStart(2, '0')}", "x", "X", false, 9.0, true)
    check(l.months.size == 25 && "2027-01" !in l.months, "bilan : vingt-cinq mois gardés")
}
