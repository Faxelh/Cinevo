"""« Idées du moment » : quoi lancer maintenant, selon le temps libre et ce qu'on aime.

Calculé sur l'appareil avec la bibliothèque et le journal de lecture, sans réseau. Les blocs ont la même forme que
ceux d'insights.py : iPhone, Android et Windows les dessinent déjà.
"""

import datetime
import random
import re

from faxel.core import insights

TIMES = (10, 20, 30, 45, 60, 90, 120)

TEXTS = {
    "time": ("Vous avez {t}", "You have {t}", "Tienes {t}", "Du hast {t}", "У вас {t}"),
    "time_t": ("Un programme de {t} qui tient dans votre temps libre.", "A {t} programme that fits your free time.", "Un programa de {t} que cabe en tu tiempo libre.", "Ein Programm von {t}, das in deine freie Zeit passt.", "Программа на {t}, которая уложится в ваше время."),
    "left": ("encore {t}", "{t} left", "quedan {t}", "noch {t}", "осталось {t}"),
    "finish": ("Presque finis", "Almost finished", "Casi terminados", "Fast fertig", "Почти досмотрено"),
    "finish_t": ("Commencés puis laissés de côté : il ne manque que la fin.", "Started, then set aside: only the end is missing.", "Empezados y olvidados: solo falta el final.", "Angefangen und liegen gelassen: Nur das Ende fehlt.", "Начато и отложено: осталась только концовка."),
    "never": ("Jamais ouverts", "Never opened", "Nunca abiertos", "Nie geöffnet", "Ни разу не открыто"),
    "never_t": ("Vous les avez gardés, mais jamais lancés.", "You kept them but never played them.", "Los guardaste, pero nunca los pusiste.", "Du hast sie behalten, aber nie abgespielt.", "Вы их сохранили, но ни разу не включали."),
    "never_d": ("depuis {n} jours", "for {n} days", "desde hace {n} días", "seit {n} Tagen", "уже {n} дн."),
    "like": ("Parce que vous aimez {u}", "Because you like {u}", "Porque te gusta {u}", "Weil du {u} magst", "Потому что вам нравится {u}"),
    "like_t": ("Du même auteur, et vous ne l'avez pas encore lancé.", "By the same author, and not played yet.", "Del mismo autor y aún sin poner.", "Vom selben Autor und noch nicht gespielt.", "Того же автора, ещё не включали."),
    "radio": ("Votre radio du moment", "Your radio right now", "Tu radio del momento", "Dein Radio für jetzt", "Ваше радио на сейчас"),
    "radio_t": ("Des morceaux que vous aimez, mêlés à d'autres que vous avez oubliés.", "Songs you love, mixed with ones you forgot.", "Canciones que te gustan, mezcladas con otras olvidadas.", "Lieblingssongs, gemischt mit vergessenen.", "Любимые треки вперемешку с забытыми."),
    "draw": ("La pioche", "Lucky draw", "Al azar", "Glücksgriff", "Наугад"),
    "draw_t": ("Vous hésitez ? Cinevo choisit pour vous.", "Can't decide? Cinevo picks for you.", "¿Dudas? Cinevo elige por ti.", "Unentschlossen? Cinevo wählt für dich.", "Не можете выбрать? Cinevo выберет сам."),
    "empty": ("Votre bibliothèque est vide pour l'instant", "Your library is empty for now", "Tu biblioteca está vacía por ahora", "Deine Bibliothek ist noch leer", "Ваша библиотека пока пуста"),
    "empty_t": ("Téléchargez une vidéo ou un morceau : les idées arriveront toutes seules.", "Download a video or a song and ideas will show up.", "Descarga un vídeo o una canción y aparecerán ideas.", "Lade ein Video oder einen Song, dann kommen Ideen von selbst.", "Скачайте видео или трек, и идеи появятся сами."),
}
_NOBODY = {"", "inconnu", "unknown", "desconocido", "unbekannt", "na", "none"}


