"""Minutage confortable des sous-titres d'un fichier. Même calcul que SubtitlePacing.swift et SubtitlePacing.kt.

Une réplique n'apparaît jamais avant ni après sa voix : seuls sa fin, son texte et ses lignes changent."""

import re

LINE = 42                  # caractères par ligne, norme télévision
SPEED = 17.0               # caractères par seconde
GAP = 0.04
ATTACHED = {"le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "mon", "ma", "mes", "ton", "ta",
            "tes", "son", "sa", "ses", "ce", "cet", "cette", "the", "a", "an", "of", "to", "and", "el", "los", "las", "y", "der", "die", "das", "und"}
_DASH = re.compile(r"^\s*[-–—‐]\s*\S")


def typography(text, french):
    out = re.sub(r" +([,.])", r"\1", text)
    out = re.sub(r" +", " ", out).replace("'", "’")
    if french:
        out = re.sub(r"\s*([;:?!]+)", "\u202f\\1", out)
        out = re.sub(r"(\d)\u202f:(\d)", r"\1:\2", out)      # « 20:45 » reste une heure
    return out.strip()


def _best_cut(words, limit):
    """Où couper : au plus près du milieu, de préférence après une ponctuation, jamais après un article."""
    best, score = 0, None
    for cut in range(1, len(words)):
        left, right = " ".join(words[:cut]), " ".join(words[cut:])
        if limit and (len(left) > limit or len(right) > limit):
            continue
        value = abs(len(left) - len(right))
        if left[-1] in ".!?…":
            value -= 16
        elif left[-1] in ",;:":
            value -= 12
        if words[cut - 1].lower() in ATTACHED:
            value += 20
        if score is None or value < score:
            best, score = cut, value
    return best


def wrap(text):
    if len(text) <= LINE:
        return text
    words = text.split(" ")
    if len(words) < 2:
        return text
    cut = _best_cut(words, LINE) or _best_cut(words, 0)
    return " ".join(words[:cut]) + "\n" + " ".join(words[cut:])


def _split(start, end, text):
    """Une réplique qui ne tient pas sur deux lignes devient plusieurs répliques, minutées selon leur longueur."""
    words = text.split(" ")
    if len(text) <= LINE or _best_cut(words, LINE) or end - start < 2.4 or len(words) < 4:
        return [(start, end, text)]
    cut = _best_cut(words, 0)
    left, right = " ".join(words[:cut]), " ".join(words[cut:])
    middle = start + (end - start) * len(left) / (len(left) + len(right))
    middle = min(max(middle, start + 1.0), end - 1.0)
    return _split(start, middle - GAP, left) + _split(middle, end, right)


def comfort(cues, french=True):
    """[(début, fin, texte)] → la même liste, plus agréable à lire."""
    parts = []
    for start, end, text in sorted(cues, key=lambda cue: cue[0]):
        lines = [line.strip() for line in text.split("\n") if line.strip()]
        if not lines:
            continue
        end = max(end, start + 0.2)
        if sum(1 for line in lines if _DASH.match(line)) >= 2:       # deux personnes : chacune garde sa ligne
            clean = "\n".join(typography(line, french) for line in lines)
            pieces = [(start, end, clean)]
        else:
            pieces = _split(start, end, typography(" ".join(lines), french))
        for piece in pieces:
            # Certains fichiers répètent la même réplique en morceaux : elle clignotait.
            if parts and parts[-1][2] == piece[2] and -0.05 <= piece[0] - parts[-1][1] <= 0.5:
                parts[-1] = (parts[-1][0], max(parts[-1][1], piece[1]), piece[2])
            else:
                parts.append(piece)
    parts.sort(key=lambda part: part[0])        # deux voix en même temps, l'une coupée en deux
    out = []
    for index, (start, end, text) in enumerate(parts):
        wanted = max(end, start + min(7.0, max(1.2, 0.5 + len(text) / SPEED)))
        following = next((p[0] for p in parts[index + 1:index + 6] if p[0] > start + 0.05), None)
        if following is not None:
            if end > following + 0.25:
                wanted = end                                        # deux voix en même temps : on garde les deux
            elif following - wanted < 0.25:
                wanted = following - GAP                            # pas de clignotement entre deux répliques
        out.append((round(start, 3), round(max(wanted, start + 0.1), 3), text if "\n" in text else wrap(text)))
    return out


def spoken(text, start, end, at):
    """(début, fin) dans `text` du mot dit à cet instant, estimé d'après la longueur des mots ; None après la voix."""
    words = [match.span() for match in re.finditer(r"[^ \n]+", text)]
    if not words or at < start:
        return None
    weights = [b - a + 1 + (7 if text[b - 1] in ".!?…" else 4 if text[b - 1] in ",;:" else 0) for a, b in words]
    speech = min(end - start, 0.3 + len(text) / 13)
    left = (at - start) / max(0.1, speech) * sum(weights)
    for span, weight in zip(words, weights):
        left -= weight
        if left < 0:
            return span
    return None
