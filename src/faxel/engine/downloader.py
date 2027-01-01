"""
Analyse et téléchargement d'un lien (exécuté dans un fil de travail).

Différences avec la version Windows :
  - pas de FFmpeg : Faxel choisit des flux MP4/AAC (formats.choose), les
    télécharge séparément puis les réunit avec mp4mux ;
  - YouTube : défis JavaScript résolus par JavaScriptCore (jsc.py) ;
  - connexions : les cookies du navigateur intégré sont transmis à yt-dlp.
"""

import copy
import hashlib
import io
import logging
import os
import shutil
import threading
import time
import urllib.parse
import urllib.request

from faxel.core import budget, config, errors, fastget, formats, mp4mux, naming, platforms, tiktok_photo, voices
from faxel.engine import jsc, private_session

log = logging.getLogger("faxel.engine")


class Stop(Exception):
    """Arrêt demandé (pause ou annulation)."""


class FaxelError(Exception):
    pass


# ----------------------------------------------------------------------
# yt-dlp
# ----------------------------------------------------------------------

class _Logger:
    def __init__(self):
        self.warnings = []

    def debug(self, message):
        if message.startswith("[debug] "):
            return
        log.debug(message)

    def info(self, message):
        log.debug(message)

    def warning(self, message):
        log.info("yt-dlp : %s", message)
        self.warnings.append(message)

    def error(self, message):
        log.warning("yt-dlp : %s", message)


def cookie_file():
    path = os.path.join(config.DATA_DIR or "", "cookies.txt")
    return path if os.path.isfile(path) and os.path.getsize(path) > 0 else None


def base_options(logger, settings=None):
    settings = settings or config.get_settings()
    options = {
        "logger": logger,
        "quiet": True,
        "no_warnings": False,
        "noprogress": True,
        "noplaylist": True,
        "socket_timeout": 20,
        "retries": 5,
        "fragment_retries": 10,
        "extractor_retries": 2,
        "continuedl": True,
        "fixup": "never",            # les corrections passent par FFmpeg, absent ici
        "cachedir": os.path.join(config.CACHE_DIR or "", "yt-dlp"),
        "http_chunk_size": 10 * 1024 * 1024,
        "concurrent_fragment_downloads": 6,
        "remote_components": ["ejs:github"],
        "check_formats": False,
        # Pas d'échec « Requested format is not available » au moment de lire les infos :
        # c'est Cinevo qui choisit le format ensuite, et qui sait dire pourquoi rien ne va.
        "ignore_no_formats_error": True,
    }
    options.update(jsc.ytdlp_options())
    if settings.get("use_browser_cookies"):
        private = private_session.current()
        # Onglet privé : ses connexions à lui, lues en mémoire (yt-dlp accepte un texte à la place d'un fichier).
        cookies = cookie_file() if private is None else (io.StringIO(private) if private else None)
        if cookies:
            options["cookiefile"] = cookies
    return options


def _in_right_voice(platform, choice, read):
    """Facebook et Instagram choisissent la voix d'après la langue du visiteur : on se présente dans la bonne.
    `read(langue)` lit la page ; relue une fois si la vidéo est dans une autre langue que celle annoncée."""
    if platform not in voices.META:
        return read("")
    voices.prepare()
    asked = choice or voices.app_language()
    info = read(asked)
    if not isinstance(info, dict) or info.get("_type") in ("playlist", "multi_video"):
        return info
    spoken = voices.spoken(info)
    if not choice and spoken and spoken != asked:
        log.info("Voix d'origine en « %s » : page relue dans cette langue", spoken)
        try:
            info, asked = read(spoken) or info, spoken
        except Exception:  # noqa: BLE001 — la première lecture suffit
            log.info("Relecture impossible, première réponse gardée")
    info["cinevo_voice"] = choice or "original"
    if spoken and not info.get("language"):
        info["language"] = spoken
    return info


def _read_page(platform, options, read):
    """Facebook montre une autre page à un compte connecté, et yt-dlp ne sait pas toujours la lire : une vidéo publique
    échouait alors dès qu'on s'était connecté dans le Navigateur. Elle est relue comme un simple visiteur."""
    try:
        return read()
    except Exception as error:  # noqa: BLE001 — classé ci-dessous
        if platform != "facebook" or not options.get("cookiefile") or explain(error, platform)[1] in NOT_THE_ACCOUNT:
            raise
        log.info("Facebook illisible avec le compte connecté (%s) : nouvel essai sans compte", error)
        cookies = options.pop("cookiefile")         # la relecture dans la bonne voix se fera aussi sans compte
        try:
            info = read()
        except Exception:  # noqa: BLE001 — la première erreur est la plus parlante
            info = None
        if not info:
            options["cookiefile"] = cookies
            raise
        return info


def _new_ydl(options):
    import yt_dlp
    return yt_dlp.YoutubeDL(options)


def _cancelled_type():
    try:
        from yt_dlp.utils import DownloadCancelled
        return DownloadCancelled
    except Exception:
        return Exception


# ----------------------------------------------------------------------
# Analyse
# ----------------------------------------------------------------------

def _thumbnail(info):
    if info.get("thumbnail"):
        return info["thumbnail"]
    thumbs = [t for t in info.get("thumbnails") or [] if isinstance(t, dict) and t.get("url")]
    return thumbs[-1]["url"] if thumbs else None


def _photo_post(url):
    """(url_réelle, données) si le lien est une publication photo TikTok, sinon (url, None)."""
    if not tiktok_photo.is_tiktok(url):
        return url, None
    if not (tiktok_photo.is_short_link(url) or tiktok_photo.is_photo_url(url)):
        return url, None
    real_url, post, _client = tiktok_photo.load(url)
    return real_url, post


def analyze(url, stop=None, whole_playlist=False, details=False):
    """Infos pour l'écran d'analyse (titre, miniature, qualités…) ou liste d'une playlist."""
    url = url.strip()
    if platforms.is_protected(url):
        raise FaxelError("faxel:protected")
    real_url, post = _photo_post(url)
    if post is not None:
        return {
            "kind": "photo", "url": real_url, "id": post["id"],
            "title": post["desc"] or f"Photos de @{post['handle']}", "uploader": post["uploader"],
            "thumbnail": post["images"][0]["url"] if post["images"] else None,
            "duration": None, "qualities": [formats.BEST],
            "photo_count": len(post["images"]), "has_music": bool(post["music_url"]),
            "platform": "tiktok",
        }

    _apply_codec_settings()
    video_url, playlist_url = (None, None) if whole_playlist else split_playlist(real_url)
    if video_url:
        # Vidéo regardée dans une playlist ou un « Mix » : on analyse CETTE vidéo,
        # la playlist entière reste proposée à part.
        info = _analyze_info(video_url, playlist=False, details=details)
        if info is not None:
            result = _video_result(info, video_url, details)
            result["playlist_url"] = playlist_url
            return result
    info = _analyze_info(real_url, details=details)
    if info is None:
        raise FaxelError("Aucune vidéo trouvée à cette adresse.")

    if info.get("_type") in ("playlist", "multi_video") or info.get("entries") is not None:
        entries = []
        for entry in info.get("entries") or []:
            if not isinstance(entry, dict):
                continue
            entry_url = entry.get("webpage_url") or entry.get("url")
            if entry.get("ie_key") == "Youtube" and entry.get("id") and not str(entry_url).startswith("http"):
                entry_url = f"https://www.youtube.com/watch?v={entry['id']}"
            if entry_url:
                entries.append({"url": entry_url, "title": entry.get("title") or entry_url,
                                "duration": entry.get("duration"), "id": entry.get("id"),
                                "season": entry.get("season_number"), "episode": entry.get("episode_number")})
        if len(entries) == 1 and not platforms.is_youtube_playlist(real_url):
            return analyze(entries[0]["url"], stop, details=details)
        return {"kind": "playlist", "url": real_url, "title": info.get("title") or "Playlist", "thumbnail": _thumbnail(info),
                "entries": entries, "platform": platforms.detect_platform(real_url)}

    return _video_result(info, real_url, details)


