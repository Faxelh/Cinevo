"""Le moteur de Cinevo (le même que sur iPhone et Android), appelé depuis l'interface Windows.

Tout passe par bridge.dispatch(nom, json) : téléchargements, file d'attente, bibliothèque,
playlists, Coffre, recherche. Les appels lents (analyse, recherche) tournent en arrière-plan ;
l'interface reçoit les réponses par des signaux Qt, sans jamais se figer.
"""

import json
import os
import sys
import threading

from PySide6.QtCore import QObject, QSettings, QStandardPaths, QTimer, Signal


def _engine_path():
    """Dossier qui contient le paquet « faxel » (dans l'app installée ou dans le dépôt)."""
    base = getattr(sys, "_MEIPASS", None)
    if base and os.path.isdir(os.path.join(base, "faxel")):
        return base
    here = os.path.dirname(os.path.abspath(__file__))
    return os.path.normpath(os.path.join(here, "..", "..", "src"))


def bundled_tool(name):
    """Outil livré avec l'app (deno.exe) : dans « bin » à côté de l'exécutable."""
    roots = [getattr(sys, "_MEIPASS", ""), os.path.dirname(sys.executable),
             os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bin")]
    for root in roots:
        path = os.path.join(root, "bin", name) if root else ""
        if path and os.path.isfile(path):
            return path
        path = os.path.join(root, name) if root else ""
        if path and os.path.isfile(path):
            return path
    return None


def default_documents():
    videos = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.MoviesLocation) \
        or os.path.expanduser("~")
    return os.path.join(videos, "Cinevo")


def documents_dir():
    return QSettings().value("documents", default_documents())


def data_dir():
    base = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.AppDataLocation) \
        or os.path.join(os.path.expanduser("~"), ".cinevo")
    return base


def cache_dir():
    base = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.CacheLocation) \
        or os.path.join(data_dir(), "cache")
    return base


class _Relay(QObject):
    """Ramène une réponse d'arrière-plan dans le fil de l'interface."""
    done = Signal(object, object)


