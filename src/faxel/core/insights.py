"""« Découvertes » de Mon espace : niveau, objectif, défi, succès, horloge, bilan… pour les trois apps.

Tout est calculé sur l'appareil à partir du journal de lecture ; rien ici ne touche au réseau. Les apps ne font que
dessiner les blocs reçus, donc iPhone, Android et Windows montrent la même chose.
"""

import datetime
import math

LANGS = ("fr", "en", "es", "de", "ru")
GOALS = (15, 30, 60, 90, 120)
YEAR_GOALS = (25, 50, 100, 200)          # heures
MONTHS = (
    ("janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"),
    ("January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"),
    ("enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"),
    ("Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"),
    ("январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"),
)

# clé : (français, anglais, espagnol, allemand, russe)
TEXTS = {
    "level": ("Niveau {n}", "Level {n}", "Nivel {n}", "Level {n}", "Уровень {n}"),
    "level_left": ("Encore {n} points pour le niveau {m}", "{n} more points to level {m}", "Faltan {n} puntos para el nivel {m}", "Noch {n} Punkte bis Level {m}", "Ещё {n} очков до уровня {m}"),
    "level_how": ("1 minute = 1 point, un jour actif = 10, une note = 20.", "1 minute = 1 point, an active day = 10, a rating = 20.", "1 minuto = 1 punto, un día activo = 10, una nota = 20.", "1 Minute = 1 Punkt, ein aktiver Tag = 10, eine Bewertung = 20.", "1 минута = 1 очко, активный день = 10, оценка = 20."),
    "rank0": ("Curieux", "Curious", "Curioso", "Neugierig", "Любопытный"),
    "rank1": ("Amateur", "Enthusiast", "Aficionado", "Liebhaber", "Любитель"),
    "rank2": ("Habitué", "Regular", "Habitual", "Stammgast", "Завсегдатай"),
    "rank3": ("Passionné", "Devotee", "Apasionado", "Begeistert", "Увлечённый"),
    "rank4": ("Expert", "Expert", "Experto", "Experte", "Эксперт"),
    "rank5": ("Légende", "Legend", "Leyenda", "Legende", "Легенда"),
    "goal": ("Objectif du jour", "Daily goal", "Objetivo del día", "Tagesziel", "Цель дня"),
    "goal_left": ("Encore {t} aujourd'hui", "{t} to go today", "Faltan {t} hoy", "Heute noch {t}", "Сегодня осталось {t}"),
    "goal_done": ("Objectif atteint !", "Goal reached!", "¡Objetivo cumplido!", "Ziel erreicht!", "Цель достигнута!"),
    "challenge": ("Défi du jour", "Challenge of the day", "Reto del día", "Tagesaufgabe", "Задание дня"),
    "challenge_done": ("Défi réussi ! Un nouveau vous attend demain.", "Done! A new one awaits tomorrow.", "¡Reto superado! Mañana habrá otro.", "Geschafft! Morgen wartet eine neue.", "Выполнено! Завтра будет новое."),
    "c_three": ("Écoutez ou regardez 3 titres différents", "Play 3 different titles", "Reproduce 3 títulos distintos", "Spiele 3 verschiedene Titel", "Включите 3 разных названия"),
    "c_music": ("20 minutes de musique", "20 minutes of music", "20 minutos de música", "20 Minuten Musik", "20 минут музыки"),
    "c_video": ("Regardez une vidéo pendant 10 minutes", "Watch a video for 10 minutes", "Mira un vídeo durante 10 minutos", "Sieh 10 Minuten ein Video", "Смотрите видео 10 минут"),
    "c_rate": ("Notez une vidéo ou un morceau", "Rate a video or a song", "Puntúa un vídeo o una canción", "Bewerte ein Video oder einen Song", "Оцените видео или трек"),
    "c_new": ("Lancez un titre que vous n'avez pas joué ces 14 derniers jours", "Play a title you haven't played in 14 days", "Reproduce un título que no hayas puesto en 14 días", "Spiele einen Titel, den du 14 Tage nicht gehört hast", "Включите то, что не слушали 14 дней"),
    "badges": ("Succès", "Achievements", "Logros", "Erfolge", "Достижения"),
    "badges_n": ("{n} sur {m} débloqués", "{n} of {m} unlocked", "{n} de {m} desbloqueados", "{n} von {m} freigeschaltet", "Открыто {n} из {m}"),
    "clock": ("Votre horloge", "Your clock", "Tu reloj", "Deine Uhr", "Ваши часы"),
    "clock_peak": ("Votre heure préférée : {h} h", "Your favourite hour: {h}:00", "Tu hora favorita: las {h}", "Deine Lieblingsstunde: {h} Uhr", "Любимый час: {h}:00"),
    "persona": ("Votre profil", "Your profile", "Tu perfil", "Dein Profil", "Ваш профиль"),
    "p_night": ("Oiseau de nuit", "Night owl", "Ave nocturna", "Nachteule", "Полуночник"),
    "p_night_t": ("Vous écoutez et regardez surtout après 22 h.", "You mostly play after 10 pm.", "Reproduces sobre todo después de las 22 h.", "Du spielst vor allem nach 22 Uhr.", "Чаще всего после 22:00."),
    "p_early": ("Lève-tôt", "Early bird", "Madrugador", "Frühaufsteher", "Ранняя пташка"),
    "p_early_t": ("Vos matins commencent avec Cinevo.", "Your mornings start with Cinevo.", "Tus mañanas empiezan con Cinevo.", "Dein Morgen beginnt mit Cinevo.", "Ваше утро начинается с Cinevo."),
    "p_loyal": ("Fidèle", "Loyal", "Fiel", "Treu", "Верный"),
    "p_loyal_t": ("Quand vous aimez un titre, vous y revenez encore et encore.", "When you love a title, you keep coming back.", "Cuando un título te gusta, vuelves una y otra vez.", "Wenn dir ein Titel gefällt, kommst du immer wieder.", "Полюбившееся вы включаете снова и снова."),
    "p_explorer": ("Explorateur", "Explorer", "Explorador", "Entdecker", "Исследователь"),
    "p_explorer_t": ("Presque jamais deux fois le même titre : vous cherchez du nouveau.", "Hardly ever the same title twice: you look for new things.", "Casi nunca repites: buscas novedades.", "Fast nie zweimal derselbe Titel: Du suchst Neues.", "Почти без повторов: вы ищете новое."),
    "p_cinema": ("Cinéphile", "Film lover", "Cinéfilo", "Filmfan", "Киноман"),
    "p_cinema_t": ("La vidéo occupe la plus grande partie de votre temps.", "Video takes up most of your time.", "El vídeo ocupa casi todo tu tiempo.", "Videos füllen den größten Teil deiner Zeit.", "Большую часть времени занимает видео."),
    "p_music": ("Mélomane", "Music lover", "Melómano", "Musikfan", "Меломан"),
    "p_music_t": ("La musique vous accompagne partout.", "Music goes everywhere with you.", "La música te acompaña a todas partes.", "Musik begleitet dich überall.", "Музыка всегда с вами."),
    "calendar": ("12 semaines", "12 weeks", "12 semanas", "12 Wochen", "12 недель"),
    "calendar_n": ("{n} jours actifs", "{n} active days", "{n} días activos", "{n} aktive Tage", "Активных дней: {n}"),
    "records": ("Vos records", "Your records", "Tus récords", "Deine Rekorde", "Ваши рекорды"),
    "r_day": ("Plus grosse journée", "Biggest day", "Mayor día", "Stärkster Tag", "Лучший день"),
    "r_session": ("Plus longue lecture", "Longest session", "Sesión más larga", "Längste Wiedergabe", "Самый долгий сеанс"),
    "r_streak": ("Meilleure série", "Best streak", "Mejor racha", "Beste Serie", "Лучшая серия"),
    "r_repeat": ("Titre le plus rejoué", "Most replayed title", "Título más repetido", "Meistgespielter Titel", "Чаще всего"),
    "days_n": ("{n} jour(s)", "{n} day(s)", "{n} día(s)", "{n} Tag(e)", "{n} дн."),
    "times": ("{n} fois", "{n} times", "{n} veces", "{n}-mal", "{n} раз"),
    "now": ("Pour maintenant", "For right now", "Para ahora mismo", "Für jetzt", "Для этого часа"),
    "now_t": ("Ce que vous mettez d'habitude à cette heure-ci.", "What you usually play at this time.", "Lo que sueles poner a esta hora.", "Was du um diese Zeit meist spielst.", "То, что вы обычно включаете в это время."),
    "chain": ("Vos enchaînements", "Your sequences", "Tus secuencias", "Deine Abfolgen", "Ваши связки"),
    "chain_t": ("Des titres que vous lancez souvent l'un après l'autre.", "Titles you often play one after the other.", "Títulos que sueles poner uno tras otro.", "Titel, die du oft nacheinander spielst.", "Названия, которые вы включаете подряд."),
    "forgotten": ("Les oubliés", "Forgotten ones", "Olvidados", "Vergessen", "Забытое"),
    "forgotten_t": ("Vous les aimiez, et vous ne les avez pas joués depuis deux semaines.", "You loved them, and haven't played them for two weeks.", "Te gustaban y llevas dos semanas sin ponerlos.", "Du mochtest sie und hast sie zwei Wochen nicht gespielt.", "Вы их любили, но не включали две недели."),
    "memories": ("Souvenirs", "Memories", "Recuerdos", "Erinnerungen", "Воспоминания"),
    "ago7": ("Il y a une semaine", "A week ago", "Hace una semana", "Vor einer Woche", "Неделю назад"),
    "ago30": ("Il y a un mois", "A month ago", "Hace un mes", "Vor einem Monat", "Месяц назад"),
    "ago90": ("Il y a trois mois", "Three months ago", "Hace tres meses", "Vor drei Monaten", "Три месяца назад"),
    "ago365": ("Il y a un an", "A year ago", "Hace un año", "Vor einem Jahr", "Год назад"),
    "story": ("Votre année {y}", "Your {y}", "Tu {y}", "Dein {y}", "Ваш {y} год"),
    "story_t": ("Votre bilan en images, à faire défiler.", "Your recap, page by page.", "Tu resumen, página a página.", "Dein Rückblick zum Durchblättern.", "Итоги года по страницам."),
    "s_total": ("passées avec Cinevo", "spent with Cinevo", "con Cinevo", "mit Cinevo verbracht", "вместе с Cinevo"),
    "s_song": ("Votre morceau de l'année", "Your song of the year", "Tu canción del año", "Dein Song des Jahres", "Ваш трек года"),
    "s_video": ("Votre vidéo de l'année", "Your video of the year", "Tu vídeo del año", "Dein Video des Jahres", "Ваше видео года"),
    "s_day": ("Votre plus grosse journée", "Your biggest day", "Tu mayor día", "Dein stärkster Tag", "Ваш самый активный день"),
    "s_titles": ("titres différents", "different titles", "títulos distintos", "verschiedene Titel", "разных названий"),
    "s_end": ("Merci d'avoir passé cette année avec Cinevo.", "Thank you for spending this year with Cinevo.", "Gracias por pasar este año con Cinevo.", "Danke für dieses Jahr mit Cinevo.", "Спасибо, что провели этот год с Cinevo."),
    "month": ("Bilan : {m} {y}", "Recap: {m} {y}", "Resumen: {m} {y}", "Rückblick: {m} {y}", "Итоги: {m} {y}"),
    "month_t": ("Votre mois en images, visible jusqu'au 7.", "Your month, page by page, until the 7th.", "Tu mes, página a página, hasta el día 7.", "Dein Monat zum Durchblättern, bis zum 7.", "Итоги месяца, доступны до 7-го числа."),
    "m_song": ("Votre morceau du mois", "Your song of the month", "Tu canción del mes", "Dein Song des Monats", "Ваш трек месяца"),
    "m_video": ("Votre vidéo du mois", "Your video of the month", "Tu vídeo del mes", "Dein Video des Monats", "Ваше видео месяца"),
    "m_days": ("jours avec Cinevo", "days with Cinevo", "días con Cinevo", "Tage mit Cinevo", "дней с Cinevo"),
    "m_end": ("Un nouveau mois commence. Bonne écoute !", "A new month begins. Enjoy!", "Empieza un nuevo mes. ¡Disfruta!", "Ein neuer Monat beginnt. Viel Spaß!", "Начинается новый месяц. Приятного прослушивания!"),
    "year": ("Votre objectif {y}", "Your {y} goal", "Tu objetivo de {y}", "Dein Ziel für {y}", "Ваша цель на {y} год"),
    "year_new": ("Combien d'heures de musique et de vidéos cette année ? À vous de choisir.", "How many hours of music and video this year? You choose.", "¿Cuántas horas de música y vídeo este año? Tú eliges.", "Wie viele Stunden Musik und Video dieses Jahr? Du entscheidest.", "Сколько часов музыки и видео в этом году? Решать вам."),
    "year_pace": ("À ce rythme, environ {n} h à la fin de l'année.", "At this pace, about {n} h by the end of the year.", "A este ritmo, unas {n} h a final de año.", "In diesem Tempo etwa {n} Std. bis Jahresende.", "В таком темпе к концу года будет около {n} ч."),
    "year_done": ("Objectif de l'année atteint !", "Yearly goal reached!", "¡Objetivo del año cumplido!", "Jahresziel erreicht!", "Цель года достигнута!"),
    "hours_n": ("{n} h", "{n} h", "{n} h", "{n} Std.", "{n} ч"),
    "months": ("Mois par mois", "Month by month", "Mes a mes", "Monat für Monat", "По месяцам"),
    "months_t": ("Votre meilleur mois : {m} {y}, {t}.", "Your best month: {m} {y}, {t}.", "Tu mejor mes: {m} {y}, {t}.", "Dein bester Monat: {m} {y}, {t}.", "Лучший месяц: {m} {y}, {t}."),
    "less": ("moins d'une minute", "less than a minute", "menos de un minuto", "weniger als eine Minute", "меньше минуты"),
    "min": ("{n} min", "{n} min", "{n} min", "{n} Min.", "{n} мин"),
    "hour": ("{h} h {m} min", "{h} h {m} min", "{h} h {m} min", "{h} Std. {m} Min.", "{h} ч {m} мин"),
}