def _subtitle_languages(info):
    """[{code, name, auto}] : les vrais sous-titres d'abord ; les automatiques seulement dans la langue parlée."""
    found = []
    for code, tracks in (info.get("subtitles") or {}).items():
        if any(t.get("ext") in ("srt", "vtt") for t in tracks or []) and code != "live_chat":
            found.append({"code": code, "name": tracks[-1].get("name") or "", "auto": False})
    spoken = str(info.get("language") or "").split("-")[0]
    for code, tracks in (info.get("automatic_captions") or {}).items():
        if tracks and (code.endswith("-orig") or spoken and code == spoken) and not any(f["code"] == code for f in found):
            found.append({"code": code, "name": tracks[-1].get("name") or "", "auto": True})
    return found[:80]


def estimated_sizes(fmts, duration, original_lang=None):
    """Taille prévue de chaque choix : {"1080p": octets, …, "audio": octets}. Une taille inconnue n'y est pas."""
    sizes = {}
    for key in [*formats.qualities_from_formats(fmts), "audio"]:
        media, quality = ("audio", formats.BEST) if key == "audio" else ("video", key)
        plan = formats.choose(fmts, media, quality, original_lang=original_lang) \
            or formats.choose(fmts, media, quality, relaxed=True, original_lang=original_lang) or {}
        parts = [formats.estimated_size(plan[part], duration) for part in ("video", "audio") if plan.get(part)]
        if parts and all(parts):
            sizes[key] = int(sum(parts))
    return sizes


def _video_result(info, real_url, details=False):
    if info.get("_type") in ("playlist", "multi_video"):
        entries = [e for e in info.get("entries") or [] if isinstance(e, dict)]
        if entries:
            info = entries[0]
    if info.get("is_live") or info.get("live_status") in ("is_live", "is_upcoming"):
        raise FaxelError("faxel:live")

    fmts = info.get("formats") or [info]
    detected_platform = platforms.detect_platform(info.get("webpage_url") or real_url)
    more = {"streams": formats.streams(fmts, info.get("duration")), "audio_languages": formats.audio_languages(fmts),
            "subtitles": _subtitle_languages(info)} if details else {}
    offered = formats.audio_languages(fmts)
    if detected_platform in voices.META:
        spoken = voices.short(info.get("language"))
        offered = [code for code in dict.fromkeys([*offered, *voices.OFFERED]) if code != spoken]
    return {
        **more,
        # Voix que l'on peut demander, en plus de la voix d'origine.
        "voices": offered if detected_platform in voices.META or len(offered) > 1 else [],
        "kind": "video", "url": real_url, "id": info.get("id"),
        "title": naming.clean_title(info, platform_name=platforms.platform_name(detected_platform)),
        "uploader": info.get("uploader") or info.get("channel") or "",
        "thumbnail": _thumbnail(info), "duration": info.get("duration"),
        "qualities": formats.qualities_from_formats(fmts),
        "audio_ok": formats.choose(fmts, "audio") is not None or formats.choose(fmts, "audio", relaxed=True) is not None,
        "video_ok": formats.choose(fmts, "video") is not None or formats.choose(fmts, "video", relaxed=True) is not None,
        "sizes": estimated_sizes(fmts, info.get("duration"), info.get("language")),
        "platform": detected_platform,
        "view_count": info.get("view_count"),
    }


# Infos lues pendant l'analyse, réutilisées au téléchargement : on ne relit pas
# la page (ni ne résout de nouveau les défis YouTube), le téléchargement démarre tout de suite.
_INFO_CACHE = {}
_INFO_LOCK = threading.Lock()
INFO_TTL = 25 * 60


def _remember_info(info, *urls):
    if not isinstance(info, dict) or not info.get("formats"):
        return
    now = time.monotonic()
    with _INFO_LOCK:
        for url in urls:
            if url:
                _INFO_CACHE[url] = (now, info)
        if len(_INFO_CACHE) > 40:
            for key, _ in sorted(_INFO_CACHE.items(), key=lambda item: item[1][0])[:len(_INFO_CACHE) - 40]:
                _INFO_CACHE.pop(key, None)


def _cached_info(url):
    with _INFO_LOCK:
        found = _INFO_CACHE.get(url)
        if not found:
            return None
        stamp, info = found
        if time.monotonic() - stamp > INFO_TTL:
            _INFO_CACHE.pop(url, None)
            return None
    return copy.deepcopy(info)


def _forget_info(url):
    with _INFO_LOCK:
        _INFO_CACHE.pop(url, None)


def split_playlist(url):
    """YouTube « watch?v=…&list=… » → (lien de la vidéo seule, lien de la playlist).
    (None, None) si ce n'est pas une vidéo dans une playlist."""
    from urllib.parse import parse_qs, urlparse
    try:
        parsed = urlparse(url)
    except ValueError:
        return None, None
    host = (parsed.hostname or "").lower()
    if "youtube" not in host and "youtu.be" not in host:
        return None, None
    query = parse_qs(parsed.query)
    playlist = (query.get("list") or [""])[0]
    video = (query.get("v") or [""])[0]
    if not video and "youtu.be" in host:
        video = parsed.path.strip("/").split("/")[0]
    if not video or not playlist:
        return None, None
    return (f"https://www.youtube.com/watch?v={video}",
            f"https://www.youtube.com/watch?v={video}&list={playlist}")


def _apply_codec_settings():
    """AV1 (2K/4K sur YouTube) seulement si l'iPhone le décode lui-même."""
    try:
        formats.AV1_OK = bool(config.get_settings().get("allow_av1"))
    except Exception:  # noqa: BLE001
        formats.AV1_OK = False


