"""Retrait de filigrane : même méthode que WatermarkRepair.swift et WatermarkRepair.kt, en numpy.

Au lieu de deviner le logo image par image, on l'apprend une fois sur toute la vidéo :
1. sa forme : les pixels qui s'écartent toujours, dans le même sens, de ce que leurs voisins annoncent ;
2. sa transparence et sa couleur : on retrouve alors les vrais pixels en le soustrayant ;
3. là où il est opaque, on relie les deux bords les plus ressemblants à travers le trait, avec la texture d'à côté.
Dans chaque image, on vérifie d'abord que le logo est bien là : un logo qui change de coin est suivi à l'image près."""

import numpy as np

DIRECTIONS = ((0, -1), (0, 1), (-1, 0), (1, 0), (-1, -1), (1, 1), (-1, 1), (1, -1))
STEP = np.array([1, 1, 1, 1, 2 ** .5, 2 ** .5, 2 ** .5, 2 ** .5], dtype=np.float32)


def disc(radius):
    r = radius
    return [(y, x) for y in range(-r, r + 1) for x in range(-r, r + 1) if y * y + x * x <= r * r + 1]


def dilate(mask, radius):
    h, w = mask.shape
    out = mask.copy()
    for y, x in disc(radius):
        out[max(0, y):h + min(0, y), max(0, x):w + min(0, x)] |= mask[max(0, -y):h + min(0, -y), max(0, -x):w + min(0, -x)]
    return out


def despeckle(mask):
    """Ouverture 2 × 2 : enlève les points et les traits d'un pixel."""
    full = mask[:-1, :-1] & mask[1:, :-1] & mask[:-1, 1:] & mask[1:, 1:]
    out = np.zeros_like(mask)
    out[:-1, :-1] |= full
    out[1:, :-1] |= full
    out[:-1, 1:] |= full
    out[1:, 1:] |= full
    return out


def label(mask):
    """Groupes de pixels voisins (4 côtés) : liste de tableaux d'indices."""
    h, w = mask.shape
    left = np.zeros(h * w + 1, dtype=bool)
    left[:-1] = mask.ravel()
    groups = []
    for start in np.flatnonzero(mask.ravel()).tolist():
        if not left[start]:
            continue
        left[start] = False
        stack, group = [start], []
        while stack:
            i = stack.pop()
            group.append(i)
            x = i % w
            for j, ok in ((i + 1, x + 1 < w), (i - 1, x > 0), (i + w, i + w < h * w), (i - w, i >= w)):
                if ok and left[j]:
                    left[j] = False
                    stack.append(j)
        groups.append(np.array(group))
    return groups


def blur(image, radius):
    """Moyenne glissante carrée, bords prolongés. Dernier axe : couleurs (ou rien)."""
    out = image.astype(np.float32)
    for axis in (0, 1):
        pad = [(0, 0)] * out.ndim
        pad[axis] = (radius + 1, radius)
        sums = np.cumsum(np.pad(out, pad, mode="edge"), axis=axis, dtype=np.float64)
        n = out.shape[axis]
        size = 2 * radius + 1
        out = ((np.take(sums, np.arange(size, size + n), axis) - np.take(sums, np.arange(n), axis)) / size).astype(np.float32)
    return out


def smooth(image, scale):
    return blur(blur(image, 3 * scale), 2 * scale)


