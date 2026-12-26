"""FFmpeg, livré avec Cinevo pour Windows : vignettes, analyse du son, découpe, compression,
filigrane, extraction du son, sous-titres incrustés. Tous les travaux tournent en arrière-plan."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading

from PySide6.QtCore import QObject, Signal

_CREATE = 0x08000000 if sys.platform.startswith("win") else 0   # pas de fenêtre noire sous Windows


def binary(name="ffmpeg"):
    from .engine import bundled_tool
    exe = name + (".exe" if sys.platform.startswith("win") else "")
    return bundled_tool(exe) or shutil.which(name)


def available():
    return binary() is not None


def run(args, timeout=None):
    tool = binary()
    if not tool:
        raise RuntimeError("FFmpeg introuvable")
    return subprocess.run([tool, "-hide_banner", "-nostdin", *args], capture_output=True, timeout=timeout,
                          creationflags=_CREATE)


def probe(path):
    """Durée (s), largeur, hauteur, et présence de son, lues dans la sortie d'FFmpeg."""
    try:
        result = run(["-i", path], timeout=30)
    except Exception:  # noqa: BLE001
        return {}
    text = result.stderr.decode("utf-8", "replace")
    info = {}
    match = re.search(r"Duration: (\d+):(\d+):(\d+(?:\.\d+)?)", text)
    if match:
        h, m, s = match.groups()
        info["duration"] = int(h) * 3600 + int(m) * 60 + float(s)
    match = re.search(r"Video: .*?(\d{2,5})x(\d{2,5})", text)
    if match:
        info["width"], info["height"] = int(match.group(1)), int(match.group(2))
        if re.search(r"rotation of -?(90|270)", text):       # filmée debout : FFmpeg redresse l'image tout seul
            info["width"], info["height"] = info["height"], info["width"]
    match = re.search(r"Video: .*?(\d+(?:\.\d+)?) fps", text)
    if match:
        info["fps"] = float(match.group(1))
    match = re.search(r"bitrate: (\d+) kb/s", text)
    if match:
        info["bitrate"] = int(match.group(1)) * 1000
    match = re.search(r"Video: (\w+)", text)
    if match:
        info["codec"] = match.group(1)
    info["audio"] = "Audio:" in text
    match = re.search(r"Audio: (\w+)", text)
    if match:
        info["soundcodec"] = match.group(1)
    match = re.search(r"Audio: .*?(\d+) kb/s", text)
    if match:
        info["sound"] = int(match.group(1))
    return info


def thumbnail(path, folder, width=320):
    """Image d'une vidéo (à 10 % de sa durée), gardée en cache. Renvoie le chemin, ou None."""
    try:
        stat = os.stat(path)
    except OSError:
        return None
    key = hashlib.sha1(f"{path}|{stat.st_size}|{int(stat.st_mtime)}".encode("utf-8")).hexdigest()
    target = os.path.join(folder, key + ".jpg")
    if os.path.exists(target):
        return target
    os.makedirs(folder, exist_ok=True)
    duration = probe(path).get("duration") or 10
    at = max(0.5, min(duration * 0.1, 60))
    try:
        run(["-ss", f"{at:.2f}", "-i", path, "-frames:v", "1", "-vf", f"scale={width}:-2", "-q:v", "4", "-y", target],
            timeout=40)
    except Exception:  # noqa: BLE001
        return None
    return target if os.path.exists(target) else None


def cover(path, folder):
    """Pochette intégrée d'un fichier son (si elle existe)."""
    key = hashlib.sha1(path.encode("utf-8")).hexdigest()
    target = os.path.join(folder, key + "-cover.jpg")
    if os.path.exists(target):
        return target if os.path.getsize(target) > 0 else None
    os.makedirs(folder, exist_ok=True)
    try:
        run(["-i", path, "-an", "-frames:v", "1", "-y", target], timeout=20)
    except Exception:  # noqa: BLE001
        pass
    if not os.path.exists(target):
        open(target, "wb").close()   # rien : on ne recommence pas à chaque affichage
        return None
    return target if os.path.getsize(target) > 0 else None


def samples(path, start=0.0, seconds=None, rate=16000):
    """Son mono (numpy float32) pour l'empreinte sonore et l'analyse de la voix."""
    import numpy as np
    args = []
    if start:
        args += ["-ss", f"{start:.2f}"]
    args += ["-i", path]
    if seconds:
        args += ["-t", f"{seconds:.2f}"]
    args += ["-vn", "-ac", "1", "-ar", str(rate), "-f", "f32le", "-"]
    try:
        result = run(args, timeout=600)
    except Exception:  # noqa: BLE001
        return np.zeros(0, dtype=np.float32)
    return np.frombuffer(result.stdout, dtype=np.float32)


_GPU = None
GPU_ENCODERS = (("h264_nvenc", "NVIDIA"), ("h264_qsv", "Intel"), ("h264_amf", "AMD"))


def gpu_encoder():
    """(encodeur, marque) de la carte graphique s'il marche vraiment (un essai court), sinon None. Lent la 1re fois."""
    global _GPU
    if _GPU is None:
        _GPU = ()
        for name, brand in GPU_ENCODERS:
            try:
                test = run(["-v", "error", "-f", "lavfi", "-i", "color=size=640x360:rate=30:duration=0.3",
                            "-pix_fmt", "yuv420p", "-c:v", name, "-f", "null", "-"], timeout=20)
                if test.returncode == 0:
                    _GPU = (name, brand)
                    break
            except Exception:  # noqa: BLE001
                continue
    return _GPU or None


