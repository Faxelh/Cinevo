"""Copie d'une vidéo sans son filigrane. FFmpeg décode et encode ; seules les petites zones du logo passent par Python."""

import os
import subprocess
import threading
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PySide6.QtCore import QObject, Signal

from . import ffmpeg, watermark

RATE = 5             # images par seconde pour chercher le logo
LEARN = 36           # images pour l'apprendre


def _raw(args, width, height, channels):
    """Images brutes sorties par FFmpeg."""
    data = subprocess.run([ffmpeg.binary(), "-v", "error", "-nostdin", *args, "-f", "rawvideo", "-pix_fmt",
                           "gray" if channels == 1 else "rgb24", "-"], capture_output=True, creationflags=ffmpeg._CREATE).stdout
    size = width * height * channels
    count = len(data) // size
    shape = (count, height, width) if channels == 1 else (count, height, width, channels)
    return np.frombuffer(data[:count * size], dtype=np.uint8).reshape(shape)


def spans(duration):
    """Passages regardés, [(début, durée)] : tout jusqu'à 30 s, sinon trois passages de 10 s répartis dans la vidéo."""
    if duration <= 30:
        return [(0.0, max(duration, .5))]
    return [((duration - 10) * k / 2, 10.0) for k in range(3)]


def _passages(path, info, filters, width, height, channels):
    parts = [_raw(["-ss", f"{start:.3f}", "-t", f"{length:.3f}", "-i", path, "-vf", f"fps={RATE},{filters}", "-an"], width, height, channels)
             for start, length in spans(info.get("duration") or 1)]
    return parts


def look(path, info):
    """Suite d'images grises réduites, pour chercher le logo."""
    w, h = info["width"], info["height"]
    small = 240 if w <= h else 384
    tall = max(2, round(small * h / w / 2) * 2)
    return np.concatenate(_passages(path, info, f"scale={small}:{tall}:flags=area", small, tall, 1))


