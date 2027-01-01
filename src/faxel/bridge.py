"""
Pont entre l'interface Swift (SwiftUI) de Faxel et le moteur Python.

L'app Swift appelle une seule fonction, dispatch(nom, json), et reçoit du
JSON en retour. Tout ce qui touche à Internet (yt-dlp), à la file des
imports et aux données (historique, playlists, Coffre) reste ici, en
Python, là où c'est déjà testé ; l'interface, le lecteur, Face ID et la
compression sont en Swift.

Chaque réponse est un objet JSON. En cas de problème : {"error": "..."}
(l'app n'est jamais interrompue par une exception Python).
"""

import json
import logging
import logging.handlers
import os
import unicodedata
import sys
import threading
import time

log = logging.getLogger("faxel.bridge")

VAULT_FOLDER = ".coffre"          # dossier caché : invisible dans l'app Fichiers
BACKUP_NAME = "Faxel-sauvegarde.json"
AUDIO_EXT = {".m4a", ".mp3", ".aac", ".wav", ".flac", ".aif", ".aiff", ".caf", ".m4b"}
VIDEO_EXT = {".mp4", ".mov", ".m4v", ".3gp"}
MEDIA_EXT = AUDIO_EXT | VIDEO_EXT
SEARCH_LIMIT = 25


class _State:
    manager = None
    link = None
    cast = None                 # diffusion vers une TV en cours
    history = None
    playlists = None
    settings = None
    rev = 0
    lock = threading.Lock()


S = _State()


def _bump():
    with S.lock:
        S.rev += 1


# ----------------------------------------------------------------------
# Démarrage
# ----------------------------------------------------------------------

def _setup_logging(folder):
    root = logging.getLogger()
    if root.handlers:
        return
    root.setLevel(logging.INFO)
    formatter = logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s")
    try:
        os.makedirs(folder, exist_ok=True)
        handler = logging.handlers.RotatingFileHandler(os.path.join(folder, "faxel.log"), maxBytes=1_000_000,
                                                       backupCount=1, encoding="utf-8")
        handler.setFormatter(formatter)
        root.addHandler(handler)
    except Exception:
        pass
    stream = logging.StreamHandler(sys.stdout)
    stream.setFormatter(formatter)
    root.addHandler(stream)


def op_init(args):
    from faxel.core import config, engine_update, i18n, storage

    if S.manager is not None:
        return {"ok": True, "already": True}
    config.init(args["documents"], args["data"], args["cache"])
    _setup_logging(os.path.join(args["data"], "logs"))
    # Avant tout import de yt-dlp : la version reçue depuis la dernière ouverture, s'il y en a une.
    engine_update.activate(args["data"])
    from faxel.engine.manager import DownloadManager
    i18n.init(args.get("language") or "fr")
    S.settings = config.get_settings()
    S.history = storage.get_history()
    S.playlists = storage.get_playlists()
    S.playlists.ensure_favorite()
    S.playlists.ensure_vault()
    S.history.add_listener(_bump)
    S.playlists.add_listener(_bump)
    S.manager = DownloadManager(S.settings, S.history)
    S.manager.keep_paused = bool(args.get("keep_paused"))
    if S.manager.saved_queue():
        S.manager.resume_saved_queue()
    added = _rescan()
    engine_update.check_later(lambda: S.settings.get("engine_auto"))
    from faxel.core import checkup, trash
    trash.purge_later()
    checkup.clean_later(_job_ids)
    log.info("Moteur Cinevo prêt (%d fichier(s) ajouté(s) depuis Fichiers)", added)
    return dict(op_info({}), ok=True)


def _job_ids():
    with S.manager._lock:
        return set(S.manager._jobs)


def op_checkup(args):
    """Bilan de santé. {"fix": true} : efface d'abord les restes de téléchargements interrompus."""
    from faxel.core import checkup
    freed = checkup.clean(_job_ids()) if args.get("fix") is True else 0
    failed = sum(1 for job in list(S.manager._jobs.values()) if job.status == "failed")
    return {"points": checkup.look(S.history.entries(), _job_ids(), failed, op_info({}).get("ytdlp")), "freed": freed}


def op_info(args):
    info = {"python": sys.version.split()[0]}
    try:
        from yt_dlp.version import __version__
        info["ytdlp"] = __version__
    except Exception as error:
        info["ytdlp"] = None
        info["ytdlp_error"] = str(error)
    try:
        from faxel.engine import jsc
        info["javascript"] = bool(jsc.available())
    except Exception:
        info["javascript"] = False
    from faxel.core import engine_update
    info["engine"] = engine_update.status()
    return info


def op_account(args):
    """Cinevo Pro : compte et amis. {"do": "login", …}"""
    from faxel.core import account
    values = {key: value for key, value in args.items() if key != "do"}
    return account.run(str(args.get("do") or ""), values)


def op_insights(args):
    """« Découvertes » de Mon espace, calculées sur l'appareil à partir du journal de lecture."""
    from faxel.core import insights
    return insights.build(args)


