"""Le moteur de téléchargement se met à jour tout seul, sans réinstaller l'app.

Les sites changent sans arrêt, et yt-dlp publie des corrections (dont des corrections de sécurité)
plusieurs fois par mois. Chaque nuit, GitHub essaie la dernière version avec les tests de Cinevo ;
si tout passe, il l'inscrit dans moteur.json. Une fois par jour, l'app lit ce petit fichier et, s'il y a
du nouveau, télécharge les paquets (environ 4 Mo), vérifie leur empreinte et les garde pour la
prochaine ouverture.

Sécurité : seuls les paquets de la liste ci-dessous, seulement depuis files.pythonhosted.org, seulement
si l'empreinte SHA-256 est exactement celle de moteur.json, et seulement du Python pur.
Prudence : la nouvelle version est essayée au démarrage ; si elle ne s'ouvre pas, ou si l'app s'est
fermée deux fois pendant l'essai, elle est écartée et le moteur livré avec l'app reprend sa place.
"""

import hashlib
import importlib
import importlib.machinery
import importlib.metadata
import importlib.util
import json
import logging
import os
import re
import shutil
import sys
import threading
import time
import urllib.request
import zipfile

log = logging.getLogger("faxel.moteur")

MANIFEST_URL = "https://raw.githubusercontent.com/Faxelh/Cinevo/main/moteur.json"
PACKAGE_HOST = "https://files.pythonhosted.org/"
API = 1                              # change si une version de Cinevo ne sait plus se servir des paquets
PACKAGES = {"yt-dlp": "yt_dlp", "yt-dlp-ejs": "yt_dlp_ejs", "certifi": "certifi",
            "requests": "requests", "urllib3": "urllib3", "idna": "idna"}
EVERY = 20 * 3600
MAX_PACKAGE = 15 * 1024 * 1024
MAX_UNPACKED = 80 * 1024 * 1024

_lock = threading.Lock()
_state = {"folder": None, "active": None, "waiting": None, "checked": 0, "message": ""}


class _Finder:
    """Prend les paquets mis à jour avant ceux livrés avec l'app, quelle que soit la façon dont elle les range."""

    def __init__(self, folder):
        self.folder = folder
        self.names = {name for name in PACKAGES.values() if os.path.isdir(os.path.join(folder, name))}

    def find_spec(self, name, path=None, target=None):
        if name.partition(".")[0] not in self.names:
            return None
        return importlib.machinery.PathFinder.find_spec(name, [self.folder] if path is None else path)

    def invalidate_caches(self):
        importlib.machinery.PathFinder.invalidate_caches()


def version_key(text):
    """« 2026.12.12 » → (2026, 12, 12) : comparable, et insensible aux zéros (2026.6.9 = 2026.06.09)."""
    return tuple(int(part) for part in re.findall(r"\d+", str(text or ""))[:5]) or (0,)


def _bundled(name):
    """Version livrée avec l'app, lue sans charger le paquet. Vide si elle est introuvable."""
    try:
        return importlib.metadata.version(name)
    except Exception:  # noqa: BLE001 — fiche du paquet absente : on lit son fichier de version
        pass
    module = PACKAGES[name] + ".version"
    try:
        locations = list(importlib.util.find_spec(PACKAGES[name]).submodule_search_locations or [])
        for finder in sys.meta_path:
            find = getattr(finder, "find_spec", None)
            found = find(module, locations) if find else None
            if found and found.loader:
                space = {"__name__": module}
                exec(found.loader.get_code(module), space)  # noqa: S102 — fichier livré avec l'app
                return str(space.get("__version__") or space.get("version") or "")
    except Exception:  # noqa: BLE001
        log.info("Version livrée de %s inconnue", name)
    return ""


def _versions(pack):
    return {p.get("nom"): p.get("version") for p in (pack or {}).get("paquets") or []}


def _improves(pack, current):
    """Au moins un paquet plus récent, et jamais un yt-dlp plus ancien (ni impossible à comparer)."""
    new = _versions(pack)
    if not current.get("yt-dlp") or version_key(new.get("yt-dlp")) < version_key(current.get("yt-dlp")):
        return False
    return any(version_key(version) > version_key(current.get(name)) for name, version in new.items())