class Filler:
    """Remplit un masque fixe à partir des pixels propres, dans quatre paires de directions opposées."""

    def __init__(self, mask, scale=1):
        h, w = mask.shape
        self.scale = scale
        self.shape = (h, w)
        self.ys, self.xs = np.nonzero(mask)
        n = len(self.ys)
        self.far = np.zeros((8, n), dtype=np.int32)
        for q, (dy, dx) in enumerate(DIRECTIONS):
            alive, k = np.arange(n), 0
            while len(alive):
                k += 1
                y, x = self.ys[alive] + dy * k, self.xs[alive] + dx * k
                inside = (y >= 0) & (y < h) & (x >= 0) & (x < w)
                alive, y, x = alive[inside], y[inside], x[inside]
                clean = ~mask[y, x]
                self.far[q, alive[clean]] = k
                alive = alive[~clean]
        length = np.where(self.far > 0, self.far * STEP[:, None], 1e6)
        self.near = np.minimum(length.min(axis=0), 200) if n else np.zeros(0)
        self.samples = [[(np.clip(self.ys + dy * (self.far[q] + i), 0, h - 1), np.clip(self.xs + dx * (self.far[q] + i), 0, w - 1))
                         for i in range(3)] for q, (dy, dx) in enumerate(DIRECTIONS)]
        self.soft = np.clip((self.near - 2 * scale) / (5 * scale), 0, 1)[:, None].astype(np.float32)
        self.grain = np.clip((self.near - 4 * scale) / (5 * scale), 0, 1)[:, None].astype(np.float32)

    def values(self, image):
        """Valeurs des pixels masqués pour une image (h, w, 3)."""
        total = np.zeros((len(self.ys), 3), dtype=np.float32)
        weights = np.full(len(self.ys), 1e-9, dtype=np.float32)
        for p in range(0, 8, 2):
            sides = []
            for q in (p, p + 1):
                a, b, c = self.samples[q]
                sides.append((self.far[q] * STEP[q], (image[a] + image[b] + image[c]) / 3, self.far[q] > 0))
            (n1, one, ok1), (n2, two, ok2) = sides
            both = ok1 & ok2
            span = np.maximum(n1 + n2, 1)
            value = np.where(both[:, None], (one * n2[:, None] + two * n1[:, None]) / span[:, None], np.where(ok1[:, None], one, two))
            length = np.where(both, span, 3 * np.where(ok1, n1, n2) + 1)
            apart = np.abs(one - two).mean(axis=1) / 10
            weight = np.where(ok1 | ok2, 1 / length ** 2, 0) / (1 + apart ** 2 * both)
            total += value * weight[:, None]
            weights += weight
        return total / weights[:, None]

    def fill(self, image):
        """Copie de l'image (float) avec les pixels masqués remplis ; loin des bords, les stries sont lissées."""
        out = image.astype(np.float32).copy()
        if len(self.ys):
            out[self.ys, self.xs] = self.values(out)
            if self.soft.any():
                calm = smooth(out, self.scale)[self.ys, self.xs]
                out[self.ys, self.xs] += (calm - out[self.ys, self.xs]) * self.soft
        return out


def _gaps(images, mask, scale):
    """Pixels masqués de chaque image : valeur lue et valeur annoncée par les voisins."""
    filler = Filler(mask, scale)
    read = np.stack([i[filler.ys, filler.xs] for i in images])
    told = np.stack([filler.fill(i)[filler.ys, filler.xs] for i in images])
    return filler, read, told


def find_mask(images, beside, box, scale=1):
    """Forme du logo dans la zone `box`. `beside` : la même surface juste à côté, sans logo, qui sert d'étalon."""
    h, w = images[0].shape[:2]
    zone = np.zeros((h, w), dtype=bool)
    zone[box[1]:box[3], box[0]:box[2]] = True
    radius = int(max(4, min(30 * scale, (box[3] - box[1]) * .35)))
    here, there = np.mean(images, axis=0), np.mean(beside, axis=0)
    relief = np.abs(here - blur(here, radius)).max(axis=2)
    usual = np.abs(there - blur(there, radius)).max(axis=2)
    limit = max(7, np.quantile(usual, .97))
    move, rest = np.std(images, axis=0).mean(axis=2), np.quantile(np.std(beside, axis=0).mean(axis=2), .1)
    mask = despeckle(((relief > limit) | ((move < .45 * rest) & (rest > 6))) & zone)
    if mask.sum() < 12:
        return mask
    room = dilate(zone, 6 * scale)
    for _ in range(4):
        wide = dilate(mask, 4 * scale) & room
        filler, read, told = _gaps(images, wide, scale)
        gap = np.abs((read - told).mean(axis=0)).max(axis=1)
        _, read0, told0 = _gaps(beside, wide, scale)
        limit = float(np.clip(np.quantile(np.abs((read0 - told0).mean(axis=0)).max(axis=1), .97) * 1.15, 5, 45))
        found = np.zeros((h, w), dtype=bool)
        found[filler.ys, filler.xs] = gap > limit
        found = despeckle(found)
        # Les miettes loin du logo ne comptent pas.
        sizes = [(g[found.ravel()[g]]) for g in label(dilate(found, 2 * scale))]
        least = max(10, .01 * found.sum())
        kept = np.zeros(h * w, dtype=bool)
        for group in sizes:
            if len(group) >= least:
                kept[group] = True
        kept = kept.reshape(h, w)
        same = (kept ^ mask).sum() < .01 * max(mask.sum(), 1)
        mask = kept
        if same or not mask.any():
            break
    return mask