def op_ideas(args):
    """« Idées du moment » ; {"do": "tv"} : « Ma TV » ; {"do": "club"} : « Jeux et tops ». Le Coffre n'est jamais proposé."""
    from faxel.core import channels, club, ideas
    kept = {name: [v for v in args.get(name) or [] if isinstance(v, dict) and not _hidden(v.get("path") or "")] for name in ("videos", "songs")}
    return {"tv": channels, "club": club}.get(args.get("do"), ideas).build({**args, **kept})


def op_engine_rehearse(args):
    """Essais automatiques seulement : la mise à jour du moteur marcherait-elle sur ce système ?"""
    from faxel.core import config, engine_update
    return {"result": engine_update.rehearse(config.CACHE_DIR)}


def op_engine_update(args):
    """État du moteur ; avec {"check": true}, cherche une nouvelle version tout de suite."""
    from faxel.core import engine_update
    return engine_update.check(force=True) if args.get("check") else engine_update.status()


def op_shutdown(args):
    if S.cast is not None:
        S.cast.stop()
    if S.manager is not None:
        S.manager.shutdown(save=True)
    return {"ok": True}


def op_language(args):
    from faxel.core import i18n
    i18n.init(args.get("language") or "fr")
    return {"ok": True}


# ----------------------------------------------------------------------
# File des imports
# ----------------------------------------------------------------------

def _job(job):
    keep = ("id", "url", "title", "platform", "thumbnail", "status", "label", "fraction", "speed", "eta",
            "message", "order", "media_type", "quality")
    data = {key: job.get(key) for key in keep}
    from faxel.core import platforms
    data["platform_name"] = platforms.platform_name(job.get("platform"))
    items = ((job.get("result") or {}).get("items") or [])
    data["filepath"] = items[0].get("filepath") if items else None
    data["active"] = job.get("status") in ("queued", "starting", "downloading", "processing", "waiting",
                                           "retrying")
    return data


def op_poll(args):
    events = []
    for kind, ident, payload in S.manager.poll_events():
        if kind == "finished":
            for item in (payload or {}).get("items") or []:
                events.append({"kind": "finished", "id": ident, "title": item.get("title") or "",
                               "filepath": item.get("filepath") or "", "photos": item.get("photos") or [],
                               "media_type": item.get("media_type") or "video"})
        elif kind == "job" and payload and payload.get("status") == "failed":
            events.append({"kind": "failed", "id": ident, "title": payload.get("title") or "",
                           "message": payload.get("message") or ""})
        elif kind == "network":
            events.append({"kind": "network", "online": bool((payload or {}).get("online"))})
    jobs = [_job(job) for job in S.manager.snapshot()]
    jobs.sort(key=lambda j: (not j["active"] and j["status"] != "paused", -(j.get("order") or 0)))
    return {"jobs": jobs, "events": events, "rev": S.rev, "active": S.manager.has_active()}


def op_import(args):
    from faxel.core import formats
    default_media = args.get("media_type") or "video"
    default_quality = args.get("quality") or formats.BEST
    items = []
    for item in args.get("items") or []:
        url = (item.get("url") or "").strip()
        if url:
            media = item.get("media_type") or default_media
            quality = formats.BEST if media == "audio" else (item.get("quality") or default_quality)
            items.append({"url": url, "media_type": media, "quality": quality, "title": item.get("title"),
                          "platform": item.get("platform"), "fixed_title": item.get("fixed_title"),
                          "options": item.get("options") or args.get("options"),
                          "paused": bool(args.get("paused"))})      # « Ajouter à la liste » : à lancer plus tard
    ids = S.manager.add_many(items[:500]) if items else []
    return {"ids": ids, "count": len(ids)}


def op_follow(args):
    """Programmation. {"do": "list" | "follow" | "later" | "remove" | "pause" | "tick"}"""
    from faxel.core import follow
    action = args.get("do")
    common = {"media_type": args.get("media_type") or "video", "quality": args.get("quality"), "options": args.get("options")}
    if action == "follow":
        follow.follow(args["url"], args.get("title"), args.get("known"), every=args.get("every") or 24, **common)
    elif action == "later":
        follow.later(args.get("items"), args.get("title"), float(args["at"]), **common)
    elif action == "remove":
        follow.remove(args.get("id"))
    elif action == "pause":
        follow.pause(args.get("id"), args.get("on"))
    started = []
    if action == "tick":
        def entries(url):
            result = op_analyze({"url": url, "playlist": True})
            if not result.get("info"):
                raise RuntimeError(result.get("error_message") or "")
            return result["info"].get("entries") or []

        def start(items, item):
            op_import({"items": items, "media_type": item["media_type"], "quality": item.get("quality"), "options": item.get("options")})
        started = [{"title": title, "count": count} for title, count in follow.tick(entries, start, args.get("id"))]
    return {"items": follow.listing(), "started": started}


def op_import_text(args):
    from faxel.core import platforms
    urls, _dupes = platforms.dedupe(platforms.extract_urls(args.get("text") or ""))
    return op_import({"items": [{"url": url} for url in urls[:50]], "media_type": args.get("media_type"),
                      "quality": args.get("quality"), "options": args.get("options")})


