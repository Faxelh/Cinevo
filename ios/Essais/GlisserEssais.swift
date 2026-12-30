func sweepTests() {
    let add = SweepRange(before: ["a", "e"], first: "b")
    check(add.selecting && add.result(["b", "c", "d"]) == ["a", "b", "c", "d", "e"], "glisser : tout est choisi sur le passage")
    check(add.result(["b"]) == ["a", "b", "e"], "glisser : ce que le doigt quitte redevient comme avant")
    let drop = SweepRange(before: ["a", "b", "c"], first: "b")
    check(!drop.selecting && drop.result(["b", "c", "d"]) == ["a"] && drop.result(["b", "a"]) == ["c"], "glisser : retire si le premier était choisi")
    let p = [0.0, 100, 145, 400, 655, 900].map { SweepRange.pull($0, top: 100, bottom: 700, zone: 90) }
    check(p == [-1, -1, -0.5, 0, 0.5, 1], "glisser : défile seul près des bords")
}
