"""Calcul d'une compression : définition, images par seconde et débit à demander, taille annoncée. Le même calcul que
CompressionPlan.swift et CompressionPlan.kt."""

from dataclasses import dataclass

# identifiant : (petit côté voulu, 0 = celui de la vidéo ; exigence ; son en kb/s, 0 = inchangé ; images par seconde au plus)
LEVELS = {"light": (480, .8, 96, 30), "balanced": (720, 1.0, 128, 60), "high": (1080, 1.35, 160, 60), "same": (0, 1.1, 0, 60)}
SIDES = (1080, 720, 540, 480, 360, 240)


@dataclass
class Source:
    """Vidéo de départ. Débits en kb/s."""
    width: int
    height: int
    fps: float
    duration: float
    bytes: float
    video: float
    audio: float
    hevc: bool = False

    @property
    def short(self):
        return min(self.width, self.height)


@dataclass
class Plan:
    width: int
    height: int
    fps: float
    video: int
    audio: int
    hevc: bool
    bytes: float
    useful: bool         # vraiment plus léger que l'original
    possible: bool = True


def need(pixels, fps, hevc):
    """Débit (kb/s) d'une image propre à cette définition."""
    return 4500 * (pixels / 2073600) ** .8 * (max(fps, 1) / 30) ** .5 * (.62 if hevc else 1)


def _even(value):
    return max(2, int(value / 2 + .5) * 2)


def _size(source, short):
    if short <= 0 or source.short <= short:
        return _even(source.width), _even(source.height)
    scale = short / source.short
    return _even(source.width * scale), _even(source.height * scale)


def _ceiling(source, width, height, fps, hevc):
    """Débit au-delà duquel on ne gagne plus rien : la vidéo de départ n'a pas plus de détails à donner."""
    ratio = (width * height / max(1, source.width * source.height)) ** .8 * (fps / max(1, source.fps)) ** .5
    codec = 1 if hevc == source.hevc else .65 if hevc else 1.5
    return source.video * ratio * codec * .9


def _plan(source, width, height, fps, video, audio, hevc, possible=True):
    video, audio = max(60, int(video)), int(audio)
    size = (video + audio) * 125 * source.duration * 1.01
    return Plan(width, height, fps, video, audio, hevc, size, possible and size < .93 * source.bytes, possible)


def level(source, name, hevc):
    short, quality, sound, most = LEVELS[name]
    width, height = _size(source, short)
    fps = min(source.fps, most)
    video = min(need(width * height, fps, hevc) * quality, _ceiling(source, width, height, fps, hevc))
    return _plan(source, width, height, fps, video, min(source.audio, sound or source.audio), hevc)


def fit(source, limit, hevc):
    """La meilleure image possible sous `limit` octets."""
    total = limit * 8 * .96 / 1000 / max(source.duration, .5)
    fps = min(source.fps, 30)
    audio = min(source.audio, 128 if total > 800 else 96 if total > 300 else 48)
    video = total - audio
    width, height = _size(source, 0)
    for short in (source.short, *(s for s in SIDES if s < source.short)):
        width, height = _size(source, short)
        if video >= .4 * need(width * height, fps, hevc):
            break
    return _plan(source, width, height, fps, min(video, _ceiling(source, width, height, fps, hevc)), audio, hevc, video >= 60)


def again(plan, limit, got):
    """Débit à redemander quand l'encodeur a dépassé la taille voulue."""
    total = plan.video + plan.audio
    return max(60, int(total * limit / max(got, 1) * .95 - plan.audio))