def op_analyze(args):
    from faxel.core import platforms
    from faxel.engine import downloader, private_session
    url = args.get("url") or ""
    private = private_session.lookup(url)
    try:
        with private_session.using(private):
            info = downloader.analyze(url, whole_playlist=bool(args.get("playlist")), details=bool(args.get("details")))
    except Exception as error:  # noqa: BLE001 — message clair pour l'écran
        message, category = downloader.explain(error, platforms.detect_platform(url))
        return {"error_message": message, "category": category}
    if private is not None:     # l'adresse définitive (ou les vidéos de la playlist) vient aussi de l'onglet privé
        for found in [info.get("url"), *(entry.get("url") for entry in info.get("entries") or [])]:
            private_session.remember(found, private)
    info["platform_name"] = platforms.platform_name(info.get("platform"))
    if info.get("sizes"):
        from faxel.core import budget
        state = budget.status()
        if state["metered"] and state["left"] is not None:
            info["left"] = state["left"]
            info["advice"] = budget.advise([(k, v) for k, v in info["sizes"].items() if k != "audio"], state["left"])
    return {"info": info}


def op_budget(args):
    """Budget Internet : état ; ou réglage {"on", "limit" (octets), "metered", "allow", "reset"}."""
    from faxel.core import budget
    result = budget.update(on=args.get("on"), limit=args.get("limit"), is_metered=args.get("metered"),
                           allow=args.get("allow"), reset=bool(args.get("reset")))
    S.manager.set_hold(S.manager.hold)          # le changement agit tout de suite
    return result


def _link():
    """Lien entre appareils (créé au premier besoin, jamais au démarrage)."""
    from faxel.core import config, link
    with S.lock:
        if S.link is None:
            S.link = link.Link(config.DATA_DIR)
        return S.link


def _hidden(path):
    """Le Coffre et les vidéos en ligne ne quittent jamais l'appareil."""
    return not path or "://" in path or ".coffre" in path or path in S.playlists.vault_paths()


def op_link(args):
    """Appareils associés et « Reprise partout ». {"do": …} ; renvoie toujours l'état."""
    from faxel.core.link import LinkError
    item, action, answer = _link(), args.get("do"), {}
    if args.get("device") and not os.path.isfile(item.path):
        item.configure(name=args["device"])                  # premier nom : celui de l'appareil
    if action == "set":
        item.configure(on=args.get("on"), name=args.get("name"))
    elif action == "code":
        item.configure(on=True)
        answer["ok"] = item.show_code()
    elif action == "cancel":
        item.hide_code()
    elif action == "join":
        try:
            answer["joined"] = item.join(args.get("code") or "")
        except LinkError as error:
            answer["failed"] = str(error)
    elif action == "forget":
        item.forget(args.get("peer"))
    elif action == "sleep":                                  # l'app n'est plus à l'écran
        item.stop()
    elif action == "sync":
        if item.on and item.peers:
            item.listen()
            answer["reached"] = item.sync()
    elif action == "mark":
        path = args.get("path") or ""
        if not _hidden(path):
            item.mark(path, args.get("position") or 0, args.get("duration"), args.get("audio"), args.get("subtitles"))
    elif action == "newer":
        path = args.get("path") or ""
        answer["mark"] = None if _hidden(path) else item.newer(path, args.get("duration"), args.get("since"))
    return {**item.status(), **answer}


def op_party(args):
    """Séance à deux. {"do": "open" | "join" | "leave" | "tick"} ; renvoie toujours l'état."""
    from faxel.core.link import LinkError
    from faxel.core.party import Party
    item, action, answer = _link(), args.get("do"), {}
    party = item.party or Party(item)
    if action == "open":
        answer["ok"] = party.open()
    elif action == "join":
        try:
            answer["joined"] = party.join(args.get("code") or "")
        except LinkError as error:
            answer["failed"] = str(error)
    elif action == "leave":
        party.leave()
        if not item.on:
            item.stop()                 # l'écoute n'était ouverte que pour la séance
    elif action == "tick":
        path = args.get("path") or ""
        answer["order"] = party.tick("" if _hidden(path) else path, float(args.get("duration") or 0), bool(args.get("playing")), float(args.get("position") or 0))
    return {**party.status(), **answer}


