"""« Où en étais-je ? » : un rappel de 30 secondes au plus, fait de courts passages déjà vus.

Les passages viennent des sous-titres et des chapitres qui existent déjà, et finissent toujours avant l'endroit
où la vidéo s'était arrêtée : rien de la suite n'est montré. Même calcul que Recall.swift et Recall.kt.
"""

AFTER = 3 * 86_400                      # proposé après trois jours d'arrêt
CLIP = 6.0                              # durée d'un passage
WINDOWS = (0.0, 0.35, 0.60, 0.80, 0.93, 1.0)   # de plus en plus serré vers l'endroit de l'arrêt


def due(last_seen, now):
    """`last_seen` : secondes depuis 1970, ou None quand la date est inconnue (rien n'est alors proposé)."""
    return bool(last_seen) and now - last_seen >= AFTER


def spoken(text):
    """Nombre de lettres dites : ni les sons ([rires], (musique)), ni les chansons."""
    count, depth = 0, 0
    if "♪" in text or "♫" in text:
        return 0
    for char in text:
        if char in "[(":
            depth += 1
        elif char in "])":
            depth = max(0, depth - 1)
        elif depth == 0 and char.isalpha():
            count += 1
    return count


def plan(stop, cues, chapters=()):
    """Passages [(début, fin)] à revoir. `cues` : (début, fin, lettres dites) triées ; `chapters` : débuts triés."""
    if stop < 120:
        return []
    clips = []
    for k in range(len(WINDOWS) - 1):
        low, high = stop * WINDOWS[k], stop * WINDOWS[k + 1]
        best, best_score = None, 0
        for i, cue in enumerate(cues):
            start = max(low, cue[0] - 0.3)
            if cue[0] < low:
                continue
            if start + CLIP > high:
                break
            score = 0
            for other in cues[i:]:
                if other[1] > start + CLIP:
                    break
                score += other[2]
            if score > 0 and any(0 <= start - at + 0.5 <= 25 for at in chapters):
                score += 20                          # le début d'une scène situe mieux l'histoire
            if score > best_score:
                best, best_score = start, score
        if best is None:                             # personne ne parle : le début d'une scène
            best = next((at + 1 for at in chapters if at > 0 and at >= low and at + 1 + CLIP <= high), None)
        if best is not None:
            clips.append((best, best + CLIP))
    return clips if len(clips) >= 2 else []
