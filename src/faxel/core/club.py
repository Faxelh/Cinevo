"""« Jeux et tops » : classements, quiz, bingo du mois, cassette… faits avec la bibliothèque et le journal de lecture.

Calculé sur l'appareil, sans réseau. Mêmes blocs que insights.py, plus « quiz » : items = réponses, `done` = la bonne.
"""

import datetime
import random
import string
import unicodedata

from faxel.core import ideas, insights

TEXTS = {
    "hits": ("Hit-parade de la semaine", "Chart of the week", "Lista de éxitos de la semana", "Hitparade der Woche", "Хит-парад недели"),
    "hits_t": ("Vos titres les plus lus en 7 jours, et leur place par rapport à la semaine d'avant.", "Your most played titles in 7 days, compared with the week before.", "Tus títulos más reproducidos en 7 días, comparados con la semana anterior.", "Deine meistgespielten Titel in 7 Tagen, verglichen mit der Vorwoche.", "Самое популярное за 7 дней и место по сравнению с прошлой неделей."),
    "new": ("Nouveau", "New", "Nuevo", "Neu", "Новинка"),
    "quiz": ("Quiz", "Quiz", "Quiz", "Quiz", "Викторина"),
    "q_most": ("Lequel avez-vous le plus lu ?", "Which one have you played the most?", "¿Cuál has reproducido más?", "Welchen hast du am meisten gespielt?", "Что вы включали дольше всего?"),
    "q_long": ("Lequel est le plus long ?", "Which one is the longest?", "¿Cuál es el más largo?", "Welcher ist der längste?", "Что длится дольше всего?"),
    "q_first": ("Lequel avez-vous ajouté en premier ?", "Which one did you add first?", "¿Cuál añadiste primero?", "Welchen hast du zuerst hinzugefügt?", "Что вы добавили раньше всего?"),
    "q_who": ("De qui est « {t} » ?", "Who is “{t}” by?", "¿De quién es «{t}»?", "Von wem ist „{t}“?", "Чьё это: «{t}»?"),
    "yes": ("Bravo !", "Well done!", "¡Bravo!", "Bravo!", "Верно!"),
    "no": ("Raté. C'était : {t}", "Missed. It was: {t}", "Fallaste. Era: {t}", "Daneben. Es war: {t}", "Мимо. Правильно: {t}"),
    "bingo": ("Bingo : {m}", "Bingo: {m}", "Bingo: {m}", "Bingo: {m}", "Бинго: {m}"),
    "bingo_t": ("{n} cases sur 16, {k} ligne(s). Une nouvelle grille chaque mois.", "{n} squares of 16, {k} line(s). A new grid every month.", "{n} casillas de 16, {k} línea(s). Una cuadrícula nueva cada mes.", "{n} von 16 Feldern, {k} Reihe(n). Jeden Monat ein neues Gitter.", "{n} клеток из 16, линий: {k}. Каждый месяц новая сетка."),
    "abc": ("L'abécédaire", "The alphabet", "El abecedario", "Das Alphabet", "Алфавит"),
    "abc_t": ("Lisez un titre pour chaque lettre : {n} sur {m}.", "Play one title for each letter: {n} of {m}.", "Reproduce un título por cada letra: {n} de {m}.", "Spiele zu jedem Buchstaben einen Titel: {n} von {m}.", "Включите по одному названию на каждую букву: {n} из {m}."),
    "abc_n": ("{n} titre(s)", "{n} title(s)", "{n} título(s)", "{n} Titel", "{n} назв."),
    "tape": ("Cassette, face {f}", "Mixtape, side {f}", "Casete, cara {f}", "Kassette, Seite {f}", "Кассета, сторона {f}"),
    "tape_t": ("{t} de musique, comme sur une vraie cassette de 60 minutes.", "{t} of music, like on a real 60-minute tape.", "{t} de música, como en una casete de 60 minutos.", "{t} Musik, wie auf einer echten 60-Minuten-Kassette.", "{t} музыки, как на настоящей 60-минутной кассете."),
    "past": ("Machine à remonter le temps : {m} {y}", "Time machine: {m} {y}", "Máquina del tiempo: {m} {y}", "Zeitmaschine: {m} {y}", "Машина времени: {m} {y}"),
    "past_t": ("Ce que vous gardiez ce mois-là.", "What you were saving that month.", "Lo que guardabas aquel mes.", "Was du in dem Monat gespeichert hast.", "Что вы сохраняли в том месяце."),
    "special": ("Soirée spéciale {u}", "{u} night", "Noche especial {u}", "{u}-Abend", "Вечер: {u}"),
    "special_t": ("{n} titres, {t} en tout.", "{n} titles, {t} in total.", "{n} títulos, {t} en total.", "{n} Titel, insgesamt {t}.", "Названий: {n}, всего {t}."),
    "authors": ("Vos auteurs préférés", "Your favourite authors", "Tus autores favoritos", "Deine Lieblingsautoren", "Ваши любимые авторы"),
    "week": ("Votre semaine type", "Your typical week", "Tu semana típica", "Deine typische Woche", "Ваша обычная неделя"),
    "week_t": ("Votre grand jour : {d}.", "Your big day: {d}.", "Tu gran día: {d}.", "Dein großer Tag: {d}.", "Ваш главный день: {d}."),
    "versus": ("Cette semaine face à la précédente", "This week against the last", "Esta semana frente a la anterior", "Diese Woche gegen die letzte", "Эта неделя против прошлой"),
    "v_time": ("Temps de lecture", "Playing time", "Tiempo de reproducción", "Spielzeit", "Время"),
    "v_titles": ("Titres différents", "Different titles", "Títulos distintos", "Verschiedene Titel", "Разных названий"),
    "v_days": ("Jours actifs", "Active days", "Días activos", "Aktive Tage", "Активных дней"),
    "numbers": ("Votre bibliothèque en chiffres", "Your library in numbers", "Tu biblioteca en cifras", "Deine Bibliothek in Zahlen", "Ваша библиотека в цифрах"),
    "n_all": ("Pour tout lire d'une traite", "To play it all in one go", "Para reproducirlo todo seguido", "Um alles am Stück zu spielen", "Чтобы прослушать всё подряд"),
    "n_days": ("{d} j {h} h", "{d} d {h} h", "{d} d {h} h", "{d} T. {h} Std.", "{d} дн. {h} ч"),
    "n_long": ("Le plus long", "The longest", "El más largo", "Der längste", "Самое длинное"),
    "n_short": ("Le plus court", "The shortest", "El más corto", "Der kürzeste", "Самое короткое"),
    "n_mean": ("Durée moyenne d'un morceau", "Average song length", "Duración media de una canción", "Durchschnittliche Songlänge", "Средняя длина трека"),
    "n_open": ("Déjà ouverts", "Already opened", "Ya abiertos", "Schon geöffnet", "Уже открывали"),
    "grow": ("Votre bibliothèque, mois par mois", "Your library, month by month", "Tu biblioteca, mes a mes", "Deine Bibliothek, Monat für Monat", "Ваша библиотека по месяцам"),
    "grow_t": ("{n} ajouts en {m} {y}, votre record.", "{n} additions in {m} {y}, your record.", "{n} añadidos en {m} {y}, tu récord.", "{n} neue Titel im {m} {y}, dein Rekord.", "Добавлено {n}: {m} {y}, ваш рекорд."),
    "mix": ("Découvertes ou habitudes ?", "New finds or old favourites?", "¿Novedades o costumbres?", "Neues oder Gewohntes?", "Новое или привычное?"),
    "mix_big": ("{n} % de découvertes", "{n}% new finds", "{n} % de novedades", "{n} % Neues", "{n} % нового"),
    "mix_t": ("La part des titres lus pour la première fois, ces 30 derniers jours.", "The share of titles played for the first time in the last 30 days.", "La parte de títulos reproducidos por primera vez en los últimos 30 días.", "Der Anteil der Titel, die du in den letzten 30 Tagen zum ersten Mal gespielt hast.", "Доля названий, включённых впервые за последние 30 дней."),
}
DAYS = (("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"), ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"),
        ("lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"), ("Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag", "Sonntag"),
        ("понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"))