def _read(path, default):
    try:
        with open(path, encoding="utf-8") as handle:
            value = json.load(handle)
        return value if isinstance(value, type(default)) else default
    except (OSError, ValueError):
        return default


def _write(path, value):
    temp = path + ".tmp"
    with open(temp, "w", encoding="utf-8") as handle:
        json.dump(value, handle)
    os.replace(temp, path)


def _notes(folder):
    return os.path.join(folder, "etat.json")


def _packs(folder):
    """Versions complètes déjà téléchargées, la plus récente d'abord (moteur.json est écrit en dernier)."""
    found = []
    for name in os.listdir(folder) if os.path.isdir(folder) else []:
        if name.isdigit() and os.path.isfile(os.path.join(folder, name, "moteur.json")):
            found.append(int(name))
    return sorted(found, reverse=True)


def _forget_modules():
    for name in list(sys.modules):
        if name.partition(".")[0] in PACKAGES.values():
            del sys.modules[name]
    from faxel.engine import jsc
    jsc.reset()


# ----------------------------------------------------------------------
# Au démarrage
# ----------------------------------------------------------------------

def activate(data_dir, trial=None):
    """À appeler avant le premier import de yt-dlp. Ne lève jamais d'exception."""
    folder = os.path.join(data_dir, "moteur")
    _state["folder"] = folder
    try:
        return _activate(folder, trial or _trial)
    except Exception:
        log.exception("Moteur mis à jour ignoré")
        return False


def _trial():
    """La nouvelle version s'ouvre-t-elle, et Cinevo sait-il s'en servir ?"""
    ytdlp = importlib.import_module("yt_dlp")
    importlib.import_module("yt_dlp.extractor.youtube")
    importlib.import_module("requests")
    from faxel.engine import jsc
    ytdlp.YoutubeDL(dict({"quiet": True, "no_warnings": True}, **jsc.ytdlp_options())).close()


def _activate(folder, trial):
    packs = _packs(folder)
    if not packs or "yt_dlp" in sys.modules:
        return False
    notes = _read(_notes(folder), {})
    number = packs[0]
    path = os.path.join(folder, str(number))
    pack = _read(os.path.join(path, "moteur.json"), {})
    newer = _improves(pack, {name: _bundled(name) for name in _versions(pack) if name in PACKAGES})
    trials = int(notes.get("essais") or 0) if notes.get("numero") == number else 0
    if not newer or number in (notes.get("refuses") or []) or pack.get("api") != API or trials >= 2:
        if trials >= 2:
            _refuse(folder, number)
        for old in packs:
            shutil.rmtree(os.path.join(folder, str(old)), ignore_errors=True)
        return False
    proven = notes.get("bon") == number      # déjà essayée : l'ouverture ne refait pas tout l'essai
    if not proven:
        _write(_notes(folder), dict(notes, numero=number, essais=trials + 1))
    if getattr(sys, "frozen", False):
        sys.dont_write_bytecode = False      # Windows : sans cela, tout serait recompilé à chaque ouverture
    finder = _Finder(path)
    sys.meta_path.insert(0, finder)
    try:
        importlib.import_module("yt_dlp.version")
        if not proven:
            trial()
    except BaseException:
        log.exception("Le moteur %s ne s'ouvre pas : retour à celui de l'app", _versions(pack).get("yt-dlp"))
        sys.meta_path.remove(finder)
        _forget_modules()
        _refuse(folder, number)
        shutil.rmtree(path, ignore_errors=True)
        return False
    if not proven:
        _write(_notes(folder), dict(_read(_notes(folder), {}), numero=number, essais=0, bon=number))
    for old in packs[1:]:
        shutil.rmtree(os.path.join(folder, str(old)), ignore_errors=True)
    _state["active"] = pack
    log.info("Moteur mis à jour tout seul : yt-dlp %s", _versions(pack).get("yt-dlp"))
    return True


def _refuse(folder, number):
    notes = _read(_notes(folder), {})
    refused = [n for n in notes.get("refuses") or [] if n != number][-20:] + [number]
    _write(_notes(folder), dict(notes, refuses=refused, essais=0))


