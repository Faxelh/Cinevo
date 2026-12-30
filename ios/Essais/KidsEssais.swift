func kidsTests() {
    check(["123", "1234", "12345678", "123456789", "12a4", "", "١٢٣٤"].map(KidsRules.validCode) == [false, true, true, false, false, false, false], "enfant : codes de 4 à 8 chiffres")
    check(KidsRules.remaining(limitMinutes: 30, watched: 600) == 1200 && KidsRules.remaining(limitMinutes: 30, watched: 5000) == 0 && KidsRules.remaining(limitMinutes: 0, watched: 9999) == nil, "enfant : temps restant")
    check([1.0, 5, 5.1, 0, -3, 90000].map(KidsRules.counted) == [1, 5, 0, 0, 0, 0], "enfant : une veille ne compte pas")
    check([0, 4, 5, 6, 9, 500].map(KidsRules.wait) == [0, 0, 60, 120, 900, 900], "enfant : attente après des erreurs")
}