def _analyze_info(real_url, playlist=True, details=False):
    """Lit les infos du lien. YouTube : si un essai échoue (défi JavaScript, réponse
    inattendue…), on réessaie avec d'autres « clients », comme pour le téléchargement."""
    platform = platforms.detect_platform(real_url)
    clients = _client_order(platform)
    last_error = None
    for attempt, client in enumerate(clients):
        logger = _Logger()
        options = base_options(logger)
        options.update({"noplaylist": not playlist, "extract_flat": "in_playlist", "skip_download": True})
        if details:
            options["writesubtitles"] = True        # sans cela, certains sites ne disent pas quels sous-titres existent
        if client:
            options["extractor_args"] = {"youtube": {"player_client": list(client)}}
        try:
            def read(voice, options=options):
                def work():
                    with _new_ydl({**options, "http_headers": voices.headers(voice)} if voice else options) as ydl:
                        return ydl.extract_info(real_url, download=False)
                return _read_page(platform, options, lambda: _with_timeout(work, EXTRACT_TIMEOUT))

            info = _in_right_voice(platform, voices.wanted(config.get_settings()), read)
            if info is not None:
                single = info.get("_type") not in ("playlist", "multi_video")
                # YouTube a répondu sans aucun format (protection anti-robots, défi non résolu) :
                # on essaie le client suivant au lieu d'annoncer une « qualité inexistante ».
                if platform == "youtube" and single and not _playable_formats(info) and not info.get("url"):
                    raise FaxelError("faxel:ytnoformats")
                if single:
                    _remember_info(info, real_url, info.get("webpage_url"))
                _remember_client(platform, client)
                return info
        except Exception as error:  # noqa: BLE001 — on tente le client suivant
            last_error = error
            category = explain(error, platform)[1]
            log.info("Analyse : essai %d échoué (%s) : %s", attempt + 1, category, error)
            if category not in ALTERNATIVE_CATEGORIES:
                break
    if last_error is not None:
        raise last_error
    return None


def _flat_entries(info):
    """Transforme les entrées « à plat » (recherche, tendances) en liste légère."""
    results = []
    for entry in (info or {}).get("entries") or []:
        if not isinstance(entry, dict):
            continue
        video_id = entry.get("id")
        entry_url = entry.get("webpage_url") or entry.get("url")
        if entry.get("ie_key") == "Youtube" and video_id and not str(entry_url).startswith("http"):
            entry_url = f"https://www.youtube.com/watch?v={video_id}"
        if not entry_url:
            continue
        results.append({
            "url": entry_url, "id": video_id, "title": entry.get("title") or entry_url,
            "uploader": entry.get("uploader") or entry.get("channel") or "",
            "duration": entry.get("duration"), "thumbnail": _thumbnail(entry),
            "view_count": entry.get("view_count"),
        })
    return results


def search(query, limit=20):
    """Recherche YouTube (onglet Recherche) : résultats légers, sans miniature détaillée."""
    query = (query or "").strip()
    if not query:
        return []
    logger = _Logger()
    options = base_options(logger)
    options.update({"noplaylist": True, "extract_flat": "in_playlist", "skip_download": True})
    with _new_ydl(options) as ydl:
        info = ydl.extract_info(f"ytsearch{max(1, min(limit, 50))}:{query}", download=False)
    return _flat_entries(info)


def trending(limit=25):
    """Tendances YouTube (page publique /feed/trending, aucune clé d'API requise).

    Cette page change parfois de forme côté YouTube (région, consentement…)
    et peut échouer alors que tout le reste (recherche, import) fonctionne.
    Dans ce cas, on retombe sur une recherche générique plutôt que de
    laisser l'onglet Trending complètement inutilisable."""
    logger = _Logger()
    options = base_options(logger)
    options.update({"noplaylist": False, "extract_flat": "in_playlist", "skip_download": True,
                    "playlist_items": f"1-{max(1, min(limit, 50))}"})
    try:
        with _new_ydl(options) as ydl:
            info = ydl.extract_info("https://www.youtube.com/feed/trending", download=False)
        results = _flat_entries(info)
        if results:
            return results
    except Exception:
        log.exception("Tendances YouTube indisponibles, repli sur une recherche générique")
    return search("musique populaire", limit)


# ----------------------------------------------------------------------
# Téléchargement
# ----------------------------------------------------------------------

def target_folder(platform, media_type, base=None):
    base = base or config.DOCUMENTS_DIR
    name = platforms.platform_name(platform)
    if platform == "other":
        name = "Autres"
    return os.path.join(base, name, "Audio" if media_type == "audio" else "Vidéos")


class Reporter:
    """Regroupe l'avancement de plusieurs fichiers (vidéo + son) en une seule barre."""

    def __init__(self, emit, weights):
        self.emit = emit
        self.weights = weights
        self.parts = [(0.0, 0, 0)] * len(weights)
        self._lock = threading.Lock()

    def part(self, index, fraction, speed=None, eta=None):
        """L'image et le son arrivent en même temps : chacun avance de son côté."""
        with self._lock:
            self.parts[index] = (max(0.0, min(1.0, fraction)), speed or 0, eta or 0)
            total = sum(weight * part[0] for weight, part in zip(self.weights, self.parts))
            speed, eta = sum(part[1] for part in self.parts), max(part[2] for part in self.parts)
        self.emit("progress", {"fraction": min(0.95, total), "speed": speed or None, "eta": eta or None})


def _fetch_format(info, fmt, work_dir, name, stop, on_progress, logger):
    """Télécharge un seul format de info dans work_dir/name.<ext>. Renvoie le chemin."""
    cancelled = _cancelled_type()

    watch = {"bytes": -1, "moved": time.monotonic()}
    # Reprise d'un fichier commencé : ce qui est déjà là n'est pas compté une deuxième fois.
    seen = {"bytes": None if any(f.startswith(name + ".") for f in os.listdir(work_dir)) else 0} if os.path.isdir(work_dir) else {"bytes": 0}

    def count(done):
        before = seen["bytes"]
        if before is not None:
            budget.count(done - before if done >= before else done)
        seen["bytes"] = done

    def hook(data):
        if stop():
            raise cancelled("faxel:cancel")
        if data.get("status") in ("downloading", "finished") and data.get("downloaded_bytes"):
            count(data["downloaded_bytes"])
        if data.get("status") == "downloading":
            total = data.get("total_bytes") or data.get("total_bytes_estimate") or 0
            done = data.get("downloaded_bytes") or 0
            now = time.monotonic()
            if done > watch["bytes"]:
                watch["bytes"] = done
                watch["moved"] = now
            elif now - watch["moved"] > STALL_SECONDS:
                raise cancelled("faxel:stalled")
            fraction = (done / total) if total else 0.0
            if not total and data.get("fragment_count"):
                fraction = (data.get("fragment_index") or 0) / data["fragment_count"]
            on_progress(fraction, data.get("speed"), data.get("eta"))

    options = base_options(logger)
    options.update({
        "format": str(fmt.get("format_id") or "best"),
        "outtmpl": {"default": os.path.join(work_dir, name + ".%(ext)s")},
        "progress_hooks": [hook],
        "paths": {"home": work_dir, "temp": work_dir},
    })
    single = copy.deepcopy(info)
    # extract_info a déjà recopié en haut du dict les champs du format choisi
    # automatiquement : on les retire tous pour ne garder que ceux de fmt.
    format_keys = set()
    for entry in info.get("formats") or []:
        if isinstance(entry, dict):
            format_keys.update(entry)
    format_keys.discard("formats")
    for key in format_keys | {"requested_formats", "requested_downloads", "requested_subtitles",
                              "__files_to_move", "filepath", "_filename", "filename", "format",
                              "format_note"}:
        single.pop(key, None)
    single.update(copy.deepcopy(fmt))
    single["format_id"] = fmt.get("format_id")
    if not single.get("ext"):
        single["ext"] = "m4a" if (not formats.has_video(fmt)) else "mp4"

    with _new_ydl(options) as ydl:
        expected = ydl.prepare_filename(single)
        if _fast(ydl, single, expected, stop, on_progress, watch):
            return expected
        ydl.process_info(single)
    path = single.get("filepath") or expected
    if not os.path.isfile(path):
        # Certains téléchargeurs changent l'extension : on prend le fichier produit.
        produced = [os.path.join(work_dir, f) for f in os.listdir(work_dir)
                    if f.startswith(name + ".") and not f.endswith((".part", ".ytdl"))]
        if not produced:
            raise FaxelError("Le fichier téléchargé est introuvable.")
        path = max(produced, key=os.path.getmtime)
    on_progress(1.0, None, 0)
    return path