def _spent(lang, seconds):
    """« 1 h » plutôt que « 1 h 0 min »."""
    minutes = int(seconds // 60)
    if minutes >= 60 and minutes % 60 == 0:
        return lang.pick(insights.TEXTS["hour"], h=minutes // 60).split(" {m}")[0]
    return lang.spent(seconds)


def _added(text, now):
    """« 25/12/2026 10:05 » ou « 2026-12-25… » → nombre de jours, ou None."""
    text = str(text or "")
    try:
        if found := re.match(r"(\d{2})/(\d{2})/(\d{4})", text):
            day = datetime.date(int(found[3]), int(found[2]), int(found[1]))
        else:
            day = datetime.date.fromisoformat(text[:10])
    except ValueError:
        return None
    return max(0, (now.date() - day).days)


def _media(items, video, played, now):
    out, seen = [], set()
    for item in items or []:
        path, title = str(item.get("path") or ""), " ".join(str(item.get("title") or "").split())
        if not path or not title or path in seen:
            continue
        seen.add(path)
        length, position = insights._number(item.get("duration")), insights._number(item.get("position"))
        position = position if position < length else 0.0
        known = played.get(path)
        out.append({"path": path, "title": title, "video": video, "length": length, "position": position, "left": length - position,
                    "watched": bool(item.get("watched")), "author": " ".join(str(item.get("uploader") or "").split()), "age": _added(item.get("date"), now),
                    "plays": known["plays"] if known else 0, "seconds": known["seconds"] if known else 0.0, "last": known["last"] if known else None})
    return out


def _fit(items, seconds):
    """Ce qui remplit le mieux `seconds` sans jamais dépasser : [éléments], dans l'ordre reçu.

    Sac à dos à la minute près, limité à 40 candidats ; à durée égale, les premiers (les plus attendus) l'emportent."""
    room = int(seconds // 30)
    best = {0: ()}                                           # demi-minutes remplies → rangs choisis
    pool = [item for item in items if 0 < item["left"] <= seconds][:40]
    for rank, item in enumerate(pool):
        weight = -int(-item["left"] // 30)
        for filled, chosen in list(best.items()):
            if filled + weight <= room and len(chosen) < 6 and filled + weight not in best:
                best[filled + weight] = chosen + (rank,)
    return [pool[rank] for rank in best[max(best)]]


def build(args, now=None):
    now = now or datetime.datetime.now()
    lang = insights._Say(args.get("lang"))
    say = lambda key, **values: lang.pick(TEXTS[key], **values)            # noqa: E731
    dice = random.Random(int(insights._number(args.get("seed"))))
    minutes = int(insights._number(args.get("minutes"))) or 30
    played = insights._group(insights._clean(args.get("events")))
    videos, songs = _media(args.get("videos"), True, played, now), _media(args.get("songs"), False, played, now)
    blocks, today = [], now.date()

    def block(ident, icon, title, text, items, detail, playall=False):
        if items:
            blocks.append({"id": ident, "icon": icon, "kind": "titles", "title": title, "text": text, "playall": playall,
                           "items": [insights._title(item, detail(item)) for item in items]})

    remaining = lambda item: say("left", t=_spent(lang, item["left"])) if item["position"] else _spent(lang, item["left"])   # noqa: E731
    fresh = [v for v in videos if not v["watched"]]
    dice.shuffle(fresh)
    # Commencées d'abord, puis jamais lancées, puis le reste.
    fresh.sort(key=lambda v: 0 if v["position"] else 1 if not v["plays"] else 2)
    plan = _fit(fresh, minutes * 60)
    if plan:
        block("time", "clock", say("time", t=_spent(lang, minutes * 60)), say("time_t", t=_spent(lang, sum(v["left"] for v in plan))), plan, remaining, len(plan) > 1)

    everything = videos + songs
    if everything:
        block("draw", "sparkles", say("draw"), say("draw_t"), [dice.choice(fresh or everything)], remaining)

    # Il reste moins d'un quart, et rien depuis deux jours.
    ends = [v for v in videos if v["position"] and v["length"] >= 120 and 30 <= v["left"] <= v["length"] / 4 and not v["watched"]
            and (v["last"] is None or (today - v["last"].date()).days >= 2)]
    block("finish", "flag", say("finish"), say("finish_t"), sorted(ends, key=lambda v: v["left"])[:6], remaining)

    loved = {}
    for item in everything:
        if item["author"].lower() not in _NOBODY and item["seconds"]:
            loved[item["author"]] = loved.get(item["author"], 0.0) + item["seconds"]
    for author in sorted(loved, key=lambda name: (-loved[name], name))[:5]:
        others = [i for i in everything if i["author"] == author and not i["plays"] and not i["position"] and not i["watched"]]
        if loved[author] >= 300 and others:
            block("like", "heart", say("like", u=author[:60]), say("like_t"), others[:6], remaining, len(others) > 1 and not any(i["video"] for i in others[:6]))
            break

    # Mélange qui change d'heure en heure, pas à chaque ouverture.
    tuner = random.Random(now.strftime("%Y%m%d%H") + str(args.get("seed") or ""))
    favourites = sorted((s for s in songs if s["plays"]), key=lambda s: (-s["seconds"], s["path"]))[:30]
    lost = [s for s in songs if not s["plays"] or (today - s["last"].date()).days >= 14]
    favourites = [s for s in favourites if s not in lost]
    tuner.shuffle(favourites)
    tuner.shuffle(lost)
    mix = [s for pair in zip(favourites, lost) for s in pair]
    mix += favourites[len(lost):] + lost[len(favourites):]
    if len(mix) >= 4:
        block("radio", "sparkles", say("radio"), say("radio_t"), mix[:12], lambda s: s["author"] or _spent(lang, s["length"]), True)

    old = sorted((i for i in everything if not i["plays"] and not i["position"] and not i["watched"] and (i["age"] or 0) >= 7), key=lambda i: -i["age"])
    block("never", "history", say("never"), say("never_t"), old[:6], lambda i: say("never_d", n=i["age"]))

    if not blocks:
        blocks.append({"id": "empty", "icon": "sparkles", "kind": "rows", "title": say("empty"), "text": say("empty_t"), "items": []})
    return {"blocks": blocks, "times": [{"minutes": m, "label": _spent(lang, m * 60)} for m in TIMES]}
