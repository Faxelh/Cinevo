"""Empreinte sonore (comme sur iPhone et Android), en numpy : « Passer l'intro », « Passer le
récapitulatif » et synchronisation automatique des sous-titres."""

import numpy as np

from . import ffmpeg

RATE = 16000
FFT = 2048
HOP = 1024
LOW = 20
BANDS = [20, 60, 110, 180, 280, 400, 520]
FRAME = HOP / RATE


def _peaks(samples):
    if len(samples) < FFT:
        return []
    count = 1 + (len(samples) - FFT) // HOP
    window = np.hanning(FFT).astype(np.float32)
    peaks = []
    for start in range(0, count, 512):           # par paquets : peu de mémoire
        idx = np.arange(start, min(count, start + 512))
        frames = np.stack([samples[i * HOP:i * HOP + FFT] for i in idx]) * window
        spectrum = np.abs(np.fft.rfft(frames, axis=1)) ** 2
        for row, t in zip(spectrum, idx):
            found, levels = [], []
            for b in range(len(BANDS) - 1):
                part = row[BANDS[b]:BANDS[b + 1]]
                k = int(np.argmax(part))
                found.append(BANDS[b] + k)
                levels.append(np.log10(part[k] + 1e-10))
            average = sum(levels) / len(levels)
            for f, level in zip(found, levels):
                if level > average and level > -4:
                    peaks.append((int(t), f))
    return peaks


def hashes(samples):
    peaks = _peaks(samples)
    out = []
    for i, (t, f) in enumerate(peaks):
        paired, j = 0, i + 1
        while j < len(peaks) and paired < 3:
            t2, f2 = peaks[j]
            gap = t2 - t
            if gap > 40:
                break
            if gap >= 1 and abs(f2 - f) < 160:
                out.append((((f - LOW) & 511) << 15 | ((f2 - LOW) & 511) << 6 | (gap & 63), t))
                paired += 1
            j += 1
    return out


def common_intro(first, second, lookahead=480):
    """Générique commun à deux épisodes : (début, fin) en secondes dans le premier, ou None."""
    a = ffmpeg.samples(first, 0, lookahead)
    b = ffmpeg.samples(second, 0, lookahead)
    if len(a) < RATE * 30 or len(b) < RATE * 30:
        return None
    ha, hb = hashes(a), hashes(b)
    table = {}
    for h, t in hb:
        table.setdefault(h, []).append(t)
    votes, pairs = {}, []
    for h, t in ha:
        lst = table.get(h)
        if not lst or len(lst) > 40:
            continue
        for t2 in lst:
            offset = t - t2
            votes[offset] = votes.get(offset, 0) + 1
            pairs.append((t, offset))
    gap = int(4 / FRAME)
    best = None
    for offset, _ in sorted(votes.items(), key=lambda kv: -kv[1])[:3]:
        times = sorted(t for t, o in pairs if abs(o - offset) <= 1)
        if not times:
            continue
        start = last = times[0]
        count = 1
        segments = []
        for t in times[1:]:
            if t - last > gap:
                segments.append((start, last, count))
                start, count = t, 0
            last = t
            count += 1
        segments.append((start, last, count))
        for s, e, c in segments:
            duration = (e - s) * FRAME
            if 10 <= duration <= 200 and c / max(duration, 1) >= 5 and c > (best[2] if best else 0):
                best = (s, e, c)
    if not best or best[2] < 60:
        return None
    start = best[0] * FRAME
    if start > 300:
        return None
    return (0.0 if start < 2 else start, best[1] * FRAME + 0.5)


def is_recap(episode, intro_start, previous):
    """Le passage avant l'intro reprend-il des extraits de l'épisode précédent ?"""
    if intro_start < 15:
        return False
    query = hashes(ffmpeg.samples(episode, 0, intro_start))
    if len(query) < 30:
        return None
    wanted = {h for h, _ in query}
    duration = ffmpeg.probe(previous).get("duration") or 0
    table, start = {}, 0.0
    while start < duration:
        part = ffmpeg.samples(previous, start, 120)
        if not len(part):
            break
        shift = int(start / FRAME)
        for h, t in hashes(part):
            if h in wanted:
                table.setdefault(h, []).append(t + shift)
        start += 120
    by_offset = {}
    for h, t in query:
        lst = table.get(h)
        if not lst or len(lst) > 40:
            continue
        for other in lst:
            by_offset.setdefault((other - t) // 2, []).append(t)
    covered = np.zeros(int(intro_start / FRAME) + 1, dtype=bool)
    gap = int(2 / FRAME)
    for times in by_offset.values():
        if len(times) < 60:
            continue
        times.sort()
        first = last = times[0]
        count = 1
        segments = []
        for t in times[1:]:
            if t - last > gap:
                segments.append((first, last, count))
                first, count = t, 0
            last = t
            count += 1
        segments.append((first, last, count))
        for s, e, c in segments:
            if c >= 60 and c / max(1, (e - s) * FRAME) >= 15:
                covered[s:e + 1] = True
    return covered.mean() >= 0.2


def subtitle_offset(video, cues):
    """Décalage (s) qui cale les sous-titres sur la voix, ou None si rien de fiable."""
    if len(cues) < 8:
        return None
    rate = 8000
    audio = ffmpeg.samples(video, 0, 1800, rate)
    if len(audio) < rate * 60:
        return None
    diff = np.diff(audio, prepend=0)
    step = rate // 10
    n = len(diff) // step
    env = (diff[:n * step].reshape(n, step) ** 2).mean(axis=1)
    logs = np.log(env + 1e-9)
    prefix = np.concatenate([[0], np.cumsum(logs)])
    half = 150
    idx = np.arange(n)
    lo, hi = np.maximum(0, idx - half), np.minimum(n, idx + half)
    voice = logs > (prefix[hi] - prefix[lo]) / (hi - lo) + 0.35
    cue = np.zeros(n, dtype=bool)
    for start, end, _text in cues:
        a, b = int(start * 10), int(end * 10)
        if a < n:
            cue[a:min(b, n)] = True
    positions = np.nonzero(cue)[0]
    if len(positions) < 100:
        return None
    score = np.where(voice, 1.0, -0.6)
    scores = []
    for k in range(-200, 201):
        j = positions + k
        ok = (j >= 0) & (j < n)
        scores.append(score[j[ok]].sum() / len(positions))
    scores = np.array(scores)
    best = int(np.argmax(scores))
    spread = scores.std() or 1e-6
    if (scores[best] - scores.mean()) / spread < 2.5:
        return None
    return (best - 200) / 10