def op_transfer(args):
    """De téléphone à téléphone. {"do": "offer" | "receive" | "reply" | "cancel" | "status"} ; renvoie toujours l'état.

    « offer » : `paths` (la bibliothèque) ou `picked` (choisis un par un dans l'app Photos, la galerie ou l'Explorateur).
    « place » : dossier vide où l'app copie les photos choisies avant de les proposer."""
    import shutil
    from faxel.core import config
    from faxel.core.transfer import APPS, PHOTOS, Transfer
    staging, received_apps = os.path.join(config.CACHE_DIR, "envoi"), os.path.join(config.DOCUMENTS_DIR, "Applications reçues")
    item, action = _link(), args.get("do")
    if args.get("device") and not os.path.isfile(item.path):
        item.configure(name=args["device"])
    transfer = item.transfer or Transfer(item)
    if action == "offer":
        # Seulement ce qui est dans la bibliothèque, jamais le Coffre.
        known = {e.get("filepath"): e for e in S.history.entries()}
        picked = [str(p) for p in args.get("picked") or []]
        files = [{"path": p, "title": known[p].get("title")} for p in args.get("paths") or []
                 if p in known and not _hidden(p) and os.path.splitext(p)[1].lower() in MEDIA_EXT]
        files += [{"path": p, "title": os.path.basename(p)} for p in picked
                  if os.path.isabs(p) and not _hidden(os.path.realpath(p)) and os.path.splitext(p)[1].lower() in MEDIA_EXT | PHOTOS | APPS]
        transfer.offer(files, asked=max(int(args.get("asked") or 0), len(args.get("paths") or []) + len(picked)))
    elif action == "receive":
        # `apps` : l'appareil sait quoi faire d'une application Android (un Android, ou un PC qui la garde).
        transfer.receive(args.get("code") or "", config.DOCUMENTS_DIR, MEDIA_EXT | PHOTOS | (APPS if args.get("apps") is True else set()),
                         os.path.join(config.DOCUMENTS_DIR, "Photos reçues"), received_apps)
    elif action == "reply":
        transfer.reply(args.get("accept") is True)
    elif action == "cancel":
        transfer.cancel()
        shutil.rmtree(staging, ignore_errors=True)
    elif action == "place":
        shutil.rmtree(staging, ignore_errors=True)
        os.makedirs(staging, exist_ok=True)
        return {"folder": staging}
    state = transfer.status()
    # Les photos reçues : l'app les ajoute à la galerie du téléphone.
    state["photos"] = [p for p in transfer.saved if os.path.splitext(p)[1].lower() in PHOTOS] if state["phase"] in ("done", "failed") else []
    state["apps"] = [p for p in transfer.saved if os.path.splitext(p)[1].lower() in APPS] if state["phase"] in ("done", "failed") else []
    state["apps_folder"] = received_apps
    if state["phase"] in ("idle", "done", "failed", "refused") and not item.on and not (item.party and item.party.status()["code"]):
        item.stop()                     # l'écoute n'était ouverte que pour l'envoi
    if state["phase"] in ("done", "failed") and transfer.saved and not transfer.listed:
        transfer.listed = True
        _rescan()                       # les fichiers reçus entrent dans la bibliothèque
    return state


def op_cast(args):
    """Regarder sur la TV (Google Cast). {"do": "find" | "start" | "status" | "stop" | un ordre, "value"} ; renvoie l'état.

    « start » : `items` [{path, title}], `index`, `position`, `repeat`, et pour la vidéo ouverte `subtitle`, `second`
    (fichiers) et `delay`. Le Coffre n'est jamais envoyé : son fichier serait servi sur le Wi-Fi."""
    from faxel.core import cast
    action = args.get("do")
    if action == "find":
        return {"devices": cast.find()}
    if S.cast is None:
        if action in (None, "status", "stop"):
            return {"phase": "idle"}
        S.cast = cast.Cast()
    if action == "start":
        index, items, place = int(args.get("index") or 0), [], 0
        for n, item in enumerate(args.get("items") or []):
            path = str(item.get("path") or "")
            if os.path.isfile(path) and not _hidden(os.path.realpath(path)) and not _hidden(path) and os.path.splitext(path)[1].lower() in cast.TYPES:
                place = len(items) if n == index else place
                items.append({"path": path, "title": item.get("title"),
                              "subtitles": _cast_subtitles(path, args if n == index else {}, bool(args.get("auto", True)))})
        if not items or not link_local(args.get("host")):
            return {"phase": "failed", "failure": "format"}
        S.cast.start(args["host"], args.get("name"), items, place, float(args.get("position") or 0), args.get("repeat") or "off")
    elif action == "stop":
        S.cast.stop()
    elif action not in (None, "status"):
        S.cast.later(action, args.get("value"))
    return S.cast.status()


def _cast_subtitles(path, asked, auto):
    """Sous-titres à proposer sur la TV : ceux choisis dans le lecteur d'abord (une ou deux langues), puis ceux d'à côté."""
    from faxel.core import captions
    chosen, second, delay = asked.get("subtitle"), asked.get("second"), float(asked.get("delay") or 0)
    files = captions.find(path)
    if chosen and chosen not in files:
        files.insert(0, chosen)
    out = []

    def add(cues, name, language, on):
        if cues:
            out.append({"name": name, "language": language, "on": on, "cues": [(max(0, s + delay), e + delay, t) for s, e, t in cues if e + delay > 0]})
    if chosen and second and chosen != second:
        names = [captions.label(f, path) for f in (chosen, second)]
        add(captions.together(captions.read(chosen), captions.read(second)), " + ".join(names), captions.language(chosen), True)
    for number, file in enumerate(files[:10]):
        on = not out and (file == chosen if "subtitle" in asked else auto and number == 0)
        add(captions.read(file), captions.label(file, path), captions.language(file), on)
    return out