# identifiant : (emoji, but, titre, explication) — les textes dans l'ordre de LANGS.
BADGES = (
    ("first", "🎬", 1, ("Première lecture", "First play", "Primera reproducción", "Erste Wiedergabe", "Первый запуск"), ("Lire un premier titre", "Play a first title", "Reproducir un primer título", "Einen ersten Titel spielen", "Включить первое название")),
    ("hour", "⏱️", 1, ("Une heure", "One hour", "Una hora", "Eine Stunde", "Один час"), ("1 h de lecture", "1 h of playback", "1 h de reproducción", "1 Std. Wiedergabe", "1 ч воспроизведения")),
    ("ten", "🔟", 10, ("Dix heures", "Ten hours", "Diez horas", "Zehn Stunden", "Десять часов"), ("10 h de lecture", "10 h of playback", "10 h de reproducción", "10 Std. Wiedergabe", "10 ч воспроизведения")),
    ("hundred", "💯", 100, ("Cent heures", "A hundred hours", "Cien horas", "Hundert Stunden", "Сто часов"), ("100 h de lecture", "100 h of playback", "100 h de reproducción", "100 Std. Wiedergabe", "100 ч воспроизведения")),
    ("streak3", "🔥", 3, ("En route", "Warming up", "En marcha", "In Fahrt", "Разгон"), ("3 jours d'affilée", "3 days in a row", "3 días seguidos", "3 Tage am Stück", "3 дня подряд")),
    ("streak7", "⚡", 7, ("Semaine parfaite", "Perfect week", "Semana perfecta", "Perfekte Woche", "Идеальная неделя"), ("7 jours d'affilée", "7 days in a row", "7 días seguidos", "7 Tage am Stück", "7 дней подряд")),
    ("streak30", "🏆", 30, ("Mois parfait", "Perfect month", "Mes perfecto", "Perfekter Monat", "Идеальный месяц"), ("30 jours d'affilée", "30 days in a row", "30 días seguidos", "30 Tage am Stück", "30 дней подряд")),
    ("titles25", "🧭", 25, ("Curieux", "Curious", "Curioso", "Neugierig", "Любопытный"), ("25 titres différents", "25 different titles", "25 títulos distintos", "25 verschiedene Titel", "25 разных названий")),
    ("titles100", "🌍", 100, ("Tour du monde", "Around the world", "Vuelta al mundo", "Weltreise", "Кругосветка"), ("100 titres différents", "100 different titles", "100 títulos distintos", "100 verschiedene Titel", "100 разных названий")),
    ("repeat", "🔁", 10, ("En boucle", "On repeat", "En bucle", "Dauerschleife", "На повторе"), ("Un même titre 10 fois", "The same title 10 times", "Un mismo título 10 veces", "Derselbe Titel 10-mal", "Одно название 10 раз")),
    ("night", "🌙", 5, ("Oiseau de nuit", "Night owl", "Ave nocturna", "Nachteule", "Полуночник"), ("5 lectures après minuit", "5 plays after midnight", "5 reproducciones tras medianoche", "5 Wiedergaben nach Mitternacht", "5 запусков после полуночи")),
    ("early", "🌅", 5, ("Lève-tôt", "Early bird", "Madrugador", "Frühaufsteher", "Ранняя пташка"), ("5 lectures avant 7 h", "5 plays before 7 am", "5 reproducciones antes de las 7", "5 Wiedergaben vor 7 Uhr", "5 запусков до 7 утра")),
    ("marathon", "🏃", 90, ("Marathon", "Marathon", "Maratón", "Marathon", "Марафон"), ("90 min sur un même titre", "90 min on one title", "90 min en un mismo título", "90 Min. ein Titel", "90 мин одного названия")),
    ("bigday", "📈", 180, ("Grande journée", "Big day", "Gran día", "Großer Tag", "Большой день"), ("3 h en une journée", "3 h in one day", "3 h en un día", "3 Std. an einem Tag", "3 ч за день")),
    ("critic", "⭐", 5, ("Critique", "Critic", "Crítico", "Kritiker", "Критик"), ("5 notes données", "5 ratings given", "5 notas dadas", "5 Bewertungen", "5 оценок")),
    ("critic25", "🎖️", 25, ("Grand critique", "Top critic", "Gran crítico", "Starkritiker", "Главный критик"), ("25 notes données", "25 ratings given", "25 notas dadas", "25 Bewertungen", "25 оценок")),
)