# ----------------------------------------------------------------------
# Une fois par jour
# ----------------------------------------------------------------------

def _get(url, limit):
    from faxel.core import net
    request = urllib.request.Request(url, headers={"User-Agent": "Cinevo"})
    with urllib.request.urlopen(request, timeout=30, context=net.ssl_context()) as answer:
        data = answer.read(limit + 1)
    if len(data) > limit:
        raise ValueError("fichier trop gros")
    return data


def valid(manifest):
    """Vérifie moteur.json avant de lui obéir. Renvoie la liste des paquets, ou None."""
    try:
        if manifest["api"] != API or version_key(manifest["python"]) > sys.version_info[:3]:
            return None
        packages = manifest["paquets"]
        names = [p["nom"] for p in packages]
        if int(manifest["numero"]) <= 0 or "yt-dlp" not in names or len(names) != len(set(names)):
            return None
        for package in packages:
            if package["nom"] not in PACKAGES or not re.fullmatch(r"[0-9a-f]{64}", package["sha256"]):
                return None
            if not package["url"].startswith(PACKAGE_HOST) or not package["url"].endswith("-none-any.whl"):
                return None
            if not 0 < int(package["taille"]) <= MAX_PACKAGE:
                return None
        return packages
    except (KeyError, TypeError, ValueError):
        return None


def _unpack(data, package, target):
    """Déballe seulement le dossier du paquet : ni autre dossier, ni chemin qui sort, ni module binaire."""
    import io
    top = PACKAGES[package["nom"]] + "/"
    total = 0
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for member in archive.infolist():
            name = member.filename
            if not name.startswith(top) or name.endswith("/"):
                continue
            if ".." in name.split("/") or "\\" in name or ":" in name or name.endswith((".so", ".pyd", ".dll", ".dylib")):
                raise ValueError("contenu inattendu : " + name)
            total += member.file_size
            if total > MAX_UNPACKED:
                raise ValueError("paquet trop gros")
            path = os.path.join(target, *name.split("/"))
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with archive.open(member) as source, open(path, "wb") as out:
                shutil.copyfileobj(source, out)
    if not os.path.isfile(os.path.join(target, PACKAGES[package["nom"]], "__init__.py")):
        raise ValueError("paquet incomplet : " + package["nom"])


def _current():
    """Versions utilisées en ce moment : celles reçues, sinon celles livrées avec l'app."""
    active = _versions(_state["active"])
    return {name: active.get(name) or _bundled(name) for name in PACKAGES}


def check(force=False, get=_get):
    """Cherche une nouvelle version du moteur. Renvoie l'état (voir status)."""
    folder = _state["folder"]
    if not folder or not _lock.acquire(blocking=False):
        return status()
    try:
        os.makedirs(folder, exist_ok=True)
        notes = _read(_notes(folder), {})
        if not force and 0 <= time.time() - float(notes.get("vu") or 0) < EVERY:
            return status()
        manifest = json.loads(get(MANIFEST_URL, 64 * 1024))
        _write(_notes(folder), dict(notes, vu=time.time()))
        _state["checked"] = time.time()
        packages = valid(manifest)
        if packages is None:
            _state["message"] = "incompatible"
            return status()
        number = int(manifest["numero"])
        active = (_state["active"] or {}).get("numero")
        if active in (manifest.get("retires") or []):
            _refuse(folder, active)          # version retirée après coup : l'app reprend la sienne au prochain démarrage
        _state["waiting"] = None
        if not _improves(manifest, _current()) or number in (_read(_notes(folder), {}).get("refuses") or []):
            _state["message"] = "ok"
            return status()
        if number not in _packs(folder):
            _download(folder, number, manifest, packages, get)
        _state["waiting"] = manifest
        _state["message"] = "ok"
    except Exception as error:  # noqa: BLE001 — pas de réseau, disque plein… : on réessaiera
        log.info("Mise à jour du moteur remise à plus tard : %s", error)
        _state["message"] = "erreur"
    finally:
        _lock.release()
    return status()