class _Zone:
    """Une zone et la surface voisine, collées : un seul découpage de la vidéo."""

    def __init__(self, box, width, height, others, mode="erase", strength=.5):
        self.mode, self.strength = mode, strength
        self.scale = max(1, round(max(width, height) / 1280))
        pad = 16 * self.scale
        x0, y0 = int(box[0] * width), int(box[1] * height)
        x1, y1 = int(np.ceil(box[2] * width)), int(np.ceil(box[3] * height))
        left, right = max(0, x0 - pad) // 2 * 2, min(width, (x1 + pad + 1) // 2 * 2)
        top, bottom = max(0, y0 - pad) // 2 * 2, min(height, (y1 + pad + 1) // 2 * 2)
        tall = min(bottom - top, height // 4 * 2)
        bottom = top + tall
        self.width, self.tall = right - left, tall
        above, below = top - tall >= 0, bottom + tall <= height
        clash = [max(0, min(b[3] * height, bottom + tall) - max(b[1] * height, bottom)) for b in others]
        self.below = below and (not above or not any(clash))
        self.x, self.y = left, top
        self.top = top if self.below or not above else top - tall
        self.double = above or below
        self.box = (x0 - left, y0 - top, x1 - left, min(y1, bottom) - top)
        self.height = tall * 2 if self.double else tall
        self.crop = f"crop={self.width}:{self.height}:{self.x}:{self.top}"
        self.repair = None

    def split(self, image):
        """(zone, voisin)"""
        if not self.double:
            return image, image
        one, two = image[:self.tall], image[self.tall:]
        return (one, two) if self.top == self.y else (two, one)

    def learn(self, path, info, on):
        images = np.concatenate(_passages(path, info, self.crop, self.width, self.height, 3))
        seen = np.flatnonzero(on[:len(images)])
        # Les images du bord d'une apparition sont douteuses : on prend le milieu.
        inner = [i for i in seen if i - 1 in seen and i + 1 in seen] or list(seen)
        if len(inner) < 3:
            self.repair = watermark.Repair.solid(self.width, self.tall, self.box, self.scale)
            return False
        picked = [inner[int(k)] for k in np.unique(np.linspace(0, len(inner) - 1, min(LEARN, len(inner))).astype(int))]
        pairs = [self.split(images[i]) for i in picked]
        repair = watermark.Repair([p[0] for p in pairs], [p[1] for p in pairs], self.box, self.scale)
        # Rien de fixe dans la zone : elle est traitée entièrement, dans toutes les images.
        self.repair = repair if repair.found else watermark.Repair.solid(self.width, self.tall, self.box, self.scale)
        return repair.found

    def clean(self, image):
        zone, beside = self.split(image)
        if self.mode == "erase":
            return self.repair.apply(zone, beside)
        if self.repair.use is not None and self.repair.apply(zone) is zone:
            return zone                       # le logo n'est pas dans cette image
        return self._veil(zone)

    def _veil(self, zone):
        """Flou ou pixels, avec un bord adouci."""
        flat = np.zeros(zone.shape[:2], dtype=np.float32)
        flat[self.box[1]:self.box[3], self.box[0]:self.box[2]] = 1
        soft = watermark.blur(flat, 3 * self.scale)[..., None]
        image = zone.astype(np.float32)
        if self.mode == "blur":
            radius = round(3 + self.strength * 15) * self.scale
            veil = watermark.blur(watermark.blur(image, radius), radius)
        else:
            side, veil = round(5 + self.strength * 25) * self.scale, image.copy()
            for y in range(0, image.shape[0], side):
                for x in range(0, image.shape[1], side):
                    veil[y:y + side, x:x + side] = image[y:y + side, x:x + side].mean(axis=(0, 1))
        return np.clip(image + (veil - image) * soft + .5, 0, 255).astype(np.uint8)

    def clean_frame(self, frame):
        """Nettoie une image entière sur place (aperçu)."""
        part = frame[self.top:self.top + self.height, self.x:self.x + self.width]
        frame[self.y:self.y + self.tall, self.x:self.x + self.width] = self.clean(part)


def merge(boxes, width, height):
    """Réunit les zones qui se touchent : chacune est recollée d'un bloc sur la vidéo."""
    boxes = [tuple(b) for b in boxes]
    pad = 18 * max(1, round(max(width, height) / 1280))
    px, py = pad / width, pad / height
    again = True
    while again:
        again = False
        for i in range(len(boxes)):
            for j in range(i + 1, len(boxes)):
                a, b = boxes[i], boxes[j]
                if min(a[2], b[2]) + 2 * px > max(a[0], b[0]) and min(a[3], b[3]) + 2 * py > max(a[1], b[1]):
                    boxes[i] = (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
                    boxes.pop(j)
                    again = True
                    break
            if again:
                break
    return boxes


class Studio(QObject):
    """Cherche le logo, l'apprend et prépare les images avant et après, dans un fil à part.
    Chaque demande remplace la précédente : l'ordinateur ne calcule jamais pour rien."""
    searched = Signal(object)        # zones trouvées : [{"box", "sure"…}], ou None si la vidéo est illisible
    learned = Signal(object, int)    # zones prêtes, et combien sont sans logo reconnu
    shown = Signal(object, object)   # images (numpy) avant et après

    def __init__(self):
        super().__init__()
        self.turn = 0
        self.path, self.info, self.gray, self.zones = None, {}, None, []
        self._one = threading.Lock()

    def stop(self):
        self.turn += 1

    def _start(self, work, *args):
        self.turn += 1
        threading.Thread(target=self._guard, args=(self.turn, work, args), daemon=True).start()

    def _guard(self, turn, work, args):
        with self._one:
            if turn == self.turn:
                try:
                    work(turn, *args)
                except Exception:  # noqa: BLE001
                    if turn == self.turn:
                        self.searched.emit(None)

    def open(self, path, info):
        self.path, self.info, self.gray, self.zones = path, info, None, []
        self.search()

    def search(self):
        self._start(self._search)

    def _search(self, turn):
        if self.gray is None:
            self.gray = look(self.path, self.info)
        found = watermark.detect(self.gray, RATE) if len(self.gray) else []
        if turn == self.turn:
            self.searched.emit(found)

    def learn(self, boxes, mode, strength, at):
        self.zones = []
        self._start(self._learn, [tuple(b) for b in boxes], mode, strength, at)

    def _learn(self, turn, boxes, mode, strength, at):
        w, h = self.info["width"], self.info["height"]
        boxes = merge(boxes, w, h)
        zones = [_Zone(box, w, h, boxes[:k] + boxes[k + 1:], mode, strength) for k, box in enumerate(boxes)]

        def one(pair):
            zone, box = pair
            return turn == self.turn and not zone.learn(self.path, self.info, watermark.presence(self.gray, box, RATE))

        with ThreadPoolExecutor(max(1, min(3, len(zones)))) as team:
            unsure = sum(team.map(one, zip(zones, boxes)))
        if turn != self.turn:
            return
        self.zones = zones
        self.learned.emit(zones, unsure)
        self._show(turn, at)

    def show(self, at):
        """Image avant et après, à cet instant. N'interrompt pas un apprentissage en cours."""
        turn = self.turn
        threading.Thread(target=self._guard, args=(turn, self._show, (at,)), daemon=True).start()

    def _show(self, turn, at):
        w, h = self.info["width"], self.info["height"]
        frames = _raw(["-ss", f"{max(0, at):.3f}", "-i", self.path, "-frames:v", "1", "-an"], w, h, 3)
        if not len(frames):
            return
        after = None
        if self.zones:
            after = frames[0].copy()
            for zone in self.zones:
                zone.clean_frame(after)
        if turn == self.turn:
            self.shown.emit(frames[0], after)

    def moment(self, on):
        """Instant (s) où le logo est bien là."""
        seen = np.flatnonzero(on)
        if not len(seen):
            return min(1.0, (self.info.get("duration") or 2) / 2)
        k, parts = int(seen[min(2, len(seen) - 1)]), spans(self.info.get("duration") or 1)
        each = max(1, len(on) // len(parts))
        part = min(k // each, len(parts) - 1)
        return parts[part][0] + (k - part * each) / RATE


class WatermarkJob(QObject):
    """Travail suivi (progression 0…1), annulable. Même contrat que ffmpeg.Job. `zones` : déjà apprises."""
    progress = Signal(float)
    finished = Signal(bool, str)

    def __init__(self, path, output, zones, codec):
        super().__init__()
        self.path, self.output, self.zones, self.codec = path, output, zones, codec
        self.cancelled = False
        self.processes = []

    def start(self):
        threading.Thread(target=self._run, name="outil", daemon=True).start()

    def cancel(self):
        self.cancelled = True
        for process in self.processes:
            try:
                process.kill()
            except OSError:
                pass

    def _run(self):
        try:
            ok, detail = self._work()
        except Exception as error:  # noqa: BLE001
            ok, detail = False, str(error)
        if not ok and os.path.exists(self.output):
            try:
                os.remove(self.output)
            except OSError:
                pass
        self.finished.emit(ok, "Annulé" if self.cancelled else detail)

    def _work(self):
        info, zones = ffmpeg.probe(self.path), self.zones
        rate = min(60, info.get("fps") or 30)
        width, height = max(z.width for z in zones), sum(z.height for z in zones)
        n = len(zones)
        cut = f"[0:v]fps={rate:.5f},split={n}" + "".join(f"[a{i}]" for i in range(n)) + ";"
        cut += ";".join(f"[a{i}]{z.crop},pad={width}:{z.height}[b{i}]" for i, z in enumerate(zones)) + ";"
        cut += "".join(f"[b{i}]" for i in range(n)) + (f"vstack=inputs={n}[o]" if n > 1 else "null[o]")
        paste = f"[0:v]fps={rate:.5f}[v0];[1:v]split={n}" + "".join(f"[c{i}]" for i in range(n)) + ";"
        top = 0
        for i, zone in enumerate(zones):
            at = top + zone.y - zone.top
            paste += f"[c{i}]crop={zone.width}:{zone.tall}:0:{at}[d{i}];[v{i}][d{i}]overlay={zone.x}:{zone.y}:eof_action=pass[v{i + 1}];"
            top += zone.height
        tool = [ffmpeg.binary(), "-v", "error"]
        sound = ["-c:a", "copy"] if info.get("soundcodec") in ("aac", "mp3", "ac3", "eac3", "alac") else ["-c:a", "aac", "-b:a", "160k"]
        source = subprocess.Popen([*tool, "-nostdin", "-i", self.path, "-filter_complex", cut, "-map", "[o]", "-f", "rawvideo", "-pix_fmt",
                                   "rgb24", "-"], stdout=subprocess.PIPE, creationflags=ffmpeg._CREATE)
        target = subprocess.Popen([*tool, "-y", "-i", self.path, "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{width}x{height}",
                                   "-r", f"{rate:.5f}", "-i", "-", "-filter_complex", paste.rstrip(";"), "-map", f"[v{n}]", "-map",
                                   "0:a?", *sound, *self.codec, "-movflags", "+faststart", self.output],
                                  stdin=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=ffmpeg._CREATE)
        self.processes = [source, target]
        size, total, done = width * height * 3, max(1, (info.get("duration") or 1) * rate), 0
        try:
            while not self.cancelled:
                data = source.stdout.read(size)
                if len(data) < size:
                    break
                image = np.frombuffer(data, dtype=np.uint8).reshape(height, width, 3).copy()
                top = 0
                for zone in zones:
                    part = image[top:top + zone.height, :zone.width]
                    at = zone.y - zone.top
                    part[at:at + zone.tall] = zone.clean(part)
                    top += zone.height
                target.stdin.write(image.tobytes())
                done += 1
                if done % 10 == 0:
                    self.progress.emit(min(.99, done / total))
            target.stdin.close()
        except OSError:
            pass                 # l'encodeur s'est arrêté : son message suit
        source.stdout.close()
        source.wait()
        errors = target.stderr.read().decode("utf-8", "replace")
        code = target.wait()
        if self.cancelled:
            return False, ""
        ok = code == 0 and done > 0 and os.path.exists(self.output)
        return ok, self.output if ok else errors.strip()[-400:] or f"FFmpeg {code}"