def _fast(ydl, fmt, target, stop, on_progress, watch):
    """Plusieurs connexions pour un fichier d'un seul tenant. False : yt-dlp s'en charge, comme avant."""
    url = str(fmt.get("url") or "")
    if (not url.startswith(("http://", "https://")) or str(fmt.get("protocol") or "https") not in ("http", "https")
            or fmt.get("fragments") or os.path.exists(target) or os.path.exists(target + ".part")):
        return False
    from yt_dlp.networking import Request
    headers = {k: v for k, v in (fmt.get("http_headers") or {}).items() if k.lower() != "range"}
    headers["Accept-Encoding"] = "identity"
    speed = fastget.Speed()

    def get(begin, end):
        return ydl.urlopen(Request(url, headers={**headers, "Range": f"bytes={begin}-{end}"}))

    def received(done, total, new):
        budget.count(new)
        watch["bytes"], watch["moved"] = done, time.monotonic()
        rate = speed.of(done)
        on_progress(done / total, rate, (total - done) / rate if rate else None)

    def halted():
        if time.monotonic() - watch["moved"] > STALL_SECONDS:
            raise FaxelError("faxel:stalled")
        return stop()
    os.makedirs(os.path.dirname(target), exist_ok=True)
    watch["moved"] = time.monotonic()
    try:
        complete = fastget.fetch(get, target, halted, received)
    except FaxelError:
        raise
    except Exception as error:  # noqa: BLE001
        if stop():
            raise Stop() from error
        log.info("Téléchargement à plusieurs connexions abandonné (%s)", error)
        fastget.forget(target)
        return False
    if not complete and stop():
        raise Stop()                                # les morceaux reçus restent pour la reprise
    if complete:
        on_progress(1.0, None, 0)
    return complete


def _ready(path):
    """Ce MP4 se lit-il tel quel partout : index devant les données, d'un seul tenant, étiquettes lisibles par l'iPhone ?"""
    if not _moov_first(path):
        return False
    try:
        with open(path, "rb") as handle:
            head = handle.read(4 * 1024 * 1024)
        return b"moof" not in head and b"mvex" not in head and b"hev1" not in head and bool(mp4mux.probe(path).get("video"))
    except (OSError, mp4mux.Mp4Error):
        return False


def _need_room(folder, size):
    """Dit tout de suite que la place manque, au lieu d'échouer à la dernière étape."""
    try:
        free = shutil.disk_usage(folder).free
    except OSError:
        return
    if size > 1024 * 1024 and free < size:
        raise FaxelError("No space left on device")