SHORT = (("lu", "ma", "me", "je", "ve", "sa", "di"), ("Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"), ("lu", "ma", "mi", "ju", "vi", "sá", "do"),
         ("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"), ("пн", "вт", "ср", "чт", "пт", "сб", "вс"))

# identifiant : (emoji, but, titre court, explication). Le but se compte sur le mois en cours.
BINGO = (
    ("songs", "🎵", 10, ("10 morceaux", "10 songs", "10 canciones", "10 Songs", "10 треков"), ("Écouter 10 morceaux différents", "Play 10 different songs", "Escuchar 10 canciones distintas", "10 verschiedene Songs hören", "Послушать 10 разных треков")),
    ("videos", "🎬", 5, ("5 vidéos", "5 videos", "5 vídeos", "5 Videos", "5 видео"), ("Regarder 5 vidéos différentes", "Watch 5 different videos", "Ver 5 vídeos distintos", "5 verschiedene Videos sehen", "Посмотреть 5 разных видео")),
    ("long", "🍿", 1, ("Séance", "Movie time", "Sesión", "Filmabend", "Сеанс"), ("30 minutes sur une même vidéo", "30 minutes on one video", "30 minutos en un mismo vídeo", "30 Minuten ein Video", "30 минут одного видео")),
    ("night", "🌙", 1, ("Tard le soir", "Late night", "De noche", "Spätabends", "Поздно вечером"), ("Lire un titre après 22 h", "Play something after 10 pm", "Reproducir algo después de las 22 h", "Nach 22 Uhr etwas spielen", "Включить что-нибудь после 22:00")),
    ("morning", "☕", 1, ("Au réveil", "Morning", "Al despertar", "Morgens", "Утром"), ("Lire un titre avant 9 h", "Play something before 9 am", "Reproducir algo antes de las 9", "Vor 9 Uhr etwas spielen", "Включить что-нибудь до 9:00")),
    ("noon", "🥪", 1, ("Pause midi", "Lunch break", "Mediodía", "Mittagspause", "В обед"), ("Lire un titre entre midi et 14 h", "Play something between noon and 2 pm", "Reproducir algo entre las 12 y las 14 h", "Zwischen 12 und 14 Uhr etwas spielen", "Включить что-нибудь с 12 до 14")),
    ("weekend", "🏖️", 2, ("Week-end", "Weekend", "Fin de semana", "Wochenende", "Выходные"), ("Lire un samedi et un dimanche", "Play on a Saturday and a Sunday", "Reproducir un sábado y un domingo", "An einem Samstag und einem Sonntag spielen", "Включить в субботу и в воскресенье")),
    ("monday", "💪", 1, ("Lundi", "Monday", "Lunes", "Montag", "Понедельник"), ("Lire un titre un lundi", "Play something on a Monday", "Reproducir algo un lunes", "An einem Montag etwas spielen", "Включить что-нибудь в понедельник")),
    ("hour", "⏱️", 60, ("Une heure", "One hour", "Una hora", "Eine Stunde", "Один час"), ("Une heure dans la même journée", "One hour in the same day", "Una hora en el mismo día", "Eine Stunde an einem Tag", "Один час за день")),
    ("repeat", "🔁", 3, ("Encore !", "Again!", "¡Otra vez!", "Nochmal!", "Ещё раз!"), ("Le même titre 3 fois", "The same title 3 times", "El mismo título 3 veces", "Derselbe Titel 3-mal", "Одно название 3 раза")),
    ("new", "🌱", 3, ("Du neuf", "Something new", "Algo nuevo", "Neues", "Новое"), ("3 titres jamais lus avant ce mois", "3 titles never played before this month", "3 títulos nunca reproducidos antes de este mes", "3 Titel, die du vor diesem Monat nie gespielt hast", "3 названия, которых раньше не включали")),
    ("old", "🕰️", 1, ("Du vieux", "An old one", "Algo antiguo", "Altes", "Старое"), ("Un titre gardé depuis plus d'un mois", "A title kept for over a month", "Un título guardado desde hace más de un mes", "Ein Titel, den du seit über einem Monat hast", "Название, сохранённое больше месяца назад")),
    ("authors", "👥", 5, ("5 auteurs", "5 authors", "5 autores", "5 Autoren", "5 авторов"), ("Lire 5 auteurs différents", "Play 5 different authors", "Reproducir 5 autores distintos", "5 verschiedene Autoren spielen", "Включить 5 разных авторов")),
    ("rate", "⭐", 1, ("Une note", "A rating", "Una nota", "Bewertung", "Оценка"), ("Noter un titre", "Rate a title", "Puntuar un título", "Einen Titel bewerten", "Поставить оценку")),
    ("both", "🎭", 1, ("Les deux", "Both", "Ambos", "Beides", "И то и другое"), ("Un morceau et une vidéo le même jour", "A song and a video on the same day", "Una canción y un vídeo el mismo día", "Ein Song und ein Video am selben Tag", "Трек и видео в один день")),
    ("days", "📅", 10, ("10 jours", "10 days", "10 días", "10 Tage", "10 дней"), ("10 jours avec Cinevo", "10 days with Cinevo", "10 días con Cinevo", "10 Tage mit Cinevo", "10 дней с Cinevo")),
    ("streak", "🔥", 3, ("3 d'affilée", "3 in a row", "3 seguidos", "3 am Stück", "3 подряд"), ("3 jours de suite", "3 days in a row", "3 días seguidos", "3 Tage hintereinander", "3 дня подряд")),
    ("marathon", "🏃", 5, ("Enchaîné", "Non-stop", "Sin parar", "Nonstop", "Без остановки"), ("5 titres dans la même journée", "5 titles in the same day", "5 títulos en el mismo día", "5 Titel an einem Tag", "5 названий за день")),
)
LATIN, CYRILLIC = string.ascii_uppercase, "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЭЮЯ"