def _number(value):
    try:
        value = float(value)
    except (TypeError, ValueError):
        return 0.0
    return value if math.isfinite(value) and value > 0 else 0.0


class _Say:
    def __init__(self, lang):
        self.k = LANGS.index(lang) if lang in LANGS else 1

    def __call__(self, key, **values):
        return self.pick(TEXTS[key], **values)

    def pick(self, texts, **values):
        text = texts[self.k]
        for name, value in values.items():
            text = text.replace("{" + name + "}", str(value))
        return text

    def spent(self, seconds):
        minutes = int(seconds // 60)
        if minutes < 1:
            return self("less") if seconds > 0 else self("min", n=0)
        return self("min", n=minutes) if minutes < 60 else self("hour", h=minutes // 60, m=minutes % 60)


def _clean(events):
    """Du plus récent au plus ancien, avec la date locale ; une lecture de moins de 8 s ne compte pas."""
    out = []
    for event in events or []:
        if not isinstance(event, dict):
            continue
        start, seconds, title = _number(event.get("start")), _number(event.get("seconds")), " ".join(str(event.get("title") or "").split())
        if not title or seconds < 8 or not start:
            continue
        try:
            when = datetime.datetime.fromtimestamp(start)
        except (OverflowError, OSError, ValueError):
            continue
        out.append({"path": str(event.get("path") or ""), "title": title, "video": bool(event.get("video")), "seconds": seconds, "when": when})
    return sorted(out, key=lambda e: e["when"], reverse=True)


def _days(days):
    out = {}
    for key, value in (days or {}).items():
        try:
            day = datetime.date.fromisoformat(str(key))
        except ValueError:
            continue
        value = value if isinstance(value, dict) else {}
        total = _number(value.get("video")) + _number(value.get("audio"))
        if total:
            out[day] = total
    return out


def _streaks(days, today):
    """Série en cours et meilleure série : au moins une minute par jour ; aujourd'hui n'est pas fini."""
    active = {day for day, total in days.items() if total >= 60}
    one = datetime.timedelta(days=1)
    day = today if today in active else today - one
    current = 0
    while day in active:
        current, day = current + 1, day - one
    best = run = 0
    last = None
    for day in sorted(active):
        run = run + 1 if last and day - last == one else 1
        best, last = max(best, run), day
    return current, max(best, current)


def _group(events):
    """Par fichier : titre, temps, nombre, dernière lecture."""
    out = {}
    for event in events:
        known = out.setdefault(event["path"], {"path": event["path"], "title": event["title"], "video": event["video"], "seconds": 0.0, "plays": 0, "last": event["when"]})
        known["seconds"] += event["seconds"]
        known["plays"] += 1
        known["last"] = max(known["last"], event["when"])
    return out


def _title(item, detail):
    return {"path": item["path"], "title": item["title"], "video": item["video"], "detail": detail}


def _challenge(say, events, reviews, now):
    today = now.date()
    mine = [e for e in events if e["when"].date() == today]
    before = {e["path"] for e in events if today - datetime.timedelta(days=14) <= e["when"].date() < today}
    choices = (
        ("c_three", len({e["path"] for e in mine if e["seconds"] >= 30}), 3),
        ("c_music", sum(e["seconds"] for e in mine if not e["video"]) / 60, 20),
        ("c_video", sum(e["seconds"] for e in mine if e["video"]) / 60, 10),
        ("c_rate", sum(1 for r in reviews if r["when"] == today and r["stars"]), 1),
        ("c_new", len({e["path"] for e in mine if e["seconds"] >= 30} - before), 1),
    )
    key, done, wanted = choices[today.toordinal() % len(choices)]
    done = min(int(done), wanted)
    return {"id": "challenge", "icon": "flag", "kind": "meter", "title": say("challenge"), "big": say(key),
            "text": say("challenge_done") if done >= wanted else f"{done} / {wanted}", "value": done / wanted}


def _badges(say, events, groups, days, total, best, reviews):
    rated = sum(1 for r in reviews if r["stars"])
    marks = {
        "first": len(events), "hour": total / 3600, "ten": total / 3600, "hundred": total / 3600,
        "streak3": best, "streak7": best, "streak30": best, "titles25": len(groups), "titles100": len(groups),
        "repeat": max((g["plays"] for g in groups.values()), default=0),
        "night": sum(1 for e in events if e["when"].hour < 4), "early": sum(1 for e in events if 4 <= e["when"].hour < 7),
        "marathon": max((e["seconds"] for e in events), default=0) / 60, "bigday": max(days.values(), default=0) / 60,
        "critic": rated, "critic25": rated,
    }
    items = [{"id": name, "emoji": emoji, "title": say.pick(title), "text": say.pick(text),
              "value": round(min(1.0, marks[name] / goal), 3), "done": marks[name] >= goal} for name, emoji, goal, title, text in BADGES]
    count = sum(item["done"] for item in items)
    return {"id": "badges", "icon": "medal", "kind": "badges", "title": say("badges"), "text": say("badges_n", n=count, m=len(items)), "items": items}


def _persona(say, events, groups):
    total = sum(e["seconds"] for e in events)
    if len(events) < 5 or total < 1800:
        return None
    share = lambda test: sum(e["seconds"] for e in events if test(e)) / total          # noqa: E731
    repeats = len(events) / max(1, len(groups))
    if share(lambda e: e["when"].hour >= 22 or e["when"].hour < 4) >= .45:
        name, emoji = "night", "🦉"
    elif share(lambda e: 4 <= e["when"].hour < 9) >= .4:
        name, emoji = "early", "🌅"
    elif repeats >= 3:
        name, emoji = "loyal", "💛"
    elif len(groups) >= 12 and repeats < 1.2:
        name, emoji = "explorer", "🧭"
    else:
        name, emoji = ("cinema", "🎬") if share(lambda e: e["video"]) >= .5 else ("music", "🎧")
    return {"id": "persona", "icon": "person", "kind": "text", "title": say("persona"), "big": emoji + "  " + say("p_" + name), "text": say("p_" + name + "_t")}


def _ledger(months):
    """Relevé mois par mois envoyé par l'app : (année, mois) → titres, comme _group."""
    out = {}
    for key, titles in (months.items() if isinstance(months, dict) else ()):
        try:
            first = datetime.date.fromisoformat(f"{key}-01")
        except ValueError:
            continue
        for path, item in (titles.items() if isinstance(titles, dict) else ()):
            seconds, title = _number(item.get("seconds")) if isinstance(item, dict) else 0, ""
            if seconds >= 8:
                title = " ".join(str(item.get("title") or "").split())
            if title:
                out.setdefault((first.year, first.month), {})[str(path)] = {
                    "path": str(path), "title": title, "video": bool(item.get("video")), "seconds": seconds, "plays": max(1, int(_number(item.get("plays"))))}
    return out


def _merged(lists):
    out = {}
    for titles in lists:
        for path, item in titles.items():
            known = out.setdefault(path, {**item, "seconds": 0.0, "plays": 0})
            known["seconds"] += item["seconds"]
            known["plays"] += item["plays"]
    return out


def _bests(say, groups, song, video):
    pages = []
    for is_video, emoji, key in ((False, "🎵", song), (True, "🎬", video)):
        best = max((g for g in groups.values() if g["video"] == is_video), key=lambda g: g["seconds"], default=None)
        if best:
            pages.append({"emoji": emoji, "big": best["title"], "small": say(key) + " · " + say.spent(best["seconds"])})
    return pages


def _month(say, ledger, days, now):
    """Le bilan du mois qui vient de finir, pendant la première semaine du suivant."""
    if now.day > 7:
        return None
    last = now.date().replace(day=1) - datetime.timedelta(days=1)
    totals = {day: total for day, total in days.items() if (day.year, day.month) == (last.year, last.month)}
    groups = ledger.get((last.year, last.month)) or {}
    if not groups or sum(totals.values()) < 600:
        return None
    name = say("month", m=MONTHS[say.k][last.month - 1], y=last.year)
    best = max(totals, key=totals.get)
    pages = [{"emoji": "🗓️", "big": say.spent(sum(totals.values())), "small": say("s_total")},
             {"emoji": "🎯", "big": str(len(groups)), "small": say("s_titles")}, *_bests(say, groups, "m_song", "m_video"),
             {"emoji": "🔥", "big": str(sum(1 for t in totals.values() if t >= 60)), "small": say("m_days")},
             {"emoji": "📅", "big": _date(best), "small": say("r_day") + " · " + say.spent(totals[best])},
             {"emoji": "🌱", "big": name, "small": say("m_end")}]
    return {"id": "month", "icon": "calendar", "kind": "story", "title": name, "text": say("month_t"), "pages": pages}


def _year(say, days, wanted, today):
    """L'objectif de l'année, en heures, et où mène le rythme actuel."""
    goal = min(YEAR_GOALS, key=lambda g: abs(g - wanted))
    done = sum(total for day, total in days.items() if day.year == today.year and day <= today)
    passed, length = today.timetuple().tm_yday, datetime.date(today.year, 12, 31).timetuple().tm_yday
    text = say("year_done") if done >= goal * 3600 else say("year_new") if passed < 14 or done < 600 else say("year_pace", n=max(1, round(done / passed * length / 3600)))
    return {"id": "year", "icon": "target", "kind": "goal", "title": say("year", y=today.year), "big": say.spent(done), "goal": goal, "choices": list(YEAR_GOALS),
            "labels": [say("hours_n", n=g) for g in YEAR_GOALS], "value": round(min(1.0, done / 3600 / goal), 3), "text": text}


def _months(say, days, today):
    """Les douze derniers mois, côte à côte."""
    names = [divmod(today.year * 12 + today.month - 1 - back, 12) for back in range(11, -1, -1)]
    values = [sum(total for day, total in days.items() if (day.year, day.month - 1) == name) for name in names]
    if sum(value >= 60 for value in values) < 2:
        return None
    peak = values.index(max(values))
    return {"id": "months", "icon": "calendar", "kind": "bars", "title": say("months"), "values": [round(value / 60, 1) for value in values], "peak": peak,
            "text": say("months_t", m=MONTHS[say.k][names[peak][1]], y=names[peak][0], t=say.spent(values[peak])),
            "labels": [MONTHS[say.k][month][:3] for _, month in names[::3]]}


def _date(day):
    return day.strftime("%d/%m/%Y")


def _story(say, events, ledger, days, now):
    """Le bilan de l'année ; en janvier, encore celui de l'année qui vient de finir."""
    year = now.year - 1 if now.month == 1 else now.year
    mine = [e for e in events if e["when"].year == year]
    totals = {day: total for day, total in days.items() if day.year == year}
    # Le relevé va plus loin que l'historique, qui s'arrête aux 400 dernières lectures.
    groups = _merged(titles for (y, _m), titles in ledger.items() if y == year) or _group(mine)
    if not groups or sum(totals.values()) < 600:
        return None
    pages = [{"emoji": "✨", "big": say.spent(sum(totals.values())), "small": say("s_total")},
             {"emoji": "🎯", "big": str(len(groups)), "small": say("s_titles")}]
    pages += _bests(say, groups, "s_song", "s_video")
    day = max(totals, key=totals.get)
    pages.append({"emoji": "📅", "big": _date(day), "small": say("s_day") + " · " + say.spent(totals[day])})
    persona = _persona(say, mine, _group(mine))
    if persona:
        pages.append({"emoji": persona["big"].split("  ")[0], "big": persona["big"].split("  ")[1], "small": persona["text"]})
    pages.append({"emoji": "💚", "big": say("story", y=year), "small": say("s_end")})
    return {"id": "story", "icon": "sparkles", "kind": "story", "title": say("story", y=year), "text": say("story_t"), "pages": pages}


def _chains(events):
    """Morceaux souvent lancés à la suite : B commence moins de 20 min après A, au moins deux fois."""
    pairs = {}
    for later, earlier in zip(events, events[1:]):
        gap = (later["when"] - earlier["when"]).total_seconds() - earlier["seconds"]
        if later["path"] != earlier["path"] and not later["video"] and not earlier["video"] and gap < 1200:
            known = pairs.setdefault((earlier["path"], later["path"]), [0, earlier, later])
            known[0] += 1
    return sorted((p for p in pairs.values() if p[0] >= 2), key=lambda p: -p[0])[:4]


def build(args, now=None):
    now = now or datetime.datetime.now()
    today, say = now.date(), _Say(str(args.get("lang") or "fr")[:2])
    events, days = _clean(args.get("events")), _days(args.get("days"))
    reviews = []
    for review in args.get("reviews") or []:
        try:
            reviews.append({"stars": int(_number(review.get("stars"))), "when": datetime.datetime.fromtimestamp(_number(review.get("date"))).date()})
        except (AttributeError, OverflowError, OSError, ValueError):
            continue
    total = max(_number(args.get("total")), sum(days.values()))
    groups, (streak, best) = _group(events), _streaks(days, today)
    active = sum(1 for value in days.values() if value >= 60)
    blocks = []

    ledger = _ledger(args.get("months"))
    blocks += [story for story in (_story(say, events, ledger, days, now), _month(say, ledger, days, now)) if story]

    # Niveau n atteint à 30·n·(n−1) points : de plus en plus long, jamais bloqué.
    points = int(total // 60) + 10 * active + 20 * sum(1 for r in reviews if r["stars"])
    level = int((1 + math.sqrt(1 + points / 7.5)) / 2)
    low, high = 30 * level * (level - 1), 30 * level * (level + 1)
    rank = sum(level >= step for step in (3, 6, 10, 15, 25))
    header = {"level": level, "name": say("level", n=level), "rank": say(f"rank{rank}"), "value": round((points - low) / (high - low), 3)}
    blocks.append({"id": "level", "icon": "star", "kind": "meter", "title": header["name"], "big": header["rank"], "value": header["value"],
                   "text": say("level_left", n=high - points, m=level + 1), "note": say("level_how")})

    goal = int(_number(args.get("goal"))) or 30
    goal = min(GOALS, key=lambda g: abs(g - goal))
    done = days.get(today, 0.0)
    blocks.append({"id": "goal", "icon": "target", "kind": "goal", "title": say("goal"), "big": say.spent(done), "goal": goal, "choices": list(GOALS),
                   "labels": [say("min", n=g) for g in GOALS], "value": round(min(1.0, done / 60 / goal), 3),
                   "text": say("goal_done") if done >= goal * 60 else say("goal_left", t=say.spent(math.ceil((goal * 60 - done) / 60) * 60))})
    blocks.append(_year(say, days, int(_number(args.get("yearGoal"))) or 100, today))
    blocks.append(_challenge(say, events, reviews, now))
    blocks.append(_badges(say, events, groups, days, total, best, reviews))

    hour = now.hour + now.minute / 60
    near = lambda e: min(abs(e["when"].hour + e["when"].minute / 60 - hour), 24 - abs(e["when"].hour + e["when"].minute / 60 - hour)) <= 1.5   # noqa: E731
    usual = sorted((g for g in _group([e for e in events if near(e) and e["when"].date() != today]).values()), key=lambda g: (-g["plays"], -g["seconds"]))[:8]
    if len(usual) >= 3:
        blocks.append({"id": "now", "icon": "clock", "kind": "titles", "title": say("now"), "text": say("now_t"),
                       "items": [_title(g, say("times", n=g["plays"])) for g in usual], "playall": not any(g["video"] for g in usual)})

    old = [g for g in groups.values() if (today - g["last"].date()).days >= 14 and (g["plays"] >= 2 or g["seconds"] >= 600)]
    if old:
        old.sort(key=lambda g: -g["seconds"])
        blocks.append({"id": "forgotten", "icon": "heart", "kind": "titles", "title": say("forgotten"), "text": say("forgotten_t"),
                       "items": [_title(g, _date(g["last"].date())) for g in old[:6]], "playall": False})

    memories = []
    for gap in (365, 90, 30, 7):
        past = _group([e for e in events if (today - e["when"].date()).days == gap])
        if past:
            memories.append(_title(max(past.values(), key=lambda g: g["seconds"]), say(f"ago{gap}")))
    if memories:
        blocks.append({"id": "memories", "icon": "history", "kind": "titles", "title": say("memories"), "text": "", "items": memories, "playall": False})

    chains = _chains(events)
    if chains:
        blocks.append({"id": "chain", "icon": "link", "kind": "rows", "title": say("chain"), "text": say("chain_t"),
                       "items": [{"label": f'{a["title"]}  →  {b["title"]}', "value": say("times", n=n)} for n, a, b in chains]})

    persona = _persona(say, events, groups)
    if persona:
        blocks.append(persona)
    if events:
        hours = [0.0] * 24
        for event in events:
            hours[event["when"].hour] += event["seconds"]
        peak = hours.index(max(hours))
        blocks.append({"id": "clock", "icon": "clock", "kind": "bars", "title": say("clock"), "text": say("clock_peak", h=peak),
                       "values": [round(value / 60, 1) for value in hours], "labels": ["0", "6", "12", "18"], "peak": peak})
    months = _months(say, days, today)
    if months:
        blocks.append(months)
    if days:
        monday = today - datetime.timedelta(days=today.weekday() + 77)
        cells = []
        for k in range(84):
            day = monday + datetime.timedelta(days=k)
            minutes = days.get(day, 0) / 60
            cells.append(-1 if day > today else 0 if minutes < 1 else 1 if minutes < 15 else 2 if minutes < 45 else 3 if minutes < 120 else 4)
        blocks.append({"id": "calendar", "icon": "calendar", "kind": "grid", "title": say("calendar"),
                       "text": say("calendar_n", n=sum(1 for c in cells if c > 0)), "cells": cells})
        top = max(days, key=days.get)
        rows = [{"label": say("r_day"), "value": say.spent(days[top]) + " · " + _date(top)}, {"label": say("r_streak"), "value": say("days_n", n=best)}]
        if events:
            longest, repeated = max(events, key=lambda e: e["seconds"]), max(groups.values(), key=lambda g: g["plays"])
            rows.append({"label": say("r_session"), "value": say.spent(longest["seconds"]) + " · " + longest["title"][:60]})
            if repeated["plays"] >= 2:
                rows.append({"label": say("r_repeat"), "value": say("times", n=repeated["plays"]) + " · " + repeated["title"][:60]})
        blocks.append({"id": "records", "icon": "trophy", "kind": "rows", "title": say("records"), "text": "", "items": rows})
    return {"level": header, "streak": streak, "blocks": blocks}