def _together(tasks, stop):
    """Lance l'image et le son ensemble. Si l'un échoue, l'autre s'arrête aussi."""
    results, errors, halt = [None] * len(tasks), [], threading.Event()
    session = private_session.current()

    def halted():
        return halt.is_set() or stop()

    def run(index, task):
        try:
            with private_session.using(session):
                results[index] = task(halted)
        except BaseException as error:  # noqa: BLE001 — rendu à l'appelant
            if not halt.is_set():
                errors.append(error)
            halt.set()
    threads = [threading.Thread(target=run, args=item, daemon=True, name="faxel-piste") for item in enumerate(tasks)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    if stop():
        raise Stop()
    if errors:
        raise errors[0]
    return results


def _finalize_single(source, target, stop, emit):
    """MP4 complet : réécrit proprement (index au début, étiquettes lisibles par
    l'iPhone). Si la réécriture échoue, le fichier d'origine est gardé tel quel."""
    if not mp4mux.is_mp4(source):
        raise FaxelError("faxel:container")
    if _ready(source):
        shutil.move(source, target)                 # rien à réécrire : immédiat, sans deuxième copie
        return target
    emit("phase", {"phase": "processing", "label": "Finalisation de la vidéo…"})
    try:
        mp4mux.remux(source, target, progress=_finishing(emit), cancel=stop)
    except mp4mux.Cancelled:
        _discard(target)
        raise
    except mp4mux.Mp4Error:
        log.info("Réécriture MP4 impossible, fichier gardé tel quel")
        _discard(target)
        shutil.move(source, target)
        return target
    _discard(source)
    return target


def _finishing(emit):
    """La barre avance aussi pendant l'assemblage : elle paraissait bloquée sur un long film."""
    last = [0.0]

    def moved(part):
        if part - last[0] >= 0.02 or part >= 1:
            last[0] = part
            emit("progress", {"fraction": 0.95 + 0.045 * part, "speed": None, "eta": None})
    return moved


def _moov_first(path):
    """L'index (moov) est-il avant les données ? Nécessaire pour une lecture fluide."""
    try:
        with open(path, "rb") as handle:
            position = 0
            for _ in range(8):
                handle.seek(position)
                head = handle.read(16)
                if len(head) < 8:
                    return False
                size = int.from_bytes(head[:4], "big")
                kind = head[4:8]
                if kind == b"moov":
                    return True
                if kind == b"mdat":
                    return False
                if size == 1:
                    size = int.from_bytes(head[8:16], "big")
                if size < 8:
                    return False
                position += size
    except OSError:
        return False
    return False


# Clients YouTube essayés l'un après l'autre si le premier échoue (formats
# refusés en 403, déchiffrement impossible, aucun format lisible, blocage…).
# None = choix automatique de yt-dlp.
YOUTUBE_CLIENTS = [None, ["tv", "web_safari"], ["android_vr"], ["tv_simply"], ["web_embedded"], ["ios", "mweb"]]

# Dernier « client » YouTube qui a marché sur ce téléphone : essayé en premier la fois suivante.
# Sur un téléphone que YouTube bloque, l'analyse ne refait plus cinq essais d'une minute.
_LAST_GOOD_CLIENT = None


def _client_order(platform):
    if platform != "youtube":
        return [None]
    if _LAST_GOOD_CLIENT is None or _LAST_GOOD_CLIENT not in YOUTUBE_CLIENTS:
        return list(YOUTUBE_CLIENTS)
    return [_LAST_GOOD_CLIENT] + [c for c in YOUTUBE_CLIENTS if c != _LAST_GOOD_CLIENT]


def _remember_client(platform, client):
    global _LAST_GOOD_CLIENT
    if platform == "youtube":
        _LAST_GOOD_CLIENT = client


def _playable_formats(info):
    """Formats réellement lisibles (sans les planches d'images « storyboard »)."""
    found = []
    for fmt in (info or {}).get("formats") or []:
        if fmt.get("ext") == "mhtml" or str(fmt.get("format_id", "")).startswith("sb"):
            continue
        if fmt.get("vcodec", "none") == "none" and fmt.get("acodec", "none") == "none" and not fmt.get("url"):
            continue
        found.append(fmt)
    return found

# Échecs pour lesquels un autre client (YouTube) ou une autre méthode
# (TikTok) a une vraie chance de réussir.
# Erreurs où le compte connecté n'y est pour rien.
NOT_THE_ACCOUNT = {"cancelled", "network", "timeout", "rate_limit", "server", "live", "unsupported", "stalled"}

ALTERNATIVE_CATEGORIES = {"js_runtime", "forbidden", "format", "parse", "stalled", "server", "unknown",
                          "mux", "auth", "impersonate", "crash"}

# Pas un seul octet reçu pendant ce délai : le téléchargement est bloqué.
STALL_SECONDS = 45


EXTRACT_TIMEOUT = 60


def _with_timeout(work, timeout, stop=None):
    """Lance work() dans un fil à part ; au-delà de timeout secondes sans réponse,
    on abandonne (le nouvel essai passe par une autre méthode) au lieu d'attendre sans fin."""
    box = {}
    session = private_session.current()             # un onglet privé garde ses propres connexions dans ce fil aussi

    def run():
        try:
            with private_session.using(session):
                box["value"] = work()
        except BaseException as error:  # noqa: BLE001 — renvoyée telle quelle
            box["error"] = error

    thread = threading.Thread(target=run, name="faxel-extract", daemon=True)
    thread.start()
    deadline = time.monotonic() + timeout
    while thread.is_alive():
        if stop is not None and stop():
            raise Stop()
        if time.monotonic() > deadline:
            raise FaxelError("faxel:stalled")
        thread.join(0.3)
    if "error" in box:
        raise box["error"]
    return box.get("value")


def _save_subtitles(info, languages, base, logger, stop):
    """Range les sous-titres demandés à côté de la vidéo (« titre.fr.srt »). Un échec ne fait pas perdre la vidéo."""
    saved = []
    deadline = time.monotonic() + 40
    for code in list(languages)[:20]:
        tracks = (info.get("subtitles") or {}).get(code) or (info.get("automatic_captions") or {}).get(code) or []
        track = next((t for ext in ("srt", "vtt") for t in tracks if t.get("ext") == ext), None)
        if track is None or stop() or time.monotonic() > deadline:
            continue
        safe = "".join(c for c in str(code) if c.isalnum() or c in "-_")[:24]
        target = f"{base}.{safe}.{track['ext']}"
        try:
            if track.get("data") is not None:
                with open(target, "w", encoding="utf-8", newline="") as handle:
                    handle.write(track["data"])
            else:
                wanted = copy.copy(track)
                if wanted.get("http_headers") is None:
                    wanted["http_headers"] = info.get("http_headers")

                def receive(target=target, wanted=wanted):
                    with _new_ydl({**base_options(logger), "retries": 1, "socket_timeout": 10}) as ydl:
                        ydl.dl(target, wanted, subtitle=True)
                # Un serveur de sous-titres muet retenait la vidéo, déjà complète, à la dernière étape.
                _with_timeout(receive, max(1, deadline - time.monotonic()), stop)
            if os.path.isfile(target) and os.path.getsize(target):
                saved.append(target)
        except Exception as error:  # noqa: BLE001
            log.info("Sous-titres %s non reçus : %s", code, error)
            _discard(target)
    return saved


def _extract(url, settings, logger, client=None, stop=None, subtitles=False, voice=""):
    options = base_options(logger, settings)
    if subtitles:
        options["writesubtitles"] = True
    if client:
        options["extractor_args"] = {"youtube": {"player_client": list(client)}}

    def read(language):
        def work():
            with _new_ydl({**options, "http_headers": voices.headers(language)} if language else options) as ydl:
                return ydl.extract_info(url, download=False)
        return _read_page(platforms.detect_platform(url), options, lambda: _with_timeout(work, EXTRACT_TIMEOUT, stop))

    info = _in_right_voice(platforms.detect_platform(url), voice, read)
    if (info is not None and platforms.detect_platform(url) == "youtube"
            and info.get("_type") not in ("playlist", "multi_video")
            and not _playable_formats(info) and not info.get("url")):
        raise FaxelError("faxel:ytnoformats")
    return info


def _clear(folder):
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder, exist_ok=True)


def _discard(path):
    try:
        os.remove(path)
    except OSError:
        pass


def _verify(target, media_type, mode):
    """Vérifie que le fichier final se lit (pistes présentes, index valide)."""
    if not mp4mux.is_mp4(target):
        return
    try:
        details = mp4mux.probe(target)
    except mp4mux.Mp4Error as error:
        _discard(target)
        raise FaxelError(f"mp4mux : fichier final illisible ({error})") from error
    if media_type == "video" and mode in ("merge", "single") and not details.get("video"):
        _discard(target)
        raise FaxelError("mp4mux : piste vidéo absente du fichier final")
    if mode in ("merge", "audio", "extract_audio") and not details.get("audio"):
        _discard(target)
        raise FaxelError("mp4mux : piste audio absente du fichier final")