def video_codec(crf, preset="medium", gpu=None):
    """Options d'encodage H.264, sur le processeur ou la carte graphique, à qualité comparable."""
    if gpu == "h264_nvenc":
        return ["-c:v", gpu, "-preset", "p5", "-rc", "vbr", "-cq", str(crf + 3), "-b:v", "0", "-pix_fmt", "yuv420p"]
    if gpu == "h264_qsv":
        return ["-c:v", gpu, "-preset", "medium", "-global_quality", str(crf + 2), "-pix_fmt", "nv12"]
    if gpu == "h264_amf":
        return ["-c:v", gpu, "-quality", "balanced", "-rc", "cqp", "-qp_i", str(crf), "-qp_p", str(crf + 2),
                "-pix_fmt", "yuv420p"]
    return ["-c:v", "libx264", "-preset", preset, "-crf", str(crf), "-pix_fmt", "yuv420p"]


def rate_codec(kbps, hevc=False, gpu=None, steady=False):
    """Options d'encodage qui ne dépassent pas ce débit. `steady` : vise ce débit (taille choisie), au lieu d'un plafond."""
    rate = ["-maxrate", f"{int(kbps * (1.5 if steady else 1))}k", "-bufsize", f"{int(kbps * 2)}k"]
    if gpu:
        name = gpu.replace("h264", "hevc") if hevc else gpu
        extra = {"nvenc": ["-preset", "p5", "-rc", "vbr"], "qsv": ["-preset", "medium"], "amf": ["-quality", "balanced", "-rc", "vbr_peak"]}
        args = ["-c:v", name, *extra[name.split("_")[1]], "-b:v", f"{int(kbps)}k", *rate, "-pix_fmt", "nv12" if "qsv" in name else "yuv420p"]
    elif hevc:
        args = ["-c:v", "libx265", "-preset", "fast", "-x265-params", "log-level=error", *(["-b:v", f"{int(kbps)}k"] if steady else ["-crf", "24"]),
                *rate, "-pix_fmt", "yuv420p"]
    else:
        args = ["-c:v", "libx264", "-preset", "medium", *(["-b:v", f"{int(kbps)}k"] if steady else ["-crf", "21"]), *rate, "-pix_fmt", "yuv420p"]
    return [*args, *(["-tag:v", "hvc1"] if hevc else [])]


class Job(QObject):
    """Un travail FFmpeg suivi (progression 0…1), annulable."""
    progress = Signal(float)
    finished = Signal(bool, str)

    def __init__(self, args, duration, output, folder=None):
        super().__init__()
        self.args = args
        self.folder = folder            # dossier de travail effacé à la fin (sous-titres à incruster)
        self.duration = max(0.1, duration or 0.1)
        self.output = output
        self.process = None
        self.cancelled = False

    def start(self):
        threading.Thread(target=self._run, name="outil", daemon=True).start()

    def cancel(self):
        self.cancelled = True
        if self.process:
            try:
                self.process.kill()
            except OSError:
                pass

    def _run(self):
        outcome = self.work()
        if self.folder:
            shutil.rmtree(self.folder, ignore_errors=True)
        self.finished.emit(*outcome)

    def work(self):
        """Fait le travail dans le fil courant : (réussi, fichier ou raison)."""
        tool = binary()
        if not tool:
            return False, "FFmpeg introuvable"
        command = [tool, "-hide_banner", "-nostdin", "-y", "-progress", "pipe:1", "-nostats", *self.args, self.output]
        try:
            self.process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=self.folder,
                                            creationflags=_CREATE, text=True, encoding="utf-8", errors="replace")
            errors = []
            listener = threading.Thread(target=lambda: errors.extend(self.process.stderr.readlines()), daemon=True)
            listener.start()
            for line in self.process.stdout:
                if line.startswith("out_time_ms=") or line.startswith("out_time_us="):
                    try:
                        value = int(line.split("=", 1)[1]) / 1_000_000
                        self.progress.emit(min(1.0, value / self.duration))
                    except ValueError:
                        pass
            code = self.process.wait()
            listener.join(2)
        except Exception as error:  # noqa: BLE001
            return False, str(error)
        ok = code == 0 and os.path.exists(self.output) and not self.cancelled
        if not ok and os.path.exists(self.output):
            try:
                os.remove(self.output)       # pas de copie à moitié faite dans le dossier
            except OSError:
                pass
        if self.cancelled:
            return False, "Annulé"
        return ok, self.output if ok else reason("".join(errors)) or f"FFmpeg {code}"


def reason(text):
    """Ce qui n'a pas marché, en mots simples ; sinon la dernière ligne utile d'FFmpeg."""
    from .i18n import L
    low = text.lower()
    for signs, words in ((("no space left", "not enough space"), "Il n'y a plus assez de place sur le disque."),
                         (("permission denied", "read-only"), "Windows refuse d'écrire dans ce dossier."),
                         (("no such file",), "Le fichier a été déplacé ou supprimé."),
                         (("does not contain any stream", "matches no streams"), "Ce fichier ne contient pas de son ou d'image à traiter."),
                         (("invalid data found", "moov atom not found"), "Ce fichier est abîmé ou incomplet.")):
        if any(sign in low for sign in signs):
            return L(words)
    lines = [re.sub(r"^\[[^\]]*\]\s*", "", line).strip() for line in text.splitlines()]
    lines = [line for line in lines if line and not line.lower().startswith(("conversion failed", "metadata", "encoder", "stream #"))]
    return lines[-1] if lines else ""


def unique(path):
    if not os.path.exists(path):
        return path
    base, ext = os.path.splitext(path)
    n = 2
    while os.path.exists(f"{base} ({n}){ext}"):
        n += 1
    return f"{base} ({n}){ext}"


def json_safe(value):
    return json.loads(json.dumps(value, default=str))