def _letter(title):
    """La première lettre, sans accent ; « # » et les chiffres ne comptent pas."""
    for char in title:
        if char.isalpha():
            char = char.upper()
            if char in CYRILLIC:
                return char
            return "Е" if char == "Ё" else unicodedata.normalize("NFKD", char)[0]
        if char.isdigit():
            return ""
    return ""


def _ranked(events):
    groups = [g for g in insights._group(events).values() if g["seconds"] >= 30]
    return sorted(groups, key=lambda g: (-g["seconds"], -g["plays"], g["path"]))


def _hits(say, lang, events, now):
    week = datetime.timedelta(days=7)
    this = _ranked([e for e in events if now - week < e["when"] <= now])[:5]
    before = {g["path"]: k for k, g in enumerate(_ranked([e for e in events if now - 2 * week < e["when"] <= now - week]))}
    if len(this) < 3:
        return None
    items = []
    for k, group in enumerate(this):
        old = before.get(group["path"])
        move = say("new") if old is None else "=" if old == k else f"▲ {old - k}" if old > k else f"▼ {k - old}"
        items.append({**insights._title(group, f"{move} · {lang.spent(group['seconds'])}"), "title": f"{k + 1}. {group['title']}"})
    return {"id": "hits", "icon": "trophy", "kind": "titles", "title": say("hits"), "text": say("hits_t"), "items": items, "playall": not any(g["video"] for g in this)}


