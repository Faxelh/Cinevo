"""La voix d'une vidéo : reconnaître la voix d'origine et demander la bonne au site.

Facebook et Instagram doublent des vidéos tout seuls (« Traductions Meta AI ») et choisissent la voix d'après la langue
du visiteur. Le moteur se présentait en anglais : une vidéo française pouvait arriver doublée. On se présente donc dans la
langue voulue : celle de la vidéo pour garder la voix d'origine, ou celle choisie par la personne pour avoir le doublage.
"""

import logging
import re
import threading

log = logging.getLogger("faxel.voix")
META = ("facebook", "instagram", "threads")
# Langues proposées pour demander un doublage à Facebook et Instagram.
OFFERED = ("fr", "en", "es", "pt", "de", "it", "ar", "hi")
COUNTRY = {"fr": "FR", "en": "US", "es": "ES", "pt": "BR", "de": "DE", "it": "IT", "ar": "AR", "hi": "IN", "ru": "RU", "ja": "JP", "ko": "KR", "zh": "CN"}

_WORDS = {
    "fr": "le la les des une est dans pour que qui avec sur pas vous nous je tu il elle mon ma mes votre suivant suivante c'est j'ai ça au aux du et ou où "
          "mais très plus tout tous fait faire être quand comment pourquoi première premier bonjour merci profond chez ne se ce cette son sa ses leur notre",
    "en": "the and is are you your with for this that what when how why my me we they have has not from about be of to in on it at was will just like",
    "es": "el los las una es por para que con no se lo como más pero su tu yo muy esto esta cuando porque hola gracias del al mi todo qué cómo",
    "pt": "o os as uma é para que com não se como mais mas seu você muito isso esta quando porque olá obrigado do da em um meu minha tudo são",
    "de": "der die das und ist nicht ein eine mit für auf ich du wir sie was wie warum wenn aber auch mein dein von zu im den dem sehr",
    "it": "il lo gli una è per che con non si come più ma suo tu io molto questo questa quando perché ciao grazie del della mio tutto sono di",
}
_WORDS = {code: frozenset(words.split()) for code, words in _WORDS.items()}
_SCRIPTS = (("ar", r"[\u0600-\u06ff]"), ("hi", r"[\u0900-\u097f]"), ("ru", r"[\u0400-\u04ff]"), ("ko", r"[\uac00-\ud7af]"),
            ("ja", r"[\u3040-\u30ff]"), ("zh", r"[\u4e00-\u9fff]"))


def short(code):
    """« fr_FR », « fr-FR » → « fr » ; vide si ce n'est pas une langue."""
    code = re.split(r"[-_]", str(code or "").strip().lower())[0]
    return code if re.fullmatch(r"[a-z]{2,3}", code) and code not in ("und", "mul", "zxx", "mis") else ""


def guess(text):
    """Langue d'un titre ou d'une légende, ou vide si rien n'est assez net."""
    text = re.sub(r"https?://\S+|[#@]\w+", " ", str(text or "").lower().replace("’", "'"))
    letters = len(re.findall(r"[^\W\d_]", text))
    if not letters:
        return ""
    for code, pattern in _SCRIPTS:
        if len(re.findall(pattern, text)) > letters * 0.4:
            return code
    words = re.findall(r"[^\W\d_]+(?:'[^\W\d_]*)?", text)
    parts = [p for word in words for p in {word, *word.split("'")} if p]
    scores = sorted(((sum(1 for p in parts if p in known), code) for code, known in _WORDS.items()), reverse=True)
    return scores[0][1] if scores[0][0] >= 2 and scores[0][0] > scores[1][0] else ""


def spoken(info):
    """La langue parlée dans la vidéo : dite par le site, sinon lue dans les sous-titres automatiques, la légende ou le nom."""
    known = short(info.get("language"))
    if known:
        return known
    # Les sous-titres automatiques du site sont écrits dans la langue parlée quand il n'y en a qu'une.
    automatic = {short(code) for code in info.get("automatic_captions") or {}} - {""}
    if len(automatic) == 1:
        return automatic.pop()
    return guess(info.get("description")) or guess(" ".join(str(info.get(key) or "") for key in ("title", "uploader", "description")))


