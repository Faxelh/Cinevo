"""Valise de voyage : assez de vidéos pour la durée du trajet, sans dépasser la place libre.

Rien n'est téléchargé ni effacé ici : c'est une proposition, que l'utilisateur coche ou décoche."""

RESERVE = 500 * 1024 * 1024        # place toujours laissée au téléphone


def _number(value):
    return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) and value == value and value > 0 else 0.0


def left(video):
    """Ce qu'il reste à voir (secondes)."""
    length, position = _number(video.get("duration")), _number(video.get("position"))
    return max(0.0, length - position) if position < length else length


def choose(videos, seconds):
    """Vidéos déjà sur l'appareil, à emporter : [chemins]. Commencées d'abord, puis jamais vues, dans l'ordre reçu ;
    les vues seulement s'il manque du temps. Une vidéo qui dépasserait beaucoup est passée si une plus courte convient."""
    known = [v for v in videos if left(v) >= 30]
    order = ([v for v in known if not v.get("watched") and _number(v.get("position"))]
             + [v for v in known if not v.get("watched") and not _number(v.get("position"))])
    seen = [v for v in known if v.get("watched")]
    chosen, total = [], 0.0
    for group in (order, seen):
        waiting = []
        for video in group:
            if total >= seconds:
                break
            if total + left(video) <= seconds * 1.15:
                chosen.append(video["path"])
                total += left(video)
            else:
                waiting.append(video)
        if total < seconds and waiting:        # la plus courte de celles qui dépassent
            best = min(waiting, key=left)
            chosen.append(best["path"])
            total += left(best)
    return chosen, total


def fit(downloads, seconds, free):
    """Téléchargements en attente à ajouter pour couvrir `seconds`, dans la place libre : [identifiants].
    `downloads` : [{"id", "duration", "size"}] ; une taille inconnue n'est pas proposée d'office."""
    room, total, chosen = max(0.0, free - RESERVE), 0.0, []
    for item in downloads:
        size, length = _number(item.get("size")), _number(item.get("duration"))
        if total < seconds and size and length and size <= room:
            chosen.append(item["id"])
            room -= size
            total += length
    return chosen, total