class Engine(QObject):
    ready = Signal(dict)
    failed = Signal(str)
    jobs_changed = Signal(list)
    library_changed = Signal(dict)
    finished_item = Signal(dict)
    failed_item = Signal(dict)
    network = Signal(bool)

    def __init__(self):
        super().__init__()
        self.started = False
        self.jobs = []
        self.metered = None                  # connexion limitée ? (None : Windows ne le dit pas)
        self.library = {"entries": [], "favorites": [], "playlists": [], "vault": []}
        self._rev = -1
        self._relay = _Relay()
        self._relay.done.connect(lambda callback, result: callback(result) if callback else None)
        self._timer = QTimer(self)
        self._timer.setInterval(800)
        self._timer.timeout.connect(self._poll)
        self._polling = False
        path = _engine_path()
        if path not in sys.path:
            sys.path.insert(0, path)
        deno = bundled_tool("deno.exe") or bundled_tool("deno")
        if deno and not os.environ.get("FAXEL_JS_RUNTIME"):
            os.environ["FAXEL_JS_RUNTIME"] = "deno:" + deno

    # -- appels -----------------------------------------------------------

    def call(self, op, **args):
        from faxel import bridge
        try:
            return json.loads(bridge.dispatch(op, json.dumps(args, ensure_ascii=False)))
        except Exception as error:  # noqa: BLE001
            return {"error": str(error)}

    def call_async(self, op, callback=None, **args):
        def work():
            result = self.call(op, **args)
            self._relay.done.emit(callback, result)
        threading.Thread(target=work, daemon=True, name=f"cinevo-{op}").start()

    # -- démarrage --------------------------------------------------------

    def start(self):
        from faxel.core import i18n as _unused  # noqa: F401  (vérifie que le moteur est présent)
        from . import i18n
        args = {"documents": documents_dir(), "data": data_dir(), "cache": cache_dir(), "language": i18n.code(), "keep_paused": True}

        def done(result):
            if result.get("error"):
                self.failed.emit(result["error"])
                return
            self.started = True
            self._timer.start()
            self._watch_metered()
            self.refresh_library(force=True)
            self.ready.emit(result)
        self.call_async("init", done, **args)

    def _watch_metered(self):
        """Connexion « limitée » de Windows : ses téléchargements entrent dans le budget Internet."""
        try:
            from PySide6.QtNetwork import QNetworkInformation
            if not QNetworkInformation.loadBackendByFeatures(QNetworkInformation.Feature.Metered):
                return
            network = QNetworkInformation.instance()
            network.isMeteredChanged.connect(self._set_metered)
            self._set_metered(network.isMetered())
        except (ImportError, AttributeError, RuntimeError):
            pass

    def _set_metered(self, metered):
        self.metered = bool(metered)
        self.call_async("budget", None, metered=self.metered)

    def shutdown(self):
        self._timer.stop()
        if self.started:
            self.call("shutdown")

    # -- suivi ------------------------------------------------------------

    def _poll(self):
        if self._polling or not self.started:
            return
        self._polling = True

        def done(result):
            self._polling = False
            if result.get("error"):
                return
            self.jobs = result.get("jobs") or []
            self.jobs_changed.emit(self.jobs)
            for event in result.get("events") or []:
                kind = event.get("kind")
                if kind == "finished":
                    self.finished_item.emit(event)
                elif kind == "failed":
                    self.failed_item.emit(event)
                elif kind == "network":
                    self.network.emit(bool(event.get("online")))
            if result.get("rev") != self._rev:
                self.refresh_library()
        self.call_async("poll", done)

    def refresh_library(self, force=False):
        def done(result):
            if result.get("error"):
                return
            self._rev = result.get("rev", self._rev)
            self._fill_durations(result)
            self.library = result
            self.library_changed.emit(result)
        if force:
            self.call_async("rescan", lambda _r: self.call_async("library", done))
        else:
            self.call_async("library", done)

    # -- durées des fichiers ajoutés à la main ---------------------------------

    def _durations_file(self):
        return os.path.join(data_dir(), "durees.json")

    def _fill_durations(self, library):
        """Les fichiers copiés à la main n'ont pas de durée : FFmpeg la lit une fois, en arrière-plan."""
        import json
        if not hasattr(self, "_durations"):
            try:
                with open(self._durations_file(), encoding="utf-8") as handle:
                    self._durations = json.load(handle)
            except (OSError, ValueError):
                self._durations = {}
            self._probing = False
        missing = []
        for entry in library.get("entries") or []:
            path = entry.get("filepath") or ""
            if entry.get("duration") or not path or not entry.get("exists", True):
                continue
            if path in self._durations:
                entry["duration"] = self._durations[path]
            else:
                missing.append(path)
        if not missing or self._probing:
            return
        from . import ffmpeg
        if not ffmpeg.available():
            return
        self._probing = True

        def work():
            found = {}
            for path in missing[:400]:
                found[path] = round(ffmpeg.probe(path).get("duration") or 0, 1)
            return found

        def finished(found, _error=None):
            self._probing = False
            if not found:
                return
            self._durations.update(found)
            try:
                with open(self._durations_file(), "w", encoding="utf-8") as handle:
                    json.dump(self._durations, handle)
            except OSError:
                pass
            self.refresh_library()

        def thread():
            try:
                found = work()
            except Exception:  # noqa: BLE001
                found = {}
            self._relay.done.emit(finished, found)
        threading.Thread(target=thread, daemon=True, name="cinevo-durees").start()

    # -- raccourcis -------------------------------------------------------

    def download(self, url, media="video", quality=None, title=None, callback=None):
        item = {"url": url, "media_type": media}
        if quality:
            item["quality"] = quality
        if title:
            item["fixed_title"] = title
        self.call_async("import", callback, items=[item], media_type=media, quality=quality)

    def download_text(self, text, media="video", quality=None):
        self.call_async("import_text", None, text=text, media_type=media, quality=quality)

    def job(self, action, job_id=None, **extra):
        self.call_async("job", None, action=action, id=job_id, **extra)