def download(job, emit, stop, history=None):
    """
    Télécharge job (dict : url, media_type, quality, platform, id) et renvoie
    {"items": [ {title, filepath, files, photos, ...} ]}.
    emit(type, données) : "phase", "progress", "name". stop() : vrai si on doit s'arrêter.

    YouTube : si un essai échoue, on recommence avec d'autres « clients »
    YouTube. TikTok : si yt-dlp échoue, on lit la vidéo directement sur la
    page publique.
    """
    settings = config.get_settings()
    url = job["url"].strip()
    if platforms.is_protected(url):
        raise FaxelError("faxel:protected")
    work_dir = os.path.join(config.WORK_DIR, job["id"])
    os.makedirs(work_dir, exist_ok=True)

    emit("phase", {"phase": "starting", "label": "Analyse du lien…"})

    # --- Publication photo TikTok ------------------------------------------------
    real_url, post = _photo_post(url)
    if post is not None:
        return _download_photo(job, emit, stop, history, real_url, post, settings)

    _apply_codec_settings()
    platform = platforms.detect_platform(real_url)
    clients = _client_order(platform)
    last_error = None
    category = None
    low_quality = False
    for attempt, client in enumerate(clients):
        if stop():
            raise Stop()
        if attempt:
            log.info("Nouvel essai avec les clients YouTube %s", client)
            _clear(work_dir)
            emit("phase", {"phase": "starting", "label": "Nouvel essai…"})
        try:
            result = _download_once(job, emit, stop, history, real_url, settings, work_dir, client,
                                    want_better=platform == "youtube" and attempt < len(clients) - 1)
            _remember_client(platform, client)
            return result
        except LowQuality:
            # YouTube n'a proposé qu'une petite qualité à ce « client » : on en essaie un autre.
            low_quality = True
            continue
        except Stop:
            raise
        except Exception as error:  # noqa: BLE001 — classé ci-dessous
            if stop():
                raise Stop()
            last_error = error
            category = explain(error, platform)[1]
            log.info("Essai %d échoué (%s) : %s", attempt + 1, category, error)
            if category not in ALTERNATIVE_CATEGORIES:
                break

    if low_quality:
        # Aucun client n'a fait mieux : on prend quand même la meilleure qualité disponible.
        _clear(work_dir)
        return _download_once(job, emit, stop, history, real_url, settings, work_dir, None)

    if category == "mux" and job.get("media_type", "video") == "video":
        try:
            _clear(work_dir)
            return _download_once(job, emit, stop, history, real_url, settings, work_dir, None, whole=True)
        except Stop:
            raise
        except Exception:  # noqa: BLE001 — on garde la première erreur
            log.info("Pas de version déjà assemblée", exc_info=True)
            if stop():
                raise Stop()

    # Lien direct vers un fichier vidéo / audio (hébergeur quelconque) refusé ou non reconnu : lecture directe.
    if platform == "other" and looks_like_media_url(real_url) and \
            category in ALTERNATIVE_CATEGORIES | {"unavailable", "unsupported"}:
        try:
            _clear(work_dir)
            return _download_direct_file(job, emit, stop, history, real_url, settings, work_dir)
        except Stop:
            raise
        except Exception:  # noqa: BLE001 — on garde l'erreur de yt-dlp
            log.exception("Téléchargement direct impossible")
            if stop():
                raise Stop()

    if platform == "tiktok" and category in ALTERNATIVE_CATEGORIES | {"unavailable", "unsupported"}:
        try:
            _clear(work_dir)
            return _download_tiktok_direct(job, emit, stop, history, real_url, settings, work_dir)
        except Stop:
            raise
        except Exception:  # noqa: BLE001 — on garde l'erreur de yt-dlp, plus parlante
            log.exception("Lecture directe TikTok impossible")
            if stop():
                raise Stop()
    raise last_error


MEDIA_EXTENSIONS = (".mp4", ".mkv", ".webm", ".mov", ".m4v", ".avi", ".ts", ".mp3", ".m4a", ".aac", ".flac", ".ogg", ".wav")
_BROWSER_UA = ("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 "
               "(KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1")


def looks_like_media_url(url):
    """Le lien pointe-t-il directement vers un fichier vidéo / audio (extension dans le chemin ou le lien) ?"""
    try:
        parsed = urllib.parse.urlparse(url)
    except ValueError:
        return False
    if parsed.scheme not in ("http", "https"):
        return False
    path = urllib.parse.unquote(parsed.path).lower()
    return path.endswith(MEDIA_EXTENSIONS) or any(ext + "?" in path or ext + "&" in path for ext in MEDIA_EXTENSIONS)


def _direct_name(url, content_type=""):
    """(titre, extension) d'un lien direct : « /v/L_Impasse_1993.mkv.mp4 » → titre « L Impasse 1993 »."""
    path = urllib.parse.unquote(urllib.parse.urlparse(url).path)
    name = os.path.basename(path.rstrip("/")) or "video"
    stem, ext = os.path.splitext(name)
    ext = ext.lower()
    # Les hébergeurs ajoutent souvent « .mp4 » après « .mkv » : on garde la première extension connue.
    inner = os.path.splitext(stem)[1].lower()
    if ext in MEDIA_EXTENSIONS and inner in MEDIA_EXTENSIONS:
        stem = os.path.splitext(stem)[0]
        ext = ".mp4" if ext == ".mp4" else inner
    if ext not in MEDIA_EXTENSIONS:
        stem = name
        ext = ".mp3" if "audio" in content_type else ".mp4"
    title = stem.replace("_", " ").replace(".", " ").strip() or "Vidéo"
    return title, ext


def _direct_headers(url, variant):
    origin = "{0.scheme}://{0.netloc}/".format(urllib.parse.urlparse(url))
    headers = {"User-Agent": _BROWSER_UA, "Accept": "*/*", "Accept-Language": "fr-FR,fr;q=0.9,en;q=0.8"}
    if variant == 0:
        headers["Referer"] = origin
    elif variant == 1:
        headers["Referer"] = origin
        headers["Range"] = "bytes=0-"
    return headers   # variante 2 : sans Referer


def _download_direct_file(job, emit, stop, history, url, settings, work_dir):
    """Lien direct vers un fichier : téléchargé sans yt-dlp, avec des en-têtes de navigateur (certains
    hébergeurs refusent en 403 sans Referer ou User-Agent)."""
    from faxel.core import net
    media_type = job.get("media_type", "video")
    emit("phase", {"phase": "starting", "label": "Analyse du lien…"})
    response = None
    last_error = None
    for variant in range(3):
        if stop():
            raise Stop()
        try:
            request = urllib.request.Request(url, headers=_direct_headers(url, variant))
            response = urllib.request.urlopen(request, timeout=30, context=net.ssl_context())
            break
        except Exception as error:  # noqa: BLE001 — variante suivante
            last_error = error
    if response is None:
        raise FaxelError(f"HTTP Error 403: Forbidden ({last_error})")
    content_type = (response.headers.get("Content-Type") or "").lower()
    if "text/html" in content_type:
        response.close()
        raise FaxelError("Ce lien ne correspond pas à une vidéo prise en charge.")
    title, ext = _direct_name(response.geturl() or url, content_type)
    if media_type == "audio" and ext not in (".mp3", ".m4a", ".aac", ".flac", ".ogg", ".wav"):
        response.close()
        raise FaxelError("Ce lien ne contient pas de piste audio séparée.")
    video_id = "direct-" + hashlib.sha1(url.split("?")[0].encode("utf-8")).hexdigest()[:16]
    if settings.get("skip_duplicates") and history is not None and not job.get("force"):
        if history.find_duplicate(media_type, url=url, video_id=video_id):
            response.close()
            raise FaxelError("faxel:duplicate")
    folder = target_folder("other", media_type)
    os.makedirs(folder, exist_ok=True)
    stem = naming.unique_stem(folder, naming.safe_stem(title, None))
    emit("name", {"title": title, "stem": stem, "id": video_id, "platform": "other", "thumbnail": None})
    emit("phase", {"phase": "downloading", "label": "Téléchargement…"})
    total = int(response.headers.get("Content-Length") or 0)
    source = os.path.join(work_dir, "direct" + ext)
    target = os.path.join(folder, stem + ext)
    received = 0
    started = time.time()
    try:
        with open(source, "wb") as out:
            while True:
                if stop():
                    raise Stop()
                chunk = response.read(256 * 1024)
                if not chunk:
                    break
                out.write(chunk)
                received += len(chunk)
                budget.count(len(chunk))
                if total:
                    elapsed = max(0.5, time.time() - started)
                    speed = received / elapsed
                    emit("progress", {"fraction": min(0.97, received / total), "speed": speed,
                                      "eta": (total - received) / speed if speed else None})
        if received < 100 * 1024:
            raise FaxelError("Ce lien ne correspond pas à une vidéo prise en charge.")
        shutil.move(source, target)
    except BaseException:
        _discard(target)
        raise
    finally:
        response.close()
        naming.release_stem(folder, stem)
    shutil.rmtree(work_dir, ignore_errors=True)
    item = {
        "title": title, "filepath": target, "files": [target], "photos": [],
        "media_type": media_type, "quality": formats.BEST, "platform": "other",
        "video_id": video_id, "url": url, "thumbnail": None, "duration": None, "height": None,
        "uploader": None, "filesize": os.path.getsize(target),
        "label": ext.lstrip(".").upper(),
    }
    emit("progress", {"fraction": 1.0, "speed": None, "eta": 0})
    return {"items": [item], "warnings": []}