def _quizzes(say, everything, dice, seed):
    """Jusqu'à trois questions, seulement quand une seule réponse est juste."""
    def ask(question, pool, key):
        """Quatre titres bien distincts pour `key` : le plus grand est la réponse."""
        pool = list({item["title"]: item for item in pool}.values())
        dice.shuffle(pool)
        picked = []
        for item in pool:
            if all(abs(key(item) - key(other)) > .2 * max(key(item), key(other)) for other in picked):
                picked.append(item)
            if len(picked) == 4:
                break
        if len(picked) < 3:
            return None
        return question, [item["title"] for item in picked], max(picked, key=key)["title"]

    asked = [ask(say("q_most"), [i for i in everything if i["seconds"] >= 60], lambda i: i["seconds"]),
             ask(say("q_long"), [i for i in everything if i["length"] >= 30], lambda i: i["length"]),
             ask(say("q_first"), [i for i in everything if (i["age"] or 0) >= 2], lambda i: i["age"])]
    signed = [i for i in everything if i["author"].lower() not in ideas._NOBODY and i["author"].lower() not in i["title"].lower()]
    names = sorted({i["author"] for i in signed})
    if len(names) >= 3:
        one = dice.choice(signed)
        others = dice.sample([n for n in names if n != one["author"]], min(3, len(names) - 1))
        choices = [one["author"], *others]
        dice.shuffle(choices)
        asked.append((say("q_who", t=one["title"][:80]), choices, one["author"]))
    asked = [a for a in asked if a]
    dice.shuffle(asked)
    return [{"id": f"quiz{k}-{seed}", "icon": "sparkles", "kind": "quiz", "title": say("quiz"), "big": question, "text": "",
             "labels": [say("yes"), say("no", t=right[:80])], "items": [{"title": name, "done": name == right} for name in names_]}
            for k, (question, names_, right) in enumerate(asked[:3])]


