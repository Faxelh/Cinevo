"""Alerte flashs : repère les passages où l'image clignote vite (trois éclairs par seconde ou plus, sur un quart de l'image).

Seuils inspirés de la règle d'accessibilité WCAG 2.3.1 ; ce n'est pas une garantie médicale. Même calcul que
FlashFinder.swift et FlashFinder.kt (essais communs : tests/fixtures/flashes.txt)."""

CHANGE, DARK, AREA, TURNS = 0.10, 0.80, 0.25, 7
MARGIN, JOIN = 0.5, 1.0


class FlashFinder:
    """feed(instant, luminances 0-255 d'une petite grille) image après image ; spans : [(début, fin)]."""

    def __init__(self, cells):
        self.low, self.high, self.way = [1.0] * cells, [0.0] * cells, [0] * cells
        self.started = False
        self.turns = []
        self.last = 0
        self.spans = []
        self.curve = [(v / 255) ** 2.2 for v in range(256)]

    def feed(self, time, luma):
        up = down = 0
        for i, raw in enumerate(luma):
            value = self.curve[raw]
            if not self.started:
                self.low[i] = self.high[i] = value
                continue
            if self.way[i] >= 0:
                self.high[i] = max(self.high[i], value)
                if self.high[i] - value >= CHANGE and value < DARK:
                    self.way[i], self.low[i] = -1, value
                    down += 1
                    continue
            if self.way[i] <= 0:
                self.low[i] = min(self.low[i], value)
                if value - self.low[i] >= CHANGE and self.low[i] < DARK:
                    self.way[i], self.high[i] = 1, value
                    up += 1
        self.started = True
        need = len(luma) * AREA
        way = 1 if up >= need and up >= down else -1 if down >= need else 0
        if not way or way == self.last:
            return
        self.last = way
        self.turns = [t for t in self.turns if time - t <= 1.0] + [time]
        if len(self.turns) >= TURNS:
            self._add(max(0.0, self.turns[0] - MARGIN), time + MARGIN)

    def _add(self, start, end):
        if self.spans and start <= self.spans[-1][1] + JOIN:
            self.spans[-1] = (min(start, self.spans[-1][0]), max(end, self.spans[-1][1]))
        else:
            self.spans.append((start, end))


def merge(spans):
    """Passages triés, réunis s'ils se touchent presque."""
    out = []
    for start, end in sorted(spans):
        if out and start <= out[-1][1] + JOIN:
            out[-1] = (out[-1][0], max(end, out[-1][1]))
        else:
            out.append((start, end))
    return out