def _shade(images, beside, core, scale):
    """Masque élargi à l'ombre et au halo de compression autour du logo."""
    base = dilate(core, 2 * scale)
    wide = dilate(core, 9 * scale)
    edge = wide & ~core

    def bias(set_):
        filler, read, told = _gaps(set_, wide, scale)
        level = np.zeros(core.shape, dtype=np.float32)
        level[filler.ys, filler.xs] = (read - told).mean(axis=(0, 2))
        weight = edge.astype(np.float32)
        return np.abs(blur(level * weight, 2 * scale) / np.maximum(blur(weight, 2 * scale), 1e-3)) * weight
    shadow, usual = bias(images), bias(beside)
    limit = max(1.0, float(np.quantile(usual[edge], .9))) if edge.any() else 1.0
    return ((shadow > limit) & dilate(core, 7 * scale)) | base


class Repair:
    """Filigrane appris : forme, transparence, couleur. `apply` l'enlève d'une image (l'extrait et son voisin)."""

    def __init__(self, images, beside, box, scale=1):
        images = [i.astype(np.float32) for i in images]
        beside = [i.astype(np.float32) for i in beside]
        self.scale = scale
        core = find_mask(images, beside, box, scale)
        self.found = bool(core.sum() >= 12)
        self.mask = _shade(images, beside, core, scale) if self.found else core
        self.filler, read, told = _gaps(images, self.mask, scale)
        f, n = self.filler, len(images)
        if not self.found:
            return
        _, read0, told0 = _gaps(beside, self.mask, scale)
        wrong = np.maximum(((read0 - told0) ** 2).mean(axis=(0, 2)), 4)
        # Erreur attendue du remplissage, selon la distance au bord.
        error = np.full(len(f.ys), 25., dtype=np.float32)
        step = np.minimum((f.near / (2 * scale)).astype(int), 20)
        for k in np.unique(step):
            error[step == k] = np.median(wrong[step == k]) * 1.3
        inside = core[f.ys, f.xs]
        mr, mt = read.mean(axis=0), told.mean(axis=0)
        dr, dt = read - mr, told - mt
        power = (dt ** 2).sum(axis=(0, 2))
        slope = np.clip((dr * dt).sum(axis=(0, 2)) / (power + 1), 0, 1.1)
        colors = [np.full(3, 255.), np.quantile(mr[inside], .9, axis=0)]
        good = inside & (slope < .8) & (power / n / 3 > 60)
        if good.sum() > 30:
            colors.insert(0, np.clip(np.median((mr - slope[:, None] * mt)[good] / (1 - slope[good])[:, None], axis=0), 0, 255))
        best = None
        for color in colors:            # la bonne couleur est celle qui explique le mieux chaque image
            a, left, size = self._fit(read, told, color)
            score = float(np.median(left[inside]))
            if best is None or score < best[0] * .92:
                best = (score, np.asarray(color, dtype=np.float32), a, left, size)
        _, color, a, left, size = best
        # Ombre : plus sombre que le fond alors que le logo est clair. Sa couleur est le noir.
        dark = ((read - told).mean(axis=(0, 2)) < -.3) & (color.mean() > 90) & ~inside
        if dark.any():
            a0, left0, size0 = self._fit(read[:, dark], told[:, dark], np.zeros(3))
            ok = (a0 > .5) & (left0 <= left[dark] * 1.1 + 1)
            at = np.flatnonzero(dark)[ok]
            a[at], left[at], size[at] = a0[ok], left0[ok], size0[ok]
        a = np.clip(a, 0, 1)
        safe = np.maximum(a, .05)
        doubt = left / (size * n + 1) + (.08 * (1 - a)) ** 2
        noise = (20 + doubt * size + np.maximum(0, left - a ** 2 * error)) / safe ** 2
        use = np.where(a > .3, (1 / noise) / (1 / noise + 1 / error), 0)
        use[use < .15] = 0
        self.use = use[:, None].astype(np.float32)
        # Décalage calé sur la moyenne du remplissage : aucune trace constante ne peut rester.
        self.offset = (mr - safe[:, None] * mt).astype(np.float32)
        self.clear = safe[:, None].astype(np.float32)
        # Modèle « logo présent » de chaque pixel, pour savoir image par image s'il est là.
        self.inside = inside
        self.gain = a[inside][:, None].astype(np.float32)
        self.shift = (mr - a[:, None] * mt)[inside].astype(np.float32)

    @classmethod
    def solid(cls, width, height, box, scale=1):
        """Rien de fixe dans la zone tracée à la main : on la remplit entièrement, dans toutes les images."""
        self = cls.__new__(cls)
        self.scale, self.found = scale, True
        self.mask = np.zeros((height, width), dtype=bool)
        self.mask[box[1]:box[3], box[0]:box[2]] = True
        self.filler = Filler(self.mask, scale)
        self.use = None
        return self

    @staticmethod
    def _fit(read, told, color):
        """Transparence de chaque pixel si le logo est de cette couleur : (a, écart restant, puissance)."""
        x, y = told - color, read - color
        a = (x * y).sum(axis=(0, 2)) / ((x * x).sum(axis=(0, 2)) + 50)
        left = ((y - a[None, :, None] * x) ** 2).mean(axis=(0, 2))
        return a.astype(np.float32), left.astype(np.float32), (x * x).mean(axis=(0, 2)).astype(np.float32)

    def apply(self, image, beside=None):
        """Extrait réparé (uint8), ou l'extrait inchangé si le logo n'est pas dans cette image."""
        if not self.found:
            return image
        f = self.filler
        source = image.astype(np.float32)
        read = source[f.ys, f.xs]
        told = f.fill(source)[f.ys, f.xs]
        r, t = (read[self.inside], told[self.inside]) if self.use is not None else (0, 0)
        if self.use is not None and np.abs(r - self.gain * t - self.shift).mean() >= np.abs(r - t).mean():
            return image
        value = told
        if beside is not None and self.filler.grain.any():
            other = beside.astype(np.float32)
            # Le grain d'à côté, sans ses contours : un bord net du voisin n'a rien à faire ici.
            value = value + np.clip((other - smooth(other, self.scale))[f.ys, f.xs], -14, 14) * f.grain
        if self.use is not None:
            true = np.clip((read - self.offset) / self.clear, 0, 255)
            value = value + (true - value) * self.use
        out = image.copy()
        out[f.ys, f.xs] = np.clip(value + .5, 0, 255).astype(np.uint8)
        return out