def _download(folder, number, manifest, packages, get):
    temp = os.path.join(folder, "en-cours")
    shutil.rmtree(temp, ignore_errors=True)
    os.makedirs(temp)
    try:
        for package in packages:
            data = get(package["url"], MAX_PACKAGE)
            if len(data) != int(package["taille"]) or hashlib.sha256(data).hexdigest() != package["sha256"]:
                raise ValueError("empreinte différente : " + package["nom"])
            _unpack(data, package, temp)
        _write(os.path.join(temp, "moteur.json"), manifest)
        final = os.path.join(folder, str(number))
        shutil.rmtree(final, ignore_errors=True)
        os.replace(temp, final)
    finally:
        shutil.rmtree(temp, ignore_errors=True)
    _prepare(final)


def _prepare(path):
    """Compile d'avance les fichiers dont le démarrage se sert, doucement : la prochaine ouverture reste rapide."""
    import py_compile
    if sys.dont_write_bytecode and not getattr(sys, "frozen", False):
        return
    for name in sorted(n for n in list(sys.modules) if n.partition(".")[0] in PACKAGES.values()):
        base = os.path.join(path, *name.split("."))
        file = base + ".py" if os.path.isfile(base + ".py") else os.path.join(base, "__init__.py")
        if os.path.isfile(file):
            try:
                py_compile.compile(file, doraise=True)
            except Exception:  # noqa: BLE001
                return
            time.sleep(0.02)


def status():
    notes = _read(_notes(_state["folder"]), {}) if _state["folder"] else {}
    return {"active": _versions(_state["active"]).get("yt-dlp"), "waiting": _versions(_state["waiting"]).get("yt-dlp"),
            "date": (_state["active"] or {}).get("date"), "checked": float(notes.get("vu") or 0),
            "message": _state["message"]}


# Un vrai petit paquet, pour les essais dans les simulateurs de GitHub (voir rehearse).
_SAMPLE = {"nom": "idna", "url": "https://files.pythonhosted.org/packages/30/a7/caf58945e4b58d65a2e1600a58874c054186ed409c4ea39de423a0862dcb/"
                               "idna-3.22-py3-none-any.whl",
           "sha256": "31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4", "taille": 70668}


def rehearse(temp_dir):
    """Répétition sans rien changer : recevoir un paquet, le vérifier, et l'utiliser à la place de celui de l'app.

    Lancée par les essais automatiques sur les trois systèmes, qui rangent leurs modules chacun à leur façon.
    Renvoie « ok », ou ce qui ne va pas."""
    if not _bundled("yt-dlp"):
        return "version livrée de yt-dlp introuvable"
    try:
        data = _get(_SAMPLE["url"], MAX_PACKAGE)
    except Exception as error:  # noqa: BLE001
        return "réseau : %s" % error
    if hashlib.sha256(data).hexdigest() != _SAMPLE["sha256"]:
        return "empreinte différente"
    folder = os.path.join(temp_dir, "repetition")
    shutil.rmtree(folder, ignore_errors=True)
    saved = {name: module for name, module in sys.modules.items() if name.partition(".")[0] == "idna"}
    finder = None
    try:
        _unpack(data, _SAMPLE, folder)
        for name in saved:
            del sys.modules[name]
        finder = _Finder(folder)
        sys.meta_path.insert(0, finder)
        idna = importlib.import_module("idna")
        core = importlib.import_module("idna.core")
        if not all(os.path.realpath(m.__file__).startswith(os.path.realpath(folder)) for m in (idna, core)):
            return "l'app garde son propre paquet : %s" % idna.__file__
        return "ok" if idna.encode("é.fr") == b"xn--9ca.fr" else "paquet reçu inutilisable"
    except Exception as error:  # noqa: BLE001
        return "%s : %s" % (type(error).__name__, error)
    finally:
        if finder in sys.meta_path:
            sys.meta_path.remove(finder)
        for name in [n for n in sys.modules if n.partition(".")[0] == "idna"]:
            del sys.modules[name]
        sys.modules.update(saved)
        shutil.rmtree(folder, ignore_errors=True)


def check_later(enabled, delay=25):
    """Un peu après l'ouverture, pour ne rien ralentir."""
    def work():
        if enabled():
            check()
    timer = threading.Timer(delay, work)
    timer.daemon = True
    timer.start()