def op_airplay(args):
    """AirPlay n'emporte que ce qui est dans le fichier : copie provisoire avec les sous-titres affichés dedans.
    {"path", "subtitle", "second", "delay"} → {"path"} ou {"error"}. {"do": "clear"} : copies effacées."""
    import shutil
    from faxel.core import captions, config, mp4mux
    folder = os.path.join(config.CACHE_DIR, "airplay")
    shutil.rmtree(folder, ignore_errors=True)
    if args.get("do") == "clear":
        return {"ok": True}
    path, delay = str(args.get("path") or ""), float(args.get("delay") or 0)
    cues = captions.read(str(args.get("subtitle") or ""))
    if args.get("second"):
        cues = captions.together(cues, captions.read(args["second"]))
    cues = [(max(0, s + delay), e + delay, t) for s, e, t in cues if e + delay > 0]
    if not cues or not os.path.isfile(path):
        return {"error": "vide"}
    os.makedirs(folder, exist_ok=True)
    if shutil.disk_usage(folder).free < os.path.getsize(path) * 1.1 + 200_000_000:
        return {"error": "place"}
    target = os.path.join(folder, "tv.mp4")
    try:
        mp4mux.with_subtitles(path, [(cues, "und")], target)
    except (mp4mux.Mp4Error, OSError) as error:
        log.info("Copie pour AirPlay impossible : %s", error)
        return {"error": "format"}
    return {"path": target}


def link_local(host):
    from faxel.core import link
    return link.is_local(str(host or ""))


def op_suitcase(args):
    """Valise de voyage. « plan » : proposition ; « look » : durée et taille des téléchargements en attente (quelques
    pages lues) ; « pack » : ce que l'utilisateur a accepté, et rien d'autre."""
    import shutil
    from faxel.core import config, suitcase
    action, manager = args.get("do"), S.manager
    videos = [v for v in args.get("videos") or [] if isinstance(v, dict) and not _hidden(v.get("path") or "")]
    if action == "plan":
        chosen, total = suitcase.choose(videos, float(args.get("minutes") or 0) * 60)
        waiting = [{"id": job.id, "title": job.title, "thumbnail": job.thumbnail} for job in list(manager._jobs.values())
                   if job.status == "paused" and job.later]
        return {"chosen": chosen, "total": total, "free": shutil.disk_usage(config.DOCUMENTS_DIR).free, "waiting": waiting[:50]}
    if action == "look":
        from faxel.engine import downloader
        found = []
        for ident in (args.get("jobs") or [])[:12]:
            job = manager._jobs.get(ident)
            if job is None:
                continue
            try:
                info = downloader.analyze(job.url)
                sizes = info.get("sizes") or {}
                key = "audio" if job.media_type == "audio" else job.quality if job.quality in sizes else "Meilleure"
                found.append({"id": ident, "duration": info.get("duration") or 0, "size": sizes.get(key) or 0})
            except Exception:  # noqa: BLE001 — vidéo retirée, pas de réseau : simplement inconnue
                found.append({"id": ident, "duration": 0, "size": 0})
        chosen, total = suitcase.fit(found, float(args.get("missing") or 0), shutil.disk_usage(config.DOCUMENTS_DIR).free)
        return {"found": found, "chosen": chosen, "total": total}
    if action == "pack":
        entry = S.playlists.create((args.get("name") or "").strip() or "Voyage")
        added = sum(bool(S.playlists.add_item(entry["uid"], v["path"], title=v.get("title"), thumbnail=v.get("thumbnail"), duration=v.get("duration")))
                    for v in videos if not _missing(v["path"]))
        return {"uid": entry["uid"], "added": added, "started": sum(bool(manager.resume(ident)) for ident in args.get("jobs") or [])}
    return {"error": "action"}


def op_hold(args):
    """Retient la file (Wi-Fi seulement, charge, nuit) : {"reason": texte}, vide pour la libérer."""
    S.manager.set_hold(args.get("reason") or "")
    return {"ok": True}


def op_job(args):
    action = args.get("action")
    job_id = args.get("id")
    manager = S.manager
    if action == "cancel":
        manager.cancel(job_id)
    elif action == "pause":
        manager.pause(job_id)
    elif action == "resume":
        manager.resume(job_id)
    elif action == "retry":
        manager.retry(job_id, force=bool(args.get("force")))
    elif action == "clear_finished":
        manager.clear_finished()
    elif action == "pause_all":
        manager.pause_all()
    elif action == "resume_all":
        manager.resume_all()
    return {"ok": True}


# ----------------------------------------------------------------------
# Recherche et tendances (appelées hors du fil de l'interface)
# ----------------------------------------------------------------------

def op_search(args):
    from faxel.engine import downloader
    return {"results": downloader.search(args.get("query") or "", int(args.get("limit") or SEARCH_LIMIT))}


def op_trending(args):
    from faxel.engine import downloader
    return {"results": downloader.trending(int(args.get("limit") or 25))}


# ----------------------------------------------------------------------
# Bibliothèque
# ----------------------------------------------------------------------