class LowQuality(Exception):
    """Qualité nettement inférieure à celle demandée (YouTube) : un autre client fera mieux."""


def _download_once(job, emit, stop, history, real_url, settings, work_dir, client=None, want_better=False, whole=False):
    media_type = job.get("media_type", "video")
    quality = job.get("quality") or formats.BEST
    # Choix faits dans la fenêtre de téléchargement : codec, flux précis, langue du son, sous-titres.
    wishes = job.get("options") if isinstance(job.get("options"), dict) else {}

    logger = _Logger()
    voice = voices.wanted(settings, wishes)
    info = _cached_info(real_url) if client is None else None
    if info is not None and info.get("cinevo_voice", voice or "original") != (voice or "original"):
        info = None                 # analysée avec une autre voix que celle demandée maintenant
    if info is not None:
        log.info("Infos de l'analyse réutilisées pour %s", real_url)
        _forget_info(real_url)  # en cas d'échec, le nouvel essai relira la page
    else:
        info = _extract(real_url, settings, logger, client, voice=voice, **({"subtitles": True} if wishes.get("subtitles") else {}))
    if stop():
        raise Stop()
    if info is None:
        raise FaxelError("Aucune vidéo trouvée à cette adresse.")
    if info.get("_type") in ("playlist", "multi_video"):
        entries = [e for e in info.get("entries") or [] if isinstance(e, dict)]
        if not entries:
            raise FaxelError("Aucune vidéo trouvée à cette adresse.")
        info = entries[0]
    if info.get("is_live") or info.get("live_status") in ("is_live", "is_upcoming"):
        raise FaxelError("faxel:live")

    platform = platforms.detect_platform(info.get("webpage_url") or real_url)
    video_id = info.get("id")
    if settings.get("skip_duplicates") and history is not None and not job.get("force"):
        if history.find_duplicate(media_type, url=real_url, video_id=video_id):
            raise FaxelError("faxel:duplicate")

    # Langue du son : celle choisie dans les Réglages, sinon la voix d'origine de la vidéo
    # (jamais un doublage automatique comme les traductions Meta AI de Facebook).
    audio_lang = wishes.get("audio") or settings.get("audio_language") or "original"
    original_lang = info.get("language")
    offered = info.get("formats") or [info]
    if whole:                       # l'assemblage a échoué : une version où l'image et le son sont déjà ensemble
        offered = [f for f in offered if isinstance(f, dict) and formats.has_video(f) and formats.has_audio(f)]
        if not offered:
            raise FaxelError("faxel:noformat")
    plan = formats.choose(offered, media_type, quality, original_lang=original_lang, audio_lang=audio_lang,
                          codec=wishes.get("codec"), stream=wishes.get("stream"))
    if plan is None:
        # Aucun format « iPhone » : on tente un fichier complet tel quel (WebM…) plutôt que d'échouer.
        plan = formats.choose(offered, media_type, quality, relaxed=True,
                              original_lang=original_lang, audio_lang=audio_lang)
        if plan is not None:
            log.info("Format hors liste utilisé : %s", (plan.get("video") or plan.get("audio") or {}).get("format_id"))
    if plan is None:
        raise FaxelError("faxel:noformat")
    if want_better and media_type == "video" and plan.get("video"):
        wanted = formats.height_from_quality(quality) or 1080
        got = formats.height_of(plan["video"])
        if got and got < min(wanted, 720):
            log.info("Qualité %sp seulement (client %s) : essai d'un autre client", got, client)
            raise LowQuality()

    title = naming.clean_title(info, settings.get("clean_titles"), platform_name=platforms.platform_name(platform))
    folder = target_folder(platform, media_type)
    os.makedirs(folder, exist_ok=True)
    stem = job.get("stem")
    if not stem or not naming.stem_taken(folder, stem):
        stem = naming.unique_stem(folder, naming.safe_stem(title, None),
                                  quality if media_type == "video" else None)
    emit("name", {"title": title, "stem": stem, "id": video_id, "platform": platform,
                  "thumbnail": _thumbnail(info)})

    parts = [(key, plan[key]) for key in ("video", "audio") if plan.get(key)]
    sizes = [max(1.0, formats.estimated_size(fmt, info.get("duration"))) for _key, fmt in parts]
    total = sum(sizes)
    weights = [0.95 * size / total for size in sizes]
    reporter = Reporter(emit, weights)
    emit("phase", {"phase": "downloading", "label": "Téléchargement…"})

    files = {}
    mode = plan["mode"]
    target = None
    try:
        # Les fichiers reçus, puis le fichier final à côté : il faut la place des deux.
        known = sum(size for size in sizes if size > 1.0)
        _need_room(folder, known * (2 if mode == "merge" else 1.1))

        def piste(index, key, fmt):
            return lambda halted: _fetch_format(info, fmt, work_dir, key, halted,
                                                lambda fraction, speed, eta: reporter.part(index, fraction, speed, eta), logger)
        got = _together([piste(index, key, fmt) for index, (key, fmt) in enumerate(parts)], stop)
        files = {key: path for (key, _fmt), path in zip(parts, got)}

        if stop():
            raise Stop()
        emit("phase", {"phase": "processing", "label": "Assemblage…"})
        emit("progress", {"fraction": 0.95, "speed": None, "eta": None})
        if mode == "merge":
            _need_room(folder, sum(os.path.getsize(path) for path in files.values()))
        if mode == "merge":
            for key in ("video", "audio"):
                if not mp4mux.is_mp4(files[key]):
                    raise FaxelError("faxel:container")
            target = os.path.join(folder, stem + ".mp4")
            mp4mux.merge(files["video"], files["audio"], target, progress=_finishing(emit), cancel=stop)
        elif mode == "single" and plan.get("raw") and not mp4mux.is_mp4(files["video"]):
            # Fichier gardé dans son format d'origine (WebM, MKV…) : lisible par Faxel sur Android et sur iPhone récent.
            ext = os.path.splitext(files["video"])[1] or ".mp4"
            target = os.path.join(folder, stem + ext)
            shutil.move(files["video"], target)
        elif mode == "single":
            target = _finalize_single(files["video"], os.path.join(folder, stem + ".mp4"), stop, emit)
        elif mode == "audio":
            source = files["audio"]
            if mp4mux.is_mp4(source):
                target = os.path.join(folder, stem + ".m4a")
                mp4mux.remux(source, target, kinds=("soun",), cancel=stop)
            else:
                ext = os.path.splitext(source)[1] or ".m4a"
                target = os.path.join(folder, stem + ext)
                shutil.move(source, target)
        else:  # extract_audio
            if not mp4mux.is_mp4(files["video"]):
                raise FaxelError("faxel:container")
            target = os.path.join(folder, stem + ".m4a")
            mp4mux.remux(files["video"], target, kinds=("soun",), cancel=stop)
        _verify(target, media_type, mode)
    except mp4mux.Cancelled:
        if target:
            _discard(target)
        raise Stop()
    except mp4mux.Mp4Error as error:
        if target:
            _discard(target)
        raise FaxelError(f"mp4mux : {error}") from error
    finally:
        naming.release_stem(folder, stem)

    if wishes.get("subtitles") and media_type == "video":
        _save_subtitles(info, wishes["subtitles"], os.path.splitext(target)[0], logger, stop)
    shutil.rmtree(work_dir, ignore_errors=True)
    chosen = plan.get("video") or {}
    item = {
        "title": title, "filepath": target, "files": [target], "photos": [],
        "media_type": media_type, "quality": quality, "platform": platform,
        "video_id": video_id, "url": real_url, "thumbnail": _thumbnail(info),
        "duration": info.get("duration"), "height": chosen.get("height"),
        "uploader": info.get("uploader") or info.get("channel") or "",
        "filesize": os.path.getsize(target),
        "label": ("M4A" if media_type == "audio" else
                  (f"{chosen.get('height')}p" if chosen.get("height") else "MP4")),
    }
    emit("progress", {"fraction": 1.0, "speed": None, "eta": 0})
    return {"items": [item], "warnings": logger.warnings[-3:]}