def _bingo(say, lang, events, everything, reviews, now):
    month = [e for e in events if (e["when"].year, e["when"].month) == (now.year, now.month)]
    earlier = {e["path"] for e in events if e["when"] < now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)}
    facts, groups = {item["path"]: item for item in everything}, insights._group(month)
    by_day, kinds = {}, {}
    for event in month:
        day = event["when"].date()
        by_day.setdefault(day, []).append(event)
        kinds.setdefault(day, set()).add(event["video"])
    authors = {facts[p]["author"].lower() for p in groups if p in facts} - ideas._NOBODY
    marks = {
        "songs": sum(not g["video"] for g in groups.values()), "videos": sum(g["video"] for g in groups.values()),
        "long": sum(1 for g in groups.values() if g["video"] and g["seconds"] >= 1800), "night": sum(e["when"].hour >= 22 for e in month),
        "morning": sum(4 <= e["when"].hour < 9 for e in month), "noon": sum(12 <= e["when"].hour < 14 for e in month),
        "weekend": len({e["when"].weekday() for e in month} & {5, 6}), "monday": sum(e["when"].weekday() == 0 for e in month),
        "hour": max((sum(e["seconds"] for e in list_) / 60 for list_ in by_day.values()), default=0), "repeat": max((g["plays"] for g in groups.values()), default=0),
        "new": len(set(groups) - earlier), "old": sum((facts[p]["age"] or 0) > 31 for p in groups if p in facts), "authors": len(authors),
        "rate": sum(1 for r in reviews if (r.year, r.month) == (now.year, now.month)), "both": sum(len(k) == 2 for k in kinds.values()), "days": len(by_day),
        "streak": insights._streaks({day: 60 for day in by_day}, now.date())[1], "marathon": max((len({e["path"] for e in list_}) for list_ in by_day.values()), default=0),
    }
    squares = random.Random(f"{now.year}-{now.month}").sample(BINGO, 16)
    items = [{"id": name, "emoji": emoji, "title": lang.pick(title), "text": lang.pick(text), "value": round(min(1.0, marks[name] / goal), 3), "done": marks[name] >= goal}
             for name, emoji, goal, title, text in squares]
    done = [item["done"] for item in items]
    lines = [range(k * 4, k * 4 + 4) for k in range(4)] + [range(k, 16, 4) for k in range(4)] + [range(0, 16, 5), range(3, 13, 3)]
    return {"id": "bingo", "icon": "flag", "kind": "badges", "title": say("bingo", m=insights.MONTHS[lang.k][now.month - 1]), "items": items,
            "text": say("bingo_t", n=sum(done), k=sum(all(done[k] for k in line) for line in lines))}


def _alphabet(say, everything):
    owned, opened = {}, set()
    for item in everything:
        letter = _letter(item["title"])
        owned[letter] = owned.get(letter, 0) + 1
        if item["plays"]:
            opened.add(letter)
    alphabet = max((LATIN, CYRILLIC), key=lambda letters: sum(owned.get(letter, 0) for letter in letters))
    present = [letter for letter in alphabet if letter in owned]
    if len(present) < 6:
        return None
    return {"id": "abc", "icon": "medal", "kind": "badges", "title": say("abc"), "text": say("abc_t", n=len(opened & set(present)), m=len(present)),
            "items": [{"id": letter, "emoji": letter, "title": say("abc_n", n=owned[letter]), "text": say("abc_n", n=owned[letter]), "value": float(letter in opened), "done": letter in opened}
                      for letter in present]}