def app_language():
    from . import i18n
    try:
        return short(i18n.current()) or "fr"
    except Exception:  # noqa: BLE001
        return "fr"


def wanted(settings, wishes=None):
    """Langue choisie par la personne, ou vide pour la voix d'origine."""
    code = (wishes or {}).get("audio") or settings.get("audio_language") or "original"
    return "" if code in ("original", "auto", "system") else short(code)


def headers(code):
    """Comment se présenter au site pour recevoir cette voix."""
    if not code:
        return {}
    place = f"{code}-{COUNTRY[code]}," if code in COUNTRY else ""
    return {"Accept-Language": f"{place}{code};q=0.9" if place else code}


# -- étiquettes que le moteur ne garde pas ------------------------------------------

_DUBBED = re.compile(r"dub|translat|alternat", re.I)
_ORIGINAL = re.compile(r"original|\bmain\b", re.I)
_patched = threading.Event()


def _local(tag):
    return str(tag).rpartition("}")[2]


def label_tracks(document, found):
    """Reporte sur les pistes son ce que le manifeste dit d'elles (rôle, libellé, langue)."""
    tracks, order = {}, 0
    for group in document.iter():
        if _local(group.tag) != "AdaptationSet":
            continue
        words = " ".join(str(v) for node in group for v in (*node.attrib.values(), node.text or "")
                         if _local(node.tag) in ("Role", "Label", "Accessibility", "SupplementalProperty", "EssentialProperty"))
        sound = False
        for node in group:
            if _local(node.tag) == "Representation" and ("audio" in str(node.get("mimeType") or group.get("mimeType") or "")
                                                        or group.get("contentType") == "audio"):
                sound = True
                text = " ".join([words, str(node.get("FBEncodingTag") or ""), str(node.get("FBAudioTrackType") or "")])
                tracks[str(node.get("id"))] = (order, text, short(node.get("lang") or group.get("lang")))
        order += sound
    if order < 2:
        return found
    for fmt in found:
        known = tracks.get(str(fmt.get("format_id")))
        if not known or fmt.get("vcodec") not in (None, "none"):
            continue
        place, text, lang = known
        kind = "dubbed" if _DUBBED.search(text) else "original" if _ORIGINAL.search(text) else ""
        fmt["format_note"] = " ".join(part for part in (fmt.get("format_note"), kind) if part)
        fmt["language"] = lang or fmt.get("language")
        # Sans aucune indication, la première piste du site passe avant les autres (et non la plus lourde).
        if fmt.get("language_preference") is None:
            fmt["language_preference"] = -place
    log.info("Pistes son du site : %s", [(place, lang, text[:80]) for place, text, lang in tracks.values()])
    return found


def prepare():
    """Facebook : garde le rôle des pistes son, que l'outil de lecture du manifeste laisse tomber. Une seule fois."""
    if _patched.is_set():
        return
    try:
        from yt_dlp.extractor.facebook import FacebookIE
        original = FacebookIE._parse_mpd_formats

        def parse(self, document, *args, **kwargs):
            found = original(self, document, *args, **kwargs)
            try:
                return label_tracks(document, found)
            except Exception:  # noqa: BLE001 — une étiquette illisible ne doit jamais empêcher un téléchargement
                log.info("Étiquettes des voix illisibles", exc_info=True)
                return found
        FacebookIE._parse_mpd_formats = parse
        # Compte connecté : yt-dlp exige alors d'imiter un navigateur, ce que les téléphones ne savent pas faire, et
        # s'arrêtait net. La demande part quand même, sans l'imitation.
        page = FacebookIE._download_webpage

        def download(self, *args, **kwargs):
            kwargs.pop("require_impersonation", None)
            return page(self, *args, **kwargs)
        FacebookIE._download_webpage = download
        _patched.set()
    except Exception:  # noqa: BLE001
        log.info("Lecture des voix de Facebook non préparée", exc_info=True)