def _uids():
    return S.playlists.ensure_favorite()["uid"], S.playlists.ensure_vault()["uid"]


def op_library(args):
    from faxel.core import platforms
    favorite, vault = S.playlists.ensure_favorite(), S.playlists.ensure_vault()
    hidden = {item.get("filepath") for item in vault["items"]}
    entries = []
    for entry in S.history.entries():
        path = entry.get("filepath") or ""
        if path in hidden:
            continue
        entry["exists"] = bool(path) and os.path.exists(path)
        entry["is_folder"] = bool(path) and os.path.isdir(path)
        entry["platform_name"] = platforms.platform_name(entry.get("platform")) if entry.get("platform") else ""
        entries.append(entry)
    return {
        "rev": S.rev,
        "entries": entries,
        "favorites": [item.get("filepath") for item in favorite["items"]],
        "favorite_items": favorite["items"],
        "vault": vault["items"],
        "playlists": S.playlists.user_entries(),
    }


def _missing(path):
    return not path or not os.path.exists(path)


def op_toggle_favorite(args):
    entry = args.get("entry") or {}
    path = entry.get("filepath") or ""
    favorite_uid, _vault = _uids()
    if S.playlists.has_item(favorite_uid, path):
        S.playlists.remove_item(favorite_uid, path)
        return {"favorite": False}
    if _missing(path):
        return {"error": "missing"}
    S.playlists.add_item(favorite_uid, path, title=entry.get("title"), thumbnail=entry.get("thumbnail"),
                         duration=entry.get("duration"))
    return {"favorite": True}


def op_playlist_create(args):
    name = (args.get("name") or "").strip() or "Ma playlist"
    entry = S.playlists.create(name)
    return {"uid": entry["uid"], "name": entry["name"]}


def op_playlist_delete(args):
    return {"ok": S.playlists.delete(args.get("uid"))}


def op_playlist_rename(args):
    uid = args.get("uid")
    name = (args.get("name") or "").strip()
    if not name:
        return {"ok": False}
    with S.playlists._lock:
        for entry in S.playlists._load():
            if entry["uid"] == uid:
                entry["name"] = name
                S.playlists._save()
                return {"ok": True}
    return {"ok": False}


def op_playlist_add(args):
    entry = args.get("entry") or {}
    path = entry.get("filepath") or ""
    if _missing(path):
        return {"error": "missing"}
    uid = args.get("uid")
    target = S.playlists.get(uid) if uid else None
    if target is None:
        return {"error": "playlist"}
    added = S.playlists.add_item(uid, path, title=entry.get("title"), thumbnail=entry.get("thumbnail"),
                                 duration=entry.get("duration"))
    return {"added": bool(added), "name": target["name"]}


def op_playlist_remove(args):
    return {"ok": S.playlists.remove_item(args.get("uid"), args.get("filepath"))}


def op_delete(args):
    """Retire le morceau de la bibliothèque et met le fichier à la corbeille (ou l'efface si elle est éteinte)."""
    from faxel.core import config, trash
    entry = args.get("entry") or {}
    path = entry.get("filepath") or ""
    records = [i for i in S.history.entries() if i.get("filepath") == path or entry.get("uid") and i.get("uid") == entry.get("uid")]
    lists = [p for p in S.playlists.entries() if any(i.get("filepath") == path for i in p["items"])]
    vault = any(p.get("vault") for p in lists)
    trashed = False
    if path and os.path.exists(path) and args.get("delete_file", True):
        try:
            if trash.enabled():
                item = next((i for p in lists for i in p["items"] if i.get("filepath") == path), {})
                record = dict(records[0] if records else {}, title=entry.get("title") or item.get("title"))
                record["lists"] = [p["uid"] for p in lists]
                record["item"] = item
                trash.put(path, record, os.path.join(config.DOCUMENTS_DIR, VAULT_FOLDER) if vault else None)
                trashed = True
            elif os.path.isdir(path):
                import shutil
                shutil.rmtree(path)
            else:
                os.remove(path)
        except OSError:
            log.warning("Fichier non supprimé : %s", "(Coffre)" if vault else path)
            return {"ok": False}
    for playlist in lists:
        S.playlists.remove_item(playlist["uid"], path)
    for item in records:
        S.history.remove(item.get("uid"))
    return {"ok": True, "trashed": trashed}


def op_trash(args):
    """Corbeille : {"do": "list" | "restore" | "erase" | "empty" | "turn"}. `vault` : celle du Coffre, demandée Coffre ouvert."""
    from faxel.core import trash
    what, vault, ids = args.get("do") or "list", args.get("vault") is True, [str(i) for i in args.get("ids") or []]
    result = {"ok": True}
    try:
        if what == "turn":
            trash.turn(args.get("on") is True)
        elif what == "restore":
            for uid in ids:
                found = trash.restore(uid, vault)
                if found is None:
                    result["ok"] = False
                    continue
                path, record = found
                lists, item = record.pop("lists", None) or [], record.pop("item", None) or {}
                if record.get("uid"):
                    S.history.add_many([{k: v for k, v in dict(record, filepath=path).items() if k != "relpath"}])
                known = {p["uid"] for p in S.playlists.entries()}
                extra = {k: v for k, v in item.items() if k not in ("filepath", "title", "relpath", "uid")}
                for playlist in lists:
                    if playlist in known:
                        S.playlists.add_item(playlist, path, title=record.get("title"), **extra)
                if not vault and not record.get("uid"):
                    _rescan()
        elif what in ("erase", "empty"):
            result["ok"] = not trash.erase(ids if what == "erase" else None, vault)
        else:
            trash.purge()
    except OSError:
        log.warning("Corbeille : « %s » impossible", what)
        result["ok"] = False
    items = trash.items(vault)
    return dict(result, on=trash.enabled(), items=items, size=sum(i["size"] for i in items))