def _tape(say, lang, songs, dice):
    """Deux faces de 30 minutes au plus, avec d'abord ce qu'on aime."""
    pool = [s for s in songs if 60 <= s["length"] <= 900]
    dice.shuffle(pool)
    pool.sort(key=lambda s: not s["plays"])
    sides = []
    for _ in range(2):
        side, left = [], 1800.0
        for song in pool:
            if song["length"] <= left:
                side.append(song)
                left -= song["length"]
        pool = [s for s in pool if s not in side]
        sides.append(side)
    if len(sides[1]) < 3:
        return []
    return [{"id": f"tape{name}", "icon": "link", "kind": "titles", "title": say("tape", f=name), "text": say("tape_t", t=lang.spent(sum(s["length"] for s in side))), "playall": True,
             "items": [insights._title(s, lang.spent(s["length"])) for s in side]} for name, side in zip("AB", sides)]


def _week(say, lang, days):
    totals, count = [0.0] * 7, len([day for day, total in days.items() if total >= 60])
    for day, total in days.items():
        totals[day.weekday()] += total
    if count < 5:
        return None
    peak = totals.index(max(totals))
    return {"id": "week", "icon": "calendar", "kind": "bars", "title": say("week"), "text": say("week_t", d=DAYS[lang.k][peak]), "values": [round(t / 60, 1) for t in totals],
            "labels": list(SHORT[lang.k]), "peak": peak}


def _versus(say, lang, events, days, today):
    def span(first, last):
        kept = [e for e in events if first <= (today - e["when"].date()).days <= last]
        totals = [total for day, total in days.items() if first <= (today - day).days <= last]
        return sum(totals), len({e["path"] for e in kept}), sum(total >= 60 for total in totals)
    this, before = span(0, 6), span(7, 13)
    if not this[0] or not before[0]:
        return None
    sign = lambda a, b: "▲" if a > b else "▼" if a < b else "="            # noqa: E731
    shown = ((lang.spent(this[0]), lang.spent(before[0])), this[1:2] + before[1:2], this[2:] + before[2:])
    return {"id": "versus", "icon": "clock", "kind": "rows", "title": say("versus"), "text": "",
            "items": [{"label": say(key), "value": f"{now_}  {sign(this[k], before[k])}  {then}"} for k, (key, (now_, then)) in enumerate(zip(("v_time", "v_titles", "v_days"), shown))]}


