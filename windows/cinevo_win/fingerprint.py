"""Empreinte de reconnaissance d'un morceau (mêmes réglages que Fingerprint.swift et Fingerprint.kt), en numpy.

Dans chaque tranche de 64 ms, on ne regarde que le relief local du son : chaque fréquence est comparée à ses voisines. La
couleur d'un haut-parleur ou d'un micro ne compte donc plus. Les sommets de ce relief, reliés deux par deux, forment les
empreintes : (fréquence 1, fréquence 2, écart)."""

import numpy as np

RATE = 16000
HOP = 1024
FFT = 2048
FRAME = HOP / RATE
LOW, BINS, AROUND, SMOOTH = 20, 512, 10, 16
FLOOR, MAX_GAP, SPAN = 0.25, 30, 128
COMMON, MINIMUM, FEW_SONGS, OBVIOUS = 2000, 36, 45, 70
SHIFTS = (0, 256, 512, 768)
_WINDOW = np.hanning(FFT)


def _relief(samples, start, count):
    """(niveau moins la moyenne des voisines, maximum autour) pour `count` tranches."""
    frames = np.lib.stride_tricks.sliding_window_view(samples[start:], FFT)[::HOP][:count]
    level = np.log10(np.abs(np.fft.rfft(frames * _WINDOW, axis=1)[:, LOW:LOW + BINS]) + 1e-4)
    padded = np.pad(level, ((0, 0), (SMOOTH, SMOOTH)), mode="edge")
    sums = np.cumsum(np.pad(padded, ((0, 0), (1, 0))), axis=1)
    level = (level - (sums[:, 2 * SMOOTH + 1:] - sums[:, :-(2 * SMOOTH + 1)]) / (2 * SMOOTH + 1)).astype(np.float32)
    around = np.lib.stride_tricks.sliding_window_view(
        np.pad(level, ((0, 0), (AROUND, AROUND)), constant_values=-9), 2 * AROUND + 1, axis=1).max(axis=2)
    return level, around


def prints(samples, start=0, top=3, fan=3):
    """Empreintes d'un son mono 16 kHz : (empreintes, tranches)."""
    samples = np.asarray(samples, dtype=np.float64)
    frames = min(65535, 1 + (len(samples) - start - FFT) // HOP) if len(samples) - start >= FFT else 0
    empty = np.zeros(0, dtype=np.int64)
    if frames <= 0:
        return empty, empty
    peaks = np.full((frames, top), -1, dtype=np.int64)
    # Par paquets de 1 000 tranches (une minute), qui se recouvrent d'une tranche : peu de mémoire.
    for first in range(0, frames, 1000):
        low, high = max(0, first - 1), min(frames, first + 1001)
        level, around = _relief(samples, start + low * HOP, high - low)
        near = around.copy()
        near[1:] = np.maximum(near[1:], around[:-1])
        near[:-1] = np.maximum(near[:-1], around[1:])
        found = (level > FLOOR) & (level >= near)
        for t in range(first, min(frames, first + 1000)):
            bins = np.flatnonzero(found[t - low])
            if len(bins) > top:
                bins = np.sort(bins[np.argsort(-level[t - low][bins], kind="stable")[:top]])
            peaks[t, :len(bins)] = bins
    rows = peaks.tolist()
    hashes, times = [], []
    for t, row in enumerate(rows):
        for f in row:
            if f < 0:
                break
            linked = 0
            for gap in range(1, min(MAX_GAP, frames - 1 - t) + 1):
                for g in rows[t + gap]:
                    if g < 0 or linked >= fan:
                        break
                    if -SPAN < g - f < SPAN:
                        hashes.append(f << 15 | g << 6 | gap)
                        times.append(t)
                        linked += 1
                if linked >= fan:
                    break
    return np.array(hashes, dtype=np.int64), np.array(times, dtype=np.int64)


def of_song(samples, number):
    """Morceau de la bibliothèque : empreinte << 32 | numéro << 16 | tranche, triées."""
    hashes, times = prints(samples)
    return np.sort(hashes << 32 | number << 16 | times)


def search(samples, lists, alive):
    """Cherche un extrait dans des listes triées. (numéro, force, décalage en tranches) ou None.
    Le bon morceau accumule beaucoup d'empreintes au même décalage ; le hasard, non."""
    votes = []
    for shift in SHIFTS:
        hashes, times = prints(samples, shift, 5, 12)
        for values in lists:
            if not len(values) or not len(hashes):
                continue
            begin = np.searchsorted(values, hashes << 32)
            end = np.searchsorted(values, (hashes + 1) << 32)
            size = end - begin
            # Une empreinte présente partout ne dit rien : on l'ignore, sans avantager personne.
            size[size > COMMON] = 0
            total = int(size.sum())
            if not total:
                continue
            which = np.repeat(np.arange(len(size)), size)
            at = np.arange(total) - np.repeat(np.cumsum(size) - size, size) + begin[which]
            found = np.asarray(values[at])
            offset = ((found & 0xFFFF) - times[which] + 32768) & 0xFFFF
            votes.append(((found >> 16) & 0xFFFF) << 16 | offset)
    if not votes:
        return None
    keys, counts = np.unique(np.concatenate(votes), return_counts=True)
    # L'extrait tombe entre deux tranches : on compte aussi le décalage voisin.
    score = counts.copy()
    near = np.flatnonzero((keys[1:] == keys[:-1] + 1) & (keys[1:] >> 16 == keys[:-1] >> 16)) + 1
    score[near] += counts[near - 1]
    best = {}
    for key, value in zip(keys.tolist(), score.tolist()):
        number = key >> 16
        if value > best.get(number, (0, 0))[0]:
            best[number] = (value, (key & 0xFFFF) - 32768)
    best = {n: b for n, b in best.items() if alive(n)}
    if not best:
        return None
    number = max(best, key=lambda n: best[n][0])
    top, offset = best[number]
    others = sorted(b[0] for n, b in best.items() if n != number)
    if len(others) >= 8:
        # Très au-dessus du bruit de fond, même si le titre existe en double (son et clip), ou loin devant le second.
        sure = top * 2 >= others[len(others) // 2] * 7 or top * 10 >= others[-1] * 18
    else:
        sure = top >= FEW_SONGS
    return (number, top, offset) if sure and top >= MINIMUM else None


class Confirmation:
    """Au micro, on cherche plusieurs fois de suite. Un résultat très net suffit ; sinon il en faut deux d'accord (même
    morceau, qui avance au même rythme que l'écoute)."""

    def __init__(self):
        self.last = None

    def accepts(self, number, score, position, heard):
        start, last = position - heard, self.last
        self.last = (number, start)
        return score >= OBVIOUS or (last is not None and last[0] == number and abs(last[1] - start) < 0.3)