def _unique_path(path):
    if not os.path.exists(path):
        return path
    base, ext = os.path.splitext(path)
    n = 2
    while os.path.exists(f"{base} ({n}){ext}"):
        n += 1
    return f"{base} ({n}){ext}"


def op_vault_add(args):
    from faxel.core import config
    entry = args.get("entry") or {}
    path = entry.get("filepath") or ""
    if _missing(path):
        return {"error": "missing"}
    _favorite, vault_uid = _uids()
    if S.playlists.has_item(vault_uid, path):
        return {"error": "already"}
    vault_dir = os.path.join(config.DOCUMENTS_DIR, VAULT_FOLDER)
    target = _unique_path(os.path.join(vault_dir, os.path.basename(path)))
    try:
        os.makedirs(vault_dir, exist_ok=True)
        os.replace(path, target)
    except OSError:
        log.exception("Rangement dans le Coffre impossible")
        return {"error": "io"}
    for playlist in S.playlists.entries():
        if not playlist.get("vault"):
            S.playlists.remove_item(playlist["uid"], path)
    S.history.update_path(path, target)
    origin = os.path.relpath(path, config.DOCUMENTS_DIR)
    S.playlists.add_item(vault_uid, target, title=entry.get("title"), origin=origin,
                         thumbnail=entry.get("thumbnail"), duration=entry.get("duration"))
    return {"ok": True, "filepath": target}


def op_vault_remove(args):
    from faxel.core import config
    item = args.get("item") or {}
    path = item.get("filepath") or ""
    origin = item.get("origin")
    _favorite, vault_uid = _uids()
    if path and os.path.exists(path):
        back = os.path.join(config.DOCUMENTS_DIR, origin) if origin else \
            os.path.join(config.DOCUMENTS_DIR, os.path.basename(path))
        back = _unique_path(back)
        try:
            os.makedirs(os.path.dirname(back), exist_ok=True)
            os.replace(path, back)
        except OSError:
            log.exception("Sortie du Coffre impossible")
            return {"error": "io"}
        S.history.update_path(path, back)
    S.playlists.remove_item(vault_uid, path)
    return {"ok": True}


def op_filesize(args):
    return {"ok": S.history.update_filesize(args.get("filepath"), int(args.get("size") or 0))}


def op_clear_history(args):
    S.history.clear()
    return {"ok": True}


# ----------------------------------------------------------------------
# Réglages du moteur, sauvegarde, migration
# ----------------------------------------------------------------------

ENGINE_KEYS = ("engine_auto", "max_parallel", "skip_duplicates", "clean_titles", "auto_retry", "use_browser_cookies", "allow_av1",
               "audio_language")


def op_settings(args):
    values = {k: v for k, v in (args.get("values") or {}).items() if k in ENGINE_KEYS}
    if values:
        S.settings.update(**values)
    return {k: S.settings.get(k) for k in ENGINE_KEYS}


def op_backup(args):
    from faxel.core import config
    path = os.path.join(config.DOCUMENTS_DIR, BACKUP_NAME)
    data = {
        "app": config.APP_NAME,
        "version": config.APP_VERSION,
        "settings": S.settings.as_dict(),
        "history": config.read_json(config.HISTORY_FILE, []),
        "playlists": config.read_json(config.PLAYLISTS_FILE, []),
    }
    try:
        config.write_json_atomic(path, data)
    except OSError:
        log.exception("Sauvegarde impossible")
        return {"ok": False}
    return {"ok": True, "path": path}


def op_restore(args):
    from faxel.core import config
    path = os.path.join(config.DOCUMENTS_DIR, BACKUP_NAME)
    data = config.read_json(path, None)
    if not isinstance(data, dict):
        return {"ok": False}
    try:
        if isinstance(data.get("settings"), dict):
            config.write_json_atomic(config.SETTINGS_FILE, config.validate_settings(data["settings"]))
        if isinstance(data.get("history"), list):
            config.write_json_atomic(config.HISTORY_FILE, data["history"])
        if isinstance(data.get("playlists"), list):
            config.write_json_atomic(config.PLAYLISTS_FILE, data["playlists"])
    except OSError:
        log.exception("Restauration impossible")
        return {"ok": False}
    S.settings.reload()
    S.history.reload()
    S.playlists.reload()
    _uids()
    _bump()
    return {"ok": True}