# -- trouver le logo tout seul ----------------------------------------------------------------------------------------

LEAST = 14.0         # force minimale d'un candidat


def _share(a, b):
    """(surface commune / réunion, surface commune / plus petite)."""
    x = max(0, min(a[2], b[2]) - max(a[0], b[0])) * max(0, min(a[3], b[3]) - max(a[1], b[1]))
    one, two = (a[2] - a[0]) * (a[3] - a[1]), (b[2] - b[0]) * (b[3] - b[1])
    return x / (one + two - x + 1e-6), x / max(1, min(one, two))


def _boxes(mask, force, unit, count=6):
    """Rectangles des groupes de pixels (lettres reliées entre elles), les plus nets d'abord."""
    h, w = mask.shape
    ry, rx = max(1, round(unit * .6)), round(unit * 1.3)
    wide = blur(mask.astype(np.float32), 0)
    sums = np.cumsum(np.pad(wide, ((ry + 1, ry), (0, 0))), axis=0)
    wide = sums[2 * ry + 1:] - sums[:-(2 * ry + 1)]
    sums = np.cumsum(np.pad(wide, ((0, 0), (rx + 1, rx))), axis=1)
    wide = (sums[:, 2 * rx + 1:] - sums[:, :-(2 * rx + 1)]) > .5
    out = []
    for group in label(wide):
        group = group[mask.ravel()[group]]
        if len(group) < unit * 2:
            continue
        ys, xs = group // w, group % w
        box = (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)
        bw, bh = box[2] - box[0], box[3] - box[1]
        if bw > .65 * w or bh > .3 * h or bw < unit or bh < unit * .6:
            continue
        out.append((float(force.ravel()[group].sum()), box))
    return [box for _, box in sorted(out, key=lambda q: -q[0])[:count]]


def _steady(flags):
    """Médiane sur 5 images : un avis isolé ne compte pas."""
    padded = np.pad(flags.astype(int), 2, mode="edge")
    return sum(padded[i:len(padded) - 4 + i] for i in range(5)) >= 3


