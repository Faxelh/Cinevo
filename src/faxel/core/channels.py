"""« Ma TV » : des chaînes qui tournent en continu, faites avec la bibliothèque.

Comme à la télévision, le programme avance même quand personne ne regarde : on arrive au milieu, on zappe, on lit la
suite à l'heure dite. Rien n'est enregistré : la grille se recalcule à l'identique à partir de la date, sur chaque
appareil, sans réseau. Mêmes blocs que insights.py.
"""

import datetime
import hashlib

from faxel.core import ideas, insights

TEXTS = {
    "cinema": ("Cinéma", "Cinema", "Cine", "Kino", "Кино"),
    "cinema_t": ("Vos films et vos longues vidéos, jour et nuit.", "Your films and long videos, day and night.", "Tus películas y vídeos largos, día y noche.", "Deine Filme und langen Videos, Tag und Nacht.", "Ваши фильмы и длинные видео днём и ночью."),
    "clips": ("Vidéos courtes", "Short videos", "Vídeos cortos", "Kurzvideos", "Короткие видео"),
    "clips_t": ("Ça change toutes les quelques minutes.", "Something new every few minutes.", "Cambia cada pocos minutos.", "Alle paar Minuten etwas Neues.", "Новое каждые несколько минут."),
    "radio": ("Ma radio", "My radio", "Mi radio", "Mein Radio", "Моё радио"),
    "radio_t": ("Toute votre musique, sans avoir à choisir.", "All your music, no choosing needed.", "Toda tu música, sin tener que elegir.", "Deine ganze Musik, ohne Auswahl.", "Вся ваша музыка, без выбора."),
    "fresh": ("Nouveautés", "New arrivals", "Novedades", "Neuheiten", "Новинки"),
    "fresh_t": ("Ce que vous avez ajouté ces deux dernières semaines.", "What you added in the last two weeks.", "Lo que has añadido en las dos últimas semanas.", "Was du in den letzten zwei Wochen hinzugefügt hast.", "Добавленное за последние две недели."),
    "past": ("Souvenirs", "Memories", "Recuerdos", "Erinnerungen", "Воспоминания"),
    "past_t": ("Vos vidéos d'il y a plus de deux mois.", "Your videos from over two months ago.", "Tus vídeos de hace más de dos meses.", "Deine Videos von vor über zwei Monaten.", "Ваши видео старше двух месяцев."),
    "author": ("Chaîne {u}", "{u} channel", "Canal {u}", "Kanal {u}", "Канал {u}"),
    "author_t": ("Tout ce que vous avez de cet auteur.", "Everything you have from this author.", "Todo lo que tienes de este autor.", "Alles, was du von diesem Autor hast.", "Всё, что у вас есть от этого автора."),
    "live": ("En ce moment, jusqu'à {h}", "On now, until {h}", "Ahora, hasta las {h}", "Jetzt, bis {h}", "Сейчас, до {h}"),
    "at": ("à {h}", "at {h}", "a las {h}", "um {h}", "в {h}"),
    "empty": ("Pas encore de chaîne", "No channel yet", "Aún no hay canales", "Noch kein Kanal", "Каналов пока нет"),
    "empty_t": ("Il faut au moins deux films, trois vidéos ou cinq morceaux dans la bibliothèque.", "You need at least two films, three videos or five songs in your library.", "Necesitas al menos dos películas, tres vídeos o cinco canciones en la biblioteca.", "Du brauchst mindestens zwei Filme, drei Videos oder fünf Songs in der Bibliothek.", "Нужно хотя бы два фильма, три видео или пять треков в библиотеке."),
}
FILM = 40 * 60


def _shuffled(items, key):
    """Mélange stable : ajouter ou retirer un fichier ne bouscule pas les autres."""
    return sorted(items, key=lambda item: hashlib.sha256(f'{key}|{item["path"]}'.encode()).digest())


def _order(items, key, turn):
    """L'ordre du tour `turn`, toujours le même quel que soit le moment où on le demande.

    Jamais deux fois de suite le même titre : le premier échange sa place avec le deuxième si le tour d'avant finit par lui."""
    if len(items) < 3:
        return _shuffled(items, key)
    order = _shuffled(items, f"{key}|{turn}")
    if turn and _shuffled(items, f"{key}|{turn - 1}")[-1]["path"] == order[0]["path"]:
        order[0], order[1] = order[1], order[0]
    return order


def grid(items, name, now, count=4):
    """Le programme en cours et les suivants : [(élément, début)]. La journée commence à 5 h, comme à la télévision."""
    start = now.replace(hour=5, minute=0, second=0, microsecond=0)
    if now < start:
        start -= datetime.timedelta(days=1)
    total = sum(item["length"] for item in items)
    turn = int((now - start).total_seconds() // total)
    moment, found = start + datetime.timedelta(seconds=turn * total), []
    while len(found) < count:
        for item in _order(items, f"{name}|{start.date()}", turn):
            end = moment + datetime.timedelta(seconds=item["length"])
            if end > now and len(found) < count:
                found.append((item, moment))
            moment = end
        turn += 1
    return found


def build(args, now=None):
    now = now or datetime.datetime.now()
    lang = insights._Say(args.get("lang"))
    say = lambda key, **values: lang.pick(TEXTS[key], **values)            # noqa: E731
    videos = [v for v in ideas._media(args.get("videos"), True, {}, now) if v["length"] >= 30]
    songs = [s for s in ideas._media(args.get("songs"), False, {}, now) if s["length"] >= 30]
    by_author = {}
    for video in videos:
        if video["author"].lower() not in ideas._NOBODY:
            by_author.setdefault(video["author"], []).append(video)
    authors = sorted((name for name, list_ in by_author.items() if len(list_) >= 4), key=lambda name: (-len(by_author[name]), name))[:3]
    choices = [
        ("cinema", "star", say("cinema"), say("cinema_t"), [v for v in videos if v["length"] >= FILM], 2),
        ("clips", "sparkles", say("clips"), say("clips_t"), [v for v in videos if v["length"] < FILM], 3),
        ("radio", "heart", say("radio"), say("radio_t"), songs, 5),
        ("fresh", "flag", say("fresh"), say("fresh_t"), [v for v in videos if v["age"] is not None and v["age"] <= 14], 3),
        *((f"author-{name}", "person", say("author", u=name[:50]), say("author_t"), by_author[name], 4) for name in authors),
        ("past", "history", say("past"), say("past_t"), [v for v in videos if (v["age"] or 0) >= 60], 3),
    ]
    blocks, seen = [], []
    for ident, icon, title, text, items, least in choices:
        # Deux chaînes avec exactement les mêmes vidéos n'en font qu'une.
        paths = {item["path"] for item in items}
        if len(items) < least or paths in seen:
            continue
        seen.append(paths)
        shown = []
        for item, start in grid(items, ident, now):
            end = start + datetime.timedelta(seconds=item["length"])
            live = start <= now
            shown.append({**insights._title(item, say("live", h=f"{end:%H:%M}") if live else say("at", h=f"{start:%H:%M}") + " · " + ideas._spent(lang, item["length"])),
                          "at": round((now - start).total_seconds(), 1) if live else 0})
        length = next(item["length"] for item in items if item["path"] == shown[0]["path"])
        blocks.append({"id": ident, "icon": icon, "kind": "live", "title": title, "text": text, "playall": True, "items": shown,
                       "value": round(min(1.0, shown[0]["at"] / length), 3)})
    if not blocks:
        blocks.append({"id": "empty", "icon": "sparkles", "kind": "rows", "title": say("empty"), "text": say("empty_t"), "items": []})
    return {"blocks": blocks}
