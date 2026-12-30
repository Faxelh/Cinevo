"""Un QR code (version 4, correction L : jusqu'à 78 octets), sans bibliothèque ni Internet."""

SIZE, DATA, CHECK = 33, 80, 20


def _tables():
    exp, log, x = [0] * 512, [0] * 256, 1
    for i in range(255):
        exp[i], log[x] = x, i
        x = x << 1 ^ (0x11D if x & 0x80 else 0)
    for i in range(255, 512):
        exp[i] = exp[i - 255]
    return exp, log


EXP, LOG = _tables()


def _check(data):
    poly = [1]
    for i in range(CHECK):                              # (x + a^0)(x + a^1)…
        poly = [(poly[j] if j < len(poly) else 0) ^ (EXP[LOG[poly[j - 1]] + i] if j else 0) for j in range(len(poly) + 1)]
    rest = list(data) + [0] * CHECK
    for i in range(len(data)):
        if rest[i]:
            factor = LOG[rest[i]]
            for j, value in enumerate(poly):
                rest[i + j] ^= EXP[LOG[value] + factor]
    return rest[-CHECK:]


def _format(mask):
    value = 0b01 << 3 | mask                            # 01 : correction L
    rest = value << 10
    for i in range(14, 9, -1):
        if rest >> i & 1:
            rest ^= 0x537 << (i - 10)
    return (value << 10 | rest) ^ 0x5412


def _penalty(grid):
    total = 0
    for lines in (grid, list(zip(*grid))):
        for line in lines:
            run = 1
            for a, b in zip(line, line[1:]):
                run = run + 1 if a == b else 1
                total += 3 if run == 5 else 1 if run > 5 else 0
            text = "".join("1" if c else "0" for c in line)
            total += 40 * (text.count("10111010000") + text.count("00001011101"))
    total += 3 * sum(grid[y][x] == grid[y][x + 1] == grid[y + 1][x] == grid[y + 1][x + 1] for y in range(SIZE - 1) for x in range(SIZE - 1))
    return total + 10 * int(abs(sum(map(sum, grid)) * 20 / SIZE ** 2 - 10))


def matrix(text):
    """33 lignes de 33 signes : « 1 » noir, « 0 » blanc. À entourer de quatre cases blanches."""
    data = text.encode("utf-8")
    if len(data) > DATA - 2:
        raise ValueError("texte trop long")
    bits = "0100" + f"{len(data):08b}" + "".join(f"{b:08b}" for b in data) + "0000"
    words = [int(bits[i:i + 8], 2) for i in range(0, len(bits), 8)]
    words += [0xEC if i % 2 == 0 else 0x11 for i in range(DATA - len(words))]
    stream = "".join(f"{w:08b}" for w in words + _check(words)) + "0" * 7
    grid = [[None] * SIZE for _ in range(SIZE)]
    for top, left in ((0, 0), (0, SIZE - 7), (SIZE - 7, 0)):
        for y in range(-1, 8):
            for x in range(-1, 8):
                if 0 <= top + y < SIZE and 0 <= left + x < SIZE:
                    ring = max(abs(y - 3), abs(x - 3))
                    grid[top + y][left + x] = ring in (0, 1, 3)
    for y in range(-2, 3):                              # repère d'alignement, centré en (26, 26)
        for x in range(-2, 3):
            grid[26 + y][26 + x] = max(abs(y), abs(x)) != 1
    for i in range(8, SIZE - 8):
        grid[6][i] = grid[i][6] = i % 2 == 0
    spots = ([(8, i) for i in (0, 1, 2, 3, 4, 5, 7, 8)] + [(i, 8) for i in (7, 5, 4, 3, 2, 1, 0)],
             [(SIZE - 1 - i, 8) for i in range(7)] + [(8, SIZE - 8 + i) for i in range(8)])
    for group in spots:
        for y, x in group:
            grid[y][x] = False
    grid[SIZE - 8][8] = True
    free, column, up = [], SIZE - 1, True
    while column > 0:
        if column == 6:
            column -= 1
        for y in (range(SIZE - 1, -1, -1) if up else range(SIZE)):
            free += [(y, x) for x in (column, column - 1) if grid[y][x] is None]
        column, up = column - 2, not up
    rules = (lambda y, x: (y + x) % 2, lambda y, x: y % 2, lambda y, x: x % 3, lambda y, x: (y + x) % 3, lambda y, x: (y // 2 + x // 3) % 2,
             lambda y, x: y * x % 2 + y * x % 3, lambda y, x: (y * x % 2 + y * x % 3) % 2, lambda y, x: ((y + x) % 2 + y * x % 3) % 2)
    best = None
    for mask, rule in enumerate(rules):
        shown = [list(row) for row in grid]
        for (y, x), bit in zip(free, stream):
            shown[y][x] = (bit == "1") != (rule(y, x) == 0)
        code = _format(mask)
        for group in spots:
            for i, (y, x) in enumerate(group):
                shown[y][x] = bool(code >> (14 - i) & 1)
        shown[SIZE - 8][8] = True
        score = _penalty(shown)
        if best is None or score < best[0]:
            best = score, shown
    return ["".join("1" if c else "0" for c in row) for row in best[1]]