def detect(gray, fps):
    """Filigranes d'une suite d'images grises réduites (t, h, w). Rend une liste de dict : `box` (proportions), `on` (présence
    dans chaque image), `sure`. Un vrai logo garde le même relief pendant que ce qui l'entoure change."""
    count, h, w = gray.shape
    if count < 5:
        return []
    unit = min(w, h) / 40
    small = gray.astype(np.int16)
    gx, gy = np.zeros_like(small), np.zeros_like(small)
    gx[:, :, 1:-1] = small[:, :, 2:] - small[:, :, :-2]
    gy[:, 1:-1] = small[:, 2:] - small[:, :-2]
    length = min(count, max(6, int(3 * fps)))
    starts = list(range(0, max(1, count - length + 1), max(1, length // 2)))
    spans = [(s, s + length) for s in starts] + ([(0, count)] if count > length else [])
    candidates = []
    for a, b in spans:          # le même relief, dans le même sens, pendant toute la tranche
        size = np.hypot(gx[a:b].mean(axis=0), gy[a:b].mean(axis=0))
        same = size / (np.hypot(gx[a:b].astype(np.float32), gy[a:b].astype(np.float32)).mean(axis=0) + 2)
        for limit in (9, 18):
            candidates += [(box, a) for box in _boxes((size > limit) & (same > .8), size, unit)]
    means, moves = [gray[s:s + length].mean(axis=0) for s in starts], [gray[s:s + length].std(axis=0) for s in starts]
    for k in range(len(starts) - 2):    # une petite zone apparaît ou disparaît d'un coup
        jump = np.abs(means[k + 2] - means[k])
        mask = (jump > 12) & (np.maximum(moves[k], moves[k + 2]) < .6 * jump)
        if mask.mean() < .06:
            for box in _boxes(mask, jump, unit):
                candidates += [(box, starts[k]), (box, starts[k + 2])]
    seen, zones = [], []
    for box, start in candidates:
        if any(_share(box, other)[0] > .6 and start == s for other, s in seen):
            continue
        seen.append((box, start))
        pad = round(unit * .6)
        x0, y0, x1, y1 = max(0, box[0] - pad), max(0, box[1] - pad), min(w, box[2] + pad), min(h, box[3] + pad)
        zone = _measure(gray, gx, gy, (x0, y0, x1, y1), start, min(count, start + length), unit, fps)
        if zone:
            zones.append(zone)
    zones.sort(key=lambda z: -z["score"])
    alone = []
    for zone in zones:
        if all(_share(zone["px"], k["px"])[0] < .12 and _share(zone["px"], k["px"])[1] < .6 for k in alone):
            alone.append(zone)
    zones = _join(alone[:14], unit, w, h)
    if not zones:
        return []
    # Un logo présent du début à la fin l'emporte sur un détail du décor.
    zones.sort(key=lambda z: -z["score"] * (1.5 if z["on"].mean() >= .85 else 1))
    best = zones[0]
    best["sure"] = bool((best["on"].mean() >= .85 and best["score"] >= 2 * LEAST) or best["score"] >= 60)
    if not best["sure"] and best["score"] < 2.5 * LEAST:
        return []
    kept = [best]
    for zone in zones[1:]:
        agree, both = (zone["on"] == best["on"]).mean(), (zone["on"] & best["on"]).mean()
        if best["sure"] and zone["score"] >= .55 * best["score"] and (zone["on"].mean() >= .85 or agree > .92 or both < .06) and len(kept) < 6:
            zone["sure"] = True
            kept.append(zone)
    for zone in kept:
        x0, y0, x1, y1 = zone["px"]
        # Un peu de marge : les bords des lettres se perdent dans l'image réduite.
        px, py = unit * 1.2, unit * .6
        zone["box"] = (max(0, x0 - px) / w, max(0, y0 - py) / h, min(w, x1 + px) / w, min(h, y1 + py) / h)
    return kept


def presence(gray, box, fps):
    """Dans quelles images le contenu fixe d'une zone tracée à la main est là. Toutes, si rien de net."""
    gray = gray.astype(np.float32)
    count, h, w = gray.shape
    x0, y0, x1, y1 = int(box[0] * w), int(box[1] * h), int(np.ceil(box[2] * w)), int(np.ceil(box[3] * h))
    part = gray[:, max(0, y0 - 1):y1 + 1, max(0, x0 - 1):x1 + 1]
    if min(part.shape) < 4:
        return np.ones(count, dtype=bool)
    gx, gy = part[:, 1:-1, 2:] - part[:, 1:-1, :-2], part[:, 2:, 1:-1] - part[:, :-2, 1:-1]
    length = min(count, max(4, int(2 * fps)))
    best, on = 0, np.ones(count, dtype=bool)
    for start in range(0, max(1, count - length + 1), max(1, length // 2)):
        a, b = gx[start:start + length].mean(axis=0), gy[start:start + length].mean(axis=0)
        power = (a ** 2 + b ** 2).sum()
        gain = (gx * a + gy * b).sum(axis=(1, 2)) / (power + 1e-3)
        found = _steady(gain > .55)
        force = float(np.sqrt(power / a.size)) * found.mean() ** .5
        if force > best and found.sum() >= 4:
            best, on = force, found
    return on if best > 2 else np.ones(count, dtype=bool)


def _measure(gray, gx, gy, px, start, end, unit, fps):
    """Dans quelles images le candidat est là, et s'il se comporte comme un logo. None sinon."""
    count, h, w = gray.shape
    x0, y0, x1, y1 = px
    a, b = gx[:, y0:y1, x0:x1].astype(np.float32), gy[:, y0:y1, x0:x1].astype(np.float32)
    ta, tb = a[start:end].mean(axis=0), b[start:end].mean(axis=0)
    energy = (a ** 2 + b ** 2).sum(axis=(1, 2))
    for _ in range(2):
        dot, power = (a * ta + b * tb).sum(axis=(1, 2)), (ta ** 2 + tb ** 2).sum()
        gain = dot / (power + 1e-3)
        on = _steady((gain > .55) & (dot / (np.sqrt(energy * power) + 1e-3) > .3))
        if on.sum() < 4:
            return None
        ta, tb = a[on].mean(axis=0), b[on].mean(axis=0)
    if on.sum() < max(5, .08 * count):
        return None
    ring = round(unit * 2)
    ry0, ry1, rx0, rx1 = max(0, y0 - ring), min(h, y1 + ring), max(0, x0 - ring), min(w, x1 + ring)
    around = np.ones((ry1 - ry0, rx1 - rx0), dtype=bool)
    around[y0 - ry0:y1 - ry0, x0 - rx0:x1 - rx0] = False
    if not around.any():
        return None
    change = float(np.median(gray[on][:, ry0:ry1, rx0:rx1].std(axis=0)[around]))
    size = np.hypot(ta, tb)
    strong = size > np.quantile(size, .85)
    same = float((size / (np.hypot(a[on], b[on]).mean(axis=0) + 1))[strong].mean())
    if same < .72:
        return None
    proof = min(1, max(0, (change - 5) / 12))
    edges = np.flatnonzero(on[1:] != on[:-1])
    if (~on).sum() >= 5 and len(edges):
        # Il apparaît ou disparaît alors que le reste de l'image ne change pas.
        jump = np.mean([np.abs(gray[min(count - 1, i + 2)].astype(np.float32) - gray[max(0, i - 1)]).mean() for i in edges])
        if jump < 14 and np.quantile(gain[on], .3) > .75:
            proof = max(proof, .9 * float(np.clip(1 - np.median(gain[~on]) / .4, 0, 1)))
    share = float(on.mean())
    score = float(size[strong].mean()) * same ** 2 * proof * min(1, on.sum() / (2 * fps)) ** .5 * (.6 + .4 * share)
    return dict(px=px, on=on, score=score) if score >= LEAST else None


def _join(zones, unit, w, h):
    """Le logo et le pseudo juste dessous, au même rythme, ne font qu'une zone."""
    again = True
    while again:
        again = False
        for i in range(len(zones)):
            for j in range(i + 1, len(zones)):
                a, b = zones[i]["px"], zones[j]["px"]
                apart = max(max(a[0], b[0]) - min(a[2], b[2]), max(a[1], b[1]) - min(a[3], b[3]))
                box = (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
                if apart < unit * 1.5 and (zones[i]["on"] == zones[j]["on"]).mean() > .92 \
                        and box[2] - box[0] <= .65 * w and box[3] - box[1] <= .3 * h:
                    zones[i] = dict(px=box, on=zones[i]["on"], score=max(zones[i]["score"], zones[j]["score"]) * 1.1)
                    zones.pop(j)
                    again = True
                    break
            if again:
                break
    zones.sort(key=lambda z: -z["score"])
    return zones