def _prune_missing():
    """Retire de la bibliothèque les fichiers supprimés ou déplacés dans l'app Fichiers."""
    removed = 0
    for entry in S.history.entries():
        path = entry.get("filepath") or ""
        if entry.get("uid") and (not path or not os.path.exists(path)):
            S.history.remove(entry.get("uid"))
            removed += 1
    return removed


def _rescan():
    """Ajoute à la bibliothèque les sons et vidéos présents dans Documents
    (copiés avec 3uTools, iTunes, l'app Fichiers ou « Ouvrir avec Faxel »)
    et retire ceux qui ont disparu."""
    from faxel.core import config
    _prune_missing()
    documents = config.DOCUMENTS_DIR

    def key(path):
        """Clé de comparaison : chemin relatif à Documents (le dossier de l'app change de nom
        sur iPhone) et accents normalisés (é composé ou décomposé selon l'app qui a copié le fichier)."""
        path = unicodedata.normalize("NFC", path or "")
        marker = "/Documents/"
        if documents:
            base = unicodedata.normalize("NFC", documents.rstrip("/")) + "/"
            if path.startswith(base):
                return path[len(base):]
        if marker in path:
            return path.split(marker, 1)[1]
        return path

    known = {key(e.get("filepath")) for e in S.history.entries()}
    known |= {key(e.get("relpath")) for e in S.history.entries() if e.get("relpath")}
    known |= {key(p) for p in S.playlists.vault_paths()}
    found = []
    for folder, dirs, files in os.walk(config.DOCUMENTS_DIR):
        dirs[:] = [d for d in dirs if not d.startswith(".")]
        for name in files:
            if name.startswith(".") or os.path.splitext(name)[1].lower() not in MEDIA_EXT:
                continue
            path = os.path.join(folder, name)
            if key(path) in known or ".compression." in name or name.endswith(".part") or ".temp." in name:
                continue
            try:
                stat = os.stat(path)
            except OSError:
                continue
            found.append((stat.st_mtime, path, stat.st_size))
    found.sort()
    # Une seule écriture pour tous les nouveaux fichiers (avant : une par fichier, très lent
    # au premier passage sur une grande bibliothèque).
    S.history.add_many({"title": os.path.splitext(os.path.basename(path))[0], "filepath": path,
                        "filesize": size, "media_type": "audio" if os.path.splitext(path)[1].lower() in AUDIO_EXT else "video",
                        "date": time.strftime("%d/%m/%Y %H:%M", time.localtime(mtime))}
                       for mtime, path, size in found)
    return len(found)


def op_forget_cookies(args):
    from faxel.core import config
    try:
        os.remove(os.path.join(config.DATA_DIR, "cookies.txt"))
    except OSError:
        pass
    return {"ok": True}


def op_private_cookies(args):
    """Lien envoyé depuis un onglet privé, avec les connexions de cet onglet ; `forget` à la sortie du mode privé."""
    from faxel.engine import private_session
    if args.get("forget"):
        private_session.forget()
    for url in args.get("urls") or []:
        private_session.remember(url, args.get("text"))
    return {"ok": True}


def op_rescan(args):
    return {"added": _rescan()}


def op_repair(args):
    """
    Réécrit une vidéo téléchargée avec l'image et le son entrelacés. Les anciens fichiers
    assemblés par Faxel écrivaient toute l'image puis tout le son : après quelques minutes la
    lecture se figeait ou saccadait. Seuls le premier flux vidéo et le premier flux audio sont
    gardés (le cas des fichiers téléchargés par Faxel).
    """
    from faxel.core import mp4mux

    path = str(args.get("path") or "")
    if not path or not os.path.isfile(path):
        return {"error": "Fichier introuvable."}
    if os.path.splitext(path)[1].lower() not in (".mp4", ".m4v", ".mov"):
        return {"error": "Seuls les fichiers MP4 peuvent être réparés."}
    temp = path + ".repair"
    try:
        mp4mux.remux(path, temp)
        os.replace(temp, path)
    except (mp4mux.Mp4Error, OSError) as error:
        try:
            os.remove(temp)
        except OSError:
            pass
        return {"error": str(error)}
    return {"ok": True}


# ----------------------------------------------------------------------

OPS = {name[3:]: func for name, func in globals().items() if name.startswith("op_")}


def dispatch(name, payload="{}"):
    """Point d'entrée unique appelé depuis Swift. Renvoie toujours du JSON."""
    try:
        args = json.loads(payload or "{}")
        func = OPS.get(name)
        if func is None:
            return json.dumps({"error": f"opération inconnue : {name}"})
        if name not in ("init", "info") and S.manager is None:
            return json.dumps({"error": "moteur non démarré"})
        result = func(args if isinstance(args, dict) else {})
        return json.dumps(result if result is not None else {}, ensure_ascii=False, default=str)
    except Exception as error:  # noqa: BLE001 — jamais d'exception vers Swift
        log.exception("Erreur dans %s", name)
        return json.dumps({"error": f"{type(error).__name__}: {error}"}, ensure_ascii=False)
