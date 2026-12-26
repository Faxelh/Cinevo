"""Compresse une ou plusieurs vidéos à la suite, sans jamais garder une copie plus lourde que l'original."""

import os
import threading

from PySide6.QtCore import QObject, Signal

from . import ffmpeg, squeeze
from .i18n import L


def source(path, info=None):
    """Ce que contient une vidéo, pour le calcul."""
    info = info or ffmpeg.probe(path)
    try:
        size = os.path.getsize(path)
    except OSError:
        size = 0
    duration = info.get("duration") or 0
    sound = (info.get("sound") or 128) if info.get("audio") else 0
    total = size * 8 / 1000 / max(duration, .1)
    sound = min(sound, total * .5)
    return squeeze.Source(info.get("width") or 0, info.get("height") or 0, info.get("fps") or 30, duration, size, max(60, total - sound), sound,
                          info.get("codec") == "hevc")


def plan(item, choice, hevc):
    """`choice` : ("level", nom) ou ("limit", octets)."""
    return squeeze.level(item, choice[1], hevc) if choice[0] == "level" else squeeze.fit(item, choice[1], hevc)


class SqueezeJob(QObject):
    """Travail suivi, annulable. `results` : [(original, copie ou None, raison)]."""
    progress = Signal(float)
    finished = Signal(bool, str)

    def __init__(self, paths, choice, hevc, gpu):
        super().__init__()
        self.paths, self.choice, self.hevc, self.gpu = paths, choice, hevc, gpu
        self.cancelled = False
        self.current, self.results, self.job = 0, [], None

    def start(self):
        threading.Thread(target=self._run, name="outil", daemon=True).start()

    def cancel(self):
        self.cancelled = True
        if self.job:
            self.job.cancel()

    def _run(self):
        for k, path in enumerate(self.paths):
            if self.cancelled:
                break
            self.current = k
            try:
                output, reason = self._one(path)
            except Exception as error:  # noqa: BLE001
                output, reason = None, str(error)
            self.results.append((path, output, reason))
        made = [r[1] for r in self.results if r[1]]
        self.finished.emit(bool(made) and not self.cancelled, "Annulé" if self.cancelled else made[0] if made else (self.results[-1][2] if self.results else ""))

    def _one(self, path):
        item = source(path)
        if item.width <= 0:
            return None, L("Cette vidéo ne peut pas être lue.")
        aim = plan(item, self.choice, self.hevc)
        if not aim.possible:
            return None, L("Trop longue pour cette taille.")
        if not aim.useful:
            return None, L("Déjà aussi légère que possible : l'original est gardé.")
        output = ffmpeg.unique(os.path.splitext(path)[0] + " (compressée).mp4")
        gpu, limit = self.gpu, self.choice[1] if self.choice[0] == "limit" else None
        for _attempt in range(4):
            ok, detail = self._encode(path, output, item, aim, gpu, limit is not None)
            if self.cancelled:
                return None, "Annulé"
            if not ok:
                if gpu:                       # la carte graphique refuse cette vidéo : on recommence sur le processeur
                    gpu = None
                    continue
                return None, L("Échec : {error}", error=detail[:300])
            size = os.path.getsize(output)
            # L'encodeur vise un débit moyen : s'il dépasse la taille voulue, on recommence un peu plus bas.
            if limit and size > limit:
                aim.video = squeeze.again(aim, limit, size)
                continue
            if size <= item.bytes * .97:
                return output, None
            break
        if os.path.exists(output):
            os.remove(output)
        return None, L("Déjà aussi légère que possible : l'original est gardé.")

    def _encode(self, path, output, item, aim, gpu, steady):
        filters = []
        if aim.fps < item.fps - .5:
            filters.append(f"fps={aim.fps:g}")
        if (aim.width, aim.height) != (item.width, item.height):
            filters.append(f"scale={aim.width}:{aim.height}:flags=lanczos")
        # Opus et Vorbis entrent dans un MP4, mais beaucoup de téléphones et de télés ne les lisent pas : ils sont refaits.
        common = ffmpeg.probe(path).get("soundcodec") in ("aac", "mp3", "ac3", "eac3", "alac", None)
        sound = ["-c:a", "aac", "-b:a", f"{max(48, aim.audio)}k"] if item.audio > aim.audio * 1.15 or not common else ["-c:a", "copy"]
        args = ["-i", path, "-map", "0:v:0", "-map", "0:a?", *(["-vf", ",".join(filters)] if filters else []),
                *ffmpeg.rate_codec(aim.video, aim.hevc, gpu, steady), *sound, "-movflags", "+faststart"]
        self.job = ffmpeg.Job(args, item.duration, output)
        if self.cancelled:
            return False, "Annulé"
        done, count = self.current, len(self.paths)
        self.job.progress.connect(lambda value: self.progress.emit(min(.995, (done + value) / count)))
        ok, detail = self.job.work()
        if not ok and "-c:a" in args and "copy" in sound and not self.cancelled:
            # Certains sons (Opus, AC-3…) ne se recopient pas dans un MP4 : on les refait en AAC.
            at = args.index("-c:a")
            self.job = ffmpeg.Job([*args[:at], "-c:a", "aac", "-b:a", "128k", *args[at + 2:]], item.duration, output)
            self.job.progress.connect(lambda value: self.progress.emit(min(.995, (done + value) / count)))
            ok, detail = self.job.work()
        return ok, detail