def _numbers(say, lang, everything, songs):
    timed = [i for i in everything if i["length"] >= 1]
    if len(timed) < 5:
        return None
    total = sum(i["length"] for i in timed)
    longest, shortest = max(timed, key=lambda i: i["length"]), min(timed, key=lambda i: i["length"])
    clock = lambda s: f"{int(s) // 60}:{int(s) % 60:02d}" if s < 3600 else lang.spent(s)                # noqa: E731
    rows = [(say("n_all"), say("n_days", d=int(total // 86400), h=int(total % 86400 // 3600)) if total >= 86400 else lang.spent(total)),
            (say("n_long"), f"{clock(longest['length'])} · {longest['title'][:50]}"), (say("n_short"), f"{clock(shortest['length'])} · {shortest['title'][:50]}")]
    lengths = [s["length"] for s in songs if s["length"] >= 1]
    if lengths:
        rows.append((say("n_mean"), clock(sum(lengths) / len(lengths))))
    opened = sum(1 for i in everything if i["plays"] or i["position"] or i["watched"])
    rows.append((say("n_open"), f"{opened} / {len(everything)}"))
    return {"id": "numbers", "icon": "trophy", "kind": "rows", "title": say("numbers"), "text": "", "items": [{"label": a, "value": b} for a, b in rows]}


def _added_month(item, today):
    day = today - datetime.timedelta(days=min(item["age"], 36500))
    return day.year * 12 + day.month - 1


def build(args, now=None):
    now = now or datetime.datetime.now()
    today, lang = now.date(), insights._Say(args.get("lang"))
    say = lambda key, **values: lang.pick(TEXTS[key], **values)            # noqa: E731
    seed = int(insights._number(args.get("seed")))
    dice = random.Random(f"{today}-{seed}")
    events, days = insights._clean(args.get("events")), insights._days(args.get("days") if isinstance(args.get("days"), dict) else {})
    played = insights._group(events)
    videos, songs = ideas._media(args.get("videos"), True, played, now), ideas._media(args.get("songs"), False, played, now)
    everything, reviews = videos + songs, []
    for stamp in args.get("rated") or []:
        try:
            reviews.append(datetime.datetime.fromtimestamp(insights._number(stamp)).date())
        except (OverflowError, OSError, ValueError):
            continue
    spent = lambda item: ideas._spent(lang, item["length"])                # noqa: E731
    titles = lambda ident, icon, title, text, items: {                     # noqa: E731
        "id": ident, "icon": icon, "kind": "titles", "title": title, "text": text, "items": [insights._title(i, spent(i) if i["length"] else i["author"]) for i in items],
        "playall": len(items) > 1 and len({i["video"] for i in items}) == 1}
    if not everything:
        return {"blocks": [{"id": "empty", "icon": "sparkles", "kind": "rows", "title": lang.pick(ideas.TEXTS["empty"]), "text": lang.pick(ideas.TEXTS["empty_t"]), "items": []}]}

    blocks = [_hits(say, lang, events, now), *_quizzes(say, everything, dice, seed), _bingo(say, lang, events, everything, reviews, now), *_tape(say, lang, songs, dice)]

    months = {}
    for item in everything:
        if item["age"] is not None:
            months.setdefault(_added_month(item, today), []).append(item)
    current = today.year * 12 + today.month - 1
    old = sorted(month for month, items in months.items() if month < current and len(items) >= 3)
    if old:
        month = dice.choice(old)
        name = insights.MONTHS[lang.k][month % 12]
        blocks.append(titles("past", "history", say("past", m=name, y=month // 12), say("past_t"), dice.sample(months[month], min(6, len(months[month])))))

    authors, loved = {}, {}
    for item in everything:
        if item["author"].lower() not in ideas._NOBODY:
            authors.setdefault((item["author"], item["video"]), []).append(item)
            loved[item["author"]] = loved.get(item["author"], 0.0) + item["seconds"]
    rich = sorted(key for key, items in authors.items() if len(items) >= 4)
    if rich:
        author = dice.choice(rich)
        night = sorted(authors[author], key=lambda i: -(i["age"] or 0))[:10]
        blocks.append(titles("special", "star", say("special", u=author[0][:40]), say("special_t", n=len(night), t=lang.spent(sum(i["length"] for i in night))), night))

    blocks.append(_alphabet(say, everything))
    best = sorted((name for name, seconds in loved.items() if seconds >= 60), key=lambda name: (-loved[name], name))[:5]
    if len(best) >= 2:
        blocks.append({"id": "authors", "icon": "heart", "kind": "rows", "title": say("authors"), "text": "",
                       "items": [{"label": f"{k + 1}. {name[:60]}", "value": lang.spent(loved[name])} for k, name in enumerate(best)]})
    blocks += [_versus(say, lang, events, days, today), _week(say, lang, days)]

    recent = {e["path"] for e in events if (today - e["when"].date()).days < 30}
    before = {e["path"] for e in events if (today - e["when"].date()).days >= 30}
    if len(recent) >= 5 and before:
        share = len(recent - before) / len(recent)
        blocks.append({"id": "mix", "icon": "sparkles", "kind": "meter", "title": say("mix"), "big": say("mix_big", n=round(share * 100)), "value": round(share, 3), "text": say("mix_t")})
    blocks.append(_numbers(say, lang, everything, songs))
    counts = [len(months.get(month, [])) for month in range(current - 11, current + 1)]
    if sum(count > 0 for count in counts) >= 2:
        peak = counts.index(max(counts))
        month = current - 11 + peak
        blocks.append({"id": "grow", "icon": "calendar", "kind": "bars", "title": say("grow"), "text": say("grow_t", n=counts[peak], m=insights.MONTHS[lang.k][month % 12], y=month // 12),
                       "values": [float(c) for c in counts], "peak": peak, "labels": [insights.MONTHS[lang.k][m % 12][:3] for m in range(current - 11, current + 1, 3)]})
    return {"blocks": [block for block in blocks if block]}