def _download_tiktok_direct(job, emit, stop, history, url, settings, work_dir):
    """Vidéo TikTok sans yt-dlp : lue sur la page publique, puis téléchargée directement."""
    media_type = job.get("media_type", "video")
    emit("phase", {"phase": "starting", "label": "Analyse du lien…"})
    real_url, video, client = tiktok_photo.load_video(url)
    if stop():
        raise Stop()
    if not video.get("urls"):
        raise FaxelError("Ce lien ne correspond pas à une vidéo prise en charge.")
    video_id = video["id"]
    if settings.get("skip_duplicates") and history is not None and not job.get("force"):
        if history.find_duplicate(media_type, url=real_url, video_id=video_id):
            raise FaxelError("faxel:duplicate")
    title = naming.clean_title({"title": video["desc"], "uploader": video["uploader"], "id": video_id},
                               settings.get("clean_titles"))
    if not video["desc"]:
        title = f"TikTok de @{video['handle']}" if video["handle"] else f"TikTok {video_id}"
    folder = target_folder("tiktok", media_type)
    os.makedirs(folder, exist_ok=True)
    stem = naming.unique_stem(folder, naming.safe_stem(title, None))
    emit("name", {"title": title, "stem": stem, "id": video_id, "platform": "tiktok",
                  "thumbnail": video.get("thumbnail")})
    emit("phase", {"phase": "downloading", "label": "Téléchargement…"})
    source = os.path.join(work_dir, "tiktok.mp4")
    target = None
    try:
        failure = None
        for link in video["urls"][:6]:
            try:
                client.download(link, source, headers=tiktok_photo.MEDIA_HEADERS,
                                progress=lambda f: emit("progress", {"fraction": min(0.95, f * 0.95),
                                                                     "speed": None, "eta": None}),
                                cancel=stop)
                budget.count(os.path.getsize(source) if os.path.isfile(source) else 0)
                failure = None
                break
            except tiktok_photo.PhotoError as error:
                if "faxel:cancel" in str(error):
                    raise Stop()
                failure = error
        if failure is not None:
            raise failure
        emit("phase", {"phase": "processing", "label": "Assemblage…"})
        if media_type == "audio":
            target = os.path.join(folder, stem + ".m4a")
            mp4mux.remux(source, target, kinds=("soun",), cancel=stop)
            mode = "audio"
        else:
            target = _finalize_single(source, os.path.join(folder, stem + ".mp4"), stop, emit)
            mode = "single"
        _verify(target, media_type, mode)
    except mp4mux.Cancelled:
        if target:
            _discard(target)
        raise Stop()
    except mp4mux.Mp4Error as error:
        if target:
            _discard(target)
        raise FaxelError(f"mp4mux : {error}") from error
    finally:
        naming.release_stem(folder, stem)
    shutil.rmtree(work_dir, ignore_errors=True)
    item = {
        "title": title, "filepath": target, "files": [target], "photos": [],
        "media_type": media_type, "quality": formats.BEST, "platform": "tiktok",
        "video_id": video_id, "url": real_url, "thumbnail": video.get("thumbnail"),
        "duration": video.get("duration"), "height": None, "uploader": video["uploader"],
        "filesize": os.path.getsize(target), "label": "M4A" if media_type == "audio" else "MP4",
    }
    emit("progress", {"fraction": 1.0, "speed": None, "eta": 0})
    return {"items": [item], "warnings": []}


def _download_photo(job, emit, stop, history, url, post, settings):
    media_type = job.get("media_type", "video")
    video_id = post["id"]
    if settings.get("skip_duplicates") and history is not None and not job.get("force"):
        if history.find_duplicate(media_type, url=url, video_id=video_id):
            raise FaxelError("faxel:duplicate")
    title = naming.clean_title({"title": post["desc"], "uploader": post["uploader"], "id": video_id},
                               settings.get("clean_titles"))
    if not post["desc"]:
        title = f"Photos de @{post['handle']}" if post["handle"] else f"Photos TikTok {video_id}"
    folder = target_folder("tiktok", media_type)
    os.makedirs(folder, exist_ok=True)
    stem = naming.unique_stem(folder, naming.safe_stem(title, None))
    thumbnail = post["images"][0]["url"] if post["images"] else None
    emit("name", {"title": title, "stem": stem, "id": video_id, "platform": "tiktok", "thumbnail": thumbnail})
    emit("phase", {"phase": "downloading", "label": "Téléchargement des photos…"
                   if media_type == "video" else "Téléchargement de la musique…"})
    try:
        result = tiktok_photo.download(
            post, folder, stem, media_type,
            progress=lambda f: emit("progress", {"fraction": min(0.99, f), "speed": None, "eta": None}),
            cancel=stop,
        )
        budget.count(sum(os.path.getsize(p) for p in result["files"] if os.path.isfile(p)))
    except tiktok_photo.PhotoError as error:
        if "faxel:cancel" in str(error):
            raise Stop()
        raise
    finally:
        naming.release_stem(folder, stem)
    item = {
        "title": title, "filepath": result["main"], "files": result["files"], "photos": result["photos"],
        "media_type": media_type, "quality": formats.BEST, "platform": "tiktok", "video_id": video_id,
        "url": url, "thumbnail": thumbnail, "duration": post.get("music_duration"), "height": None,
        "uploader": post["uploader"], "label": result["label"],
        "filesize": sum(os.path.getsize(p) for p in result["files"] if os.path.isfile(p)),
    }
    emit("progress", {"fraction": 1.0, "speed": None, "eta": 0})
    return {"items": [item], "warnings": []}


def explain(error, platform=None):
    if isinstance(error, Stop):
        return ("Arrêté.", "cancelled")
    return errors.explain(error, platform)
