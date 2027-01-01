"""« Découvertes » de Mon espace : bilan, niveau, objectif, défi, succès… calculés par faxel.core.insights, dessinés ici."""

from PySide6.QtCore import QRectF, QSettings, Qt
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPen
from PySide6.QtWidgets import QDialog, QFrame, QGridLayout, QHBoxLayout, QLabel, QPushButton, QSizePolicy, QVBoxLayout, QWidget

from .. import i18n, theme
from ..i18n import L


def _label(text, style="", muted=False):
    label = QLabel(text)
    label.setTextFormat(Qt.TextFormat.PlainText)
    label.setWordWrap(True)
    label.setStyleSheet(style)
    if muted:
        label.setObjectName("subtitle")
    return label


class _Drawn(QWidget):
    """Barre, heures, calendrier ou succès : un seul dessin, sans fichier d'image."""

    def __init__(self, kind, data, height):
        super().__init__()
        self.kind, self.data = kind, data
        self.setFixedHeight(height)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Fixed)

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(Qt.PenStyle.NoPen)
        getattr(self, "_" + self.kind)(painter, QColor(theme.accent()), QColor(theme.colors()["surface2"]))
        painter.end()

    def _meter(self, painter, accent, soft):
        painter.setBrush(soft)
        painter.drawRoundedRect(QRectF(0, 1, self.width(), 8), 4, 4)
        painter.setBrush(accent)
        if self.data > 0:
            painter.drawRoundedRect(QRectF(0, 1, max(8, self.width() * min(1, self.data)), 8), 4, 4)

    def _bars(self, painter, accent, soft):
        values, most = self.data["values"], max(1, *self.data["values"])
        step = self.width() / max(1, len(values))
        for k, value in enumerate(values):
            color = QColor(accent)
            color.setAlphaF(1.0 if k == self.data.get("peak") else .45 if value > 0 else .12)
            tall = max(4, 80 * value / most)
            painter.setBrush(color)
            painter.drawRoundedRect(QRectF(k * step + 1.5, 82 - tall, step - 3, tall), 3, 3)
        painter.setPen(QColor(theme.colors()["muted"]))
        for k, name in enumerate(self.data["labels"]):
            painter.drawText(QRectF(k * self.width() / len(self.data["labels"]) + 2, 84, 40, 18), Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignVCenter, name)

    def _grid(self, painter, accent, soft):
        side = min(18.0, self.width() / 12 - 4)
        for k, level in enumerate(self.data):
            if level < 0:
                continue
            color = QColor(accent if level else soft)
            if level:
                color.setAlphaF(min(1, .25 + .1875 * level))
            painter.setBrush(color)
            painter.drawRoundedRect(QRectF(k // 7 * (side + 4), k % 7 * (side + 4), side, side), 4, 4)

    def _badge(self, painter, accent, soft):
        middle, item = self.width() / 2, self.data
        ring = QRectF(middle - 25, 3, 50, 50)
        painter.setBrush(Qt.BrushStyle.NoBrush)
        painter.setPen(QPen(soft, 4))
        painter.drawEllipse(ring)
        painter.setPen(QPen(accent, 4, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        if item["value"] > 0:
            painter.drawArc(ring, 90 * 16, int(-360 * 16 * item["value"]))
        painter.setOpacity(1 if item["done"] else .35)
        font = QFont(painter.font())
        font.setPixelSize(22)
        painter.setFont(font)
        painter.setPen(QColor(theme.colors()["text"]))
        painter.drawText(ring, Qt.AlignmentFlag.AlignCenter, item["emoji"])


class StoryDialog(QDialog):
    """Le bilan de l'année : un clic avance, à gauche on revient."""
    COLORS = (("#0D9488", "#4338CA"), ("#F97316", "#DB2777"), ("#7C3AED", "#2563EB"), ("#0F766E", "#16A34A"), ("#DC2626", "#7C3AED"), ("#1D4ED8", "#020617"))

    def __init__(self, parent, title, pages):
        super().__init__(parent)
        self.pages, self.page = pages, 0
        self.setWindowTitle(title)
        self.resize(460, 680)
        self.setCursor(Qt.CursorShape.PointingHandCursor)

    def step(self, by):
        self.page += by
        if self.page >= len(self.pages):
            self.accept()
        self.page = max(0, min(self.page, len(self.pages) - 1))
        self.update()

    def mousePressEvent(self, event):
        self.step(-1 if event.position().x() < self.width() / 3 else 1)

    def keyPressEvent(self, event):
        if event.key() in (Qt.Key.Key_Right, Qt.Key.Key_Space, Qt.Key.Key_Return):
            self.step(1)
        elif event.key() == Qt.Key.Key_Left:
            self.step(-1)
        else:
            super().keyPressEvent(event)

    def paintEvent(self, _event):
        painter, page = QPainter(self), self.pages[self.page]
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        gradient = QLinearGradient(0, 0, self.width(), self.height())
        first, last = self.COLORS[self.page % len(self.COLORS)]
        gradient.setColorAt(0, QColor(first))
        gradient.setColorAt(1, QColor(last))
        painter.fillRect(self.rect(), gradient)
        wide, flags = self.width() - 64, Qt.AlignmentFlag.AlignHCenter | Qt.TextFlag.TextWordWrap
        painter.setPen(QColor("white"))
        for text, top, tall, size, weight, align in ((page["emoji"], .2, .18, 84, 400, Qt.AlignmentFlag.AlignVCenter), (page["big"], .4, .26, 34, 800, Qt.AlignmentFlag.AlignVCenter),
                                                     (page["small"], .68, .16, 18, 500, Qt.AlignmentFlag.AlignTop)):
            font = QFont(painter.font())
            font.setPixelSize(size)
            font.setWeight(QFont.Weight(weight))
            painter.setFont(font)
            painter.drawText(QRectF(32, self.height() * top, wide, self.height() * tall), flags | align, text)
        painter.setPen(Qt.PenStyle.NoPen)
        left = self.width() / 2 - len(self.pages) * 8
        for k in range(len(self.pages)):
            painter.setBrush(QColor(255, 255, 255, 255 if k == self.page else 100))
            painter.drawEllipse(QRectF(left + k * 16, self.height() - 44, 8, 8))
        painter.end()


class Discoveries(QWidget):
    """Les cartes, sur deux colonnes équilibrées."""

    def __init__(self, window, on_level):
        super().__init__()
        self.window_, self.on_level, self.known = window, on_level, None
        self.outer = QVBoxLayout(self)
        self.outer.setContentsMargins(0, 0, 0, 0)
        self.body = None

    def refresh(self):
        space = self.window_.space
        journal = space.journal
        self.window_.engine.call_async("insights", self._show, events=[dict(e) for e in journal.events], days={k: dict(v) for k, v in journal.days.items()},
                                       reviews=[{"stars": r.get("stars"), "date": r.get("date")} for r in space.reviews.values()],
                                       total=journal.video + journal.audio, goal=int(QSettings().value("dailyGoal", 30) or 30),
                                       yearGoal=int(QSettings().value("yearGoal", 100) or 100), months={m: {p: dict(t) for p, t in v.items()} for m, v in journal.ledger.months.items()}, lang=i18n.code())

    def _show(self, result):
        blocks = result.get("blocks")
        if not blocks:
            return
        if self.on_level:
            self.on_level(result["level"])
        if result == self.known:             # rien n'a changé : on ne redessine pas
            return
        self.known = result
        if self.body:
            self.outer.removeWidget(self.body)
            self.body.hide()
            self.body.deleteLater()
        self.body = QWidget()
        self.outer.addWidget(self.body)
        whole = QVBoxLayout(self.body)
        whole.setContentsMargins(0, 0, 0, 0)
        whole.setSpacing(12)
        for block in blocks:
            if block["kind"] == "story":
                whole.addWidget(self._story(block))
        row = QHBoxLayout()
        row.setSpacing(12)
        columns, weights = [QVBoxLayout(), QVBoxLayout()], [0, 0]
        for column in columns:
            column.setSpacing(12)
            row.addLayout(column, 1)
        whole.addLayout(row)
        for block in blocks:
            if block["kind"] != "story":
                side = 0 if weights[0] <= weights[1] else 1
                weights[side] += {"badges": 3 + 2 * -(-len(block.get("items") or []) // 4), "quiz": 5, "titles": 2 + len(block.get("items") or []), "grid": 5, "bars": 4}.get(block["kind"], 3)
                columns[side].addWidget(self._card(block))
        for column in columns:
            column.addStretch(1)

    def _story(self, block):
        button = QPushButton("✨   " + block["title"] + "   ·   " + block["text"])
        button.setMinimumHeight(64)
        button.setCursor(Qt.CursorShape.PointingHandCursor)
        button.setStyleSheet(f"QPushButton{{background:qlineargradient(x1:0,y1:0,x2:1,y2:1,stop:0 {theme.accent()},stop:1 #7C3AED); color:white; border:none;"
                             "border-radius:16px; font-size:17px; font-weight:800; text-align:left; padding:0 22px;}")
        button.clicked.connect(lambda _c=False: StoryDialog(self.window_, block["title"], block["pages"]).open())
        return button

    def _card(self, block):
        card = QFrame()
        card.setObjectName("card")
        box = QVBoxLayout(card)
        box.setContentsMargins(18, 14, 18, 16)
        box.setSpacing(8)
        head = QHBoxLayout()
        name = _label(block["title"])
        name.setObjectName("section")
        head.addWidget(name, 1)
        kind = block["kind"]
        items = block.get("items") or []
        if block.get("playall"):
            play = QPushButton(L("Tout lire"))
            play.setObjectName("primary")
            if kind == "live":
                play.setText("▶   " + L("En direct"))
                play.clicked.connect(lambda _c=False: self._live([i["path"] for i in items], items[0]["at"]))
            else:
                play.clicked.connect(lambda _c=False: self._play([i["path"] for i in items]))
            head.addWidget(play)
        box.addLayout(head)
        if block.get("big"):
            box.addWidget(_label(block["big"], "font-size:19px; font-weight:700;"))
        if kind in ("meter", "goal", "live"):
            box.addWidget(_Drawn("meter", block["value"], 10))
        if kind == "goal":
            choices = QHBoxLayout()
            for minutes, text in zip(block["choices"], block["labels"]):
                button = QPushButton(text)
                button.setCheckable(True)
                button.setChecked(minutes == block["goal"])
                button.setStyleSheet(theme.toggle())
                button.clicked.connect(lambda _c=False, m=minutes: [QSettings().setValue("yearGoal" if block["id"] == "year" else "dailyGoal", m), self.refresh()])
                choices.addWidget(button)
            box.addLayout(choices)
        elif kind == "badges":
            grid = QGridLayout()
            grid.setVerticalSpacing(10)
            for k, item in enumerate(items):
                cell = QWidget()
                column = QVBoxLayout(cell)
                column.setContentsMargins(0, 0, 0, 0)
                column.setSpacing(4)
                column.addWidget(_Drawn("badge", item, 58))
                text = _label(item["title"], "font-size:11px;", not item["done"])
                text.setAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignTop)
                column.addWidget(text)
                cell.setToolTip(f'{item["text"]} · {int(item["value"] * 100)} %')
                grid.addWidget(cell, k // 4, k % 4)
            box.addLayout(grid)
        elif kind == "quiz":
            self._quiz(box, block)
        elif kind == "bars":
            box.addWidget(_Drawn("bars", block, 104))
        elif kind == "grid":
            box.addWidget(_Drawn("grid", block["cells"], 156))
        elif kind == "rows":
            for item in items:
                row = QHBoxLayout()
                row.addWidget(_label(item["label"]), 1)
                value = _label(item["value"], "font-weight:700;")
                value.setAlignment(Qt.AlignmentFlag.AlignRight | Qt.AlignmentFlag.AlignVCenter)
                row.addWidget(value, 1)
                box.addLayout(row)
        elif kind in ("titles", "live"):
            for item in items:
                metrics = self.fontMetrics()
                button = QPushButton(("▶   " if item["video"] else "♫   ") + metrics.elidedText(item["title"], Qt.TextElideMode.ElideRight, 300) + "   ·   " + item["detail"])
                button.setToolTip(item["title"])
                button.setStyleSheet("text-align:left; padding:8px 12px;")
                button.clicked.connect(lambda _c=False, path=item["path"]: self._live([path], 0) if kind == "live" else self._play([path]))
                box.addWidget(button)
        if block.get("text"):
            box.addWidget(_label(block["text"], muted=True))
        if block.get("note"):
            box.addWidget(_label(block["note"], "font-size:11px;", True))
        return card

    def _quiz(self, box, block):
        """Une réponse, puis la bonne s'allume."""
        buttons, verdict = [], _label("", "font-weight:700;")
        verdict.hide()

        def answer(chosen):
            for button, item in zip(buttons, block["items"]):
                button.setEnabled(False)
                if item["done"] or button is buttons[chosen]:
                    button.setText(("✓   " if item["done"] else "✗   ") + button.text())
                    button.setStyleSheet("text-align:left; padding:9px 12px; color:white; background:" + ("#16A34A" if item["done"] else "#DC2626"))
            verdict.setText(block["labels"][0 if block["items"][chosen]["done"] else 1])
            verdict.show()
        for k, item in enumerate(block["items"]):
            button = QPushButton(self.fontMetrics().elidedText(item["title"], Qt.TextElideMode.ElideRight, 340))
            button.setToolTip(item["title"])
            button.setStyleSheet("text-align:left; padding:9px 12px;")
            button.clicked.connect(lambda _c=False, k=k: answer(k))
            buttons.append(button)
            box.addWidget(button)
        box.addWidget(verdict)

    def _play(self, paths):
        import os
        found = [path for path in paths if os.path.exists(path)]
        if not found:
            self.window_.toast(L("Ce fichier n'est plus dans la bibliothèque."))
        elif len(found) == 1:
            self.window_.play_path(found[0])
        elif all(self._is_video(path) for path in found):
            self.window_.play_videos(found, 0)
        else:
            self.window_.play_audio(found, 0)

    def _live(self, paths, start):
        """« Ma TV » : en direct (`start`, en secondes) ou depuis le début, jamais là où la vidéo avait été laissée."""
        import os
        found = [path for path in paths if os.path.exists(path)]
        start = int(start * 1000) if found and found[0] == paths[0] else 0
        if found and self._is_video(found[0]):
            self.window_.video.pending_start = (found[0], start)
        self._play(found)
        if found and start > 5000 and not self._is_video(found[0]):
            from PySide6.QtCore import QTimer
            player = self.window_.audio_engine.player
            QTimer.singleShot(500, self.window_, lambda: player.setPosition(start))

    def _is_video(self, path):
        from ..util import is_audio
        entry = next((e for e in (self.window_.engine.library or {}).get("entries") or [] if e.get("filepath") == path), None)
        return bool(entry) and not is_audio(entry)


class Ideas(Discoveries):
    """« Idées du moment » : quoi lancer selon le temps libre (faxel.core.ideas), avec les mêmes cartes."""

    def __init__(self, window, tv=False, club=False):
        super().__init__(window, None)
        import random
        self.tv, self.club = tv, club
        self.minutes, self.seed, self.asked = int(QSettings().value("ideaMinutes", 30) or 30), random.randint(1, 10 ** 6), 0
        bar = QFrame()
        bar.setObjectName("card")
        box = QVBoxLayout(bar)
        box.setContentsMargins(18, 14, 18, 16)
        name = _label(L("Combien de temps avez-vous ?"))
        name.setObjectName("section")
        box.addWidget(name)
        self.row = QHBoxLayout()
        box.addLayout(self.row)
        self.outer.addWidget(bar)
        self.outer.setSpacing(12)
        self.buttons = {}
        if tv:                               # les programmes avancent : la page suit
            from PySide6.QtCore import QTimer
            name.setText(L("Vos chaînes tournent en continu : lancez-en une, vous arrivez en plein programme. Touchez un titre pour le voir depuis le début."))
            name.setObjectName("subtitle")
            timer = QTimer(self)
            timer.timeout.connect(self.refresh)
            timer.start(30_000)
        if club:
            name.setText(L("Classements, quiz, bingo et cassette, faits avec votre bibliothèque."))
            name.setObjectName("subtitle")
            again = QPushButton(L("Nouveau tirage"))
            again.setObjectName("primary")
            again.clicked.connect(self._again)
            self.row.addWidget(again)
            self.row.addStretch(1)

    def refresh(self):
        from ..suitcase import library_videos
        engine = self.window_.engine
        library = engine.library or {}
        hidden = {item.get("filepath") for item in library.get("vault") or []}
        facts = {entry.get("filepath"): entry for entry in library.get("entries") or []}
        videos = library_videos(self.window_)
        for video in videos:
            video.update(uploader=facts[video["path"]].get("uploader") or "", date=facts[video["path"]].get("date") or "")
        from ..util import is_audio
        songs = [{"path": path, "title": entry.get("title") or "", "duration": entry.get("duration") or 0, "uploader": entry.get("uploader") or "", "date": entry.get("date") or ""}
                 for path, entry in facts.items() if path and path not in hidden and is_audio(entry) and entry.get("exists", True) and not entry.get("is_folder")]
        self.asked += 1
        turn = self.asked
        engine.call_async("ideas", lambda result: turn == self.asked and self._found(result), videos=videos, songs=songs,
                          events=[dict(e) for e in self.window_.space.journal.events], minutes=self.minutes, seed=self.seed, lang=i18n.code(), do="tv" if self.tv else "club" if self.club else "ideas",
                          days={k: dict(v) for k, v in self.window_.space.journal.days.items()},
                          rated=[r.get("date") for r in self.window_.space.reviews.values() if r.get("stars")])

    def _found(self, result):
        if not self.buttons and result.get("times"):
            for time in result["times"]:
                button = QPushButton(time["label"])
                button.setCheckable(True)
                button.setStyleSheet(theme.toggle())
                button.clicked.connect(lambda _c=False, m=time["minutes"]: self._choose(m))
                self.row.addWidget(button)
                self.buttons[time["minutes"]] = button
            more = QPushButton(L("Autres idées"))
            more.setObjectName("primary")
            more.clicked.connect(self._again)
            self.row.addWidget(more)
            self.row.addStretch(1)
        for minutes, button in self.buttons.items():
            button.setChecked(minutes == self.minutes)
        self._show(result)

    def _choose(self, minutes):
        self.minutes = minutes
        QSettings().setValue("ideaMinutes", minutes)
        self.refresh()

    def _again(self):
        self.seed += 1
        self.refresh()


class IdeasDialog(QDialog):
    def __init__(self, window, tv=False, club=False):
        super().__init__(window)
        from PySide6.QtWidgets import QScrollArea
        self.setWindowTitle(L("Ma TV") if tv else L("Jeux et tops") if club else L("Idées du moment"))
        self.resize(900, 720)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        inside = QWidget()
        column = QVBoxLayout(inside)
        column.setContentsMargins(22, 20, 22, 20)
        self.ideas = Ideas(window, tv, club)
        column.addWidget(self.ideas)
        column.addStretch(1)
        scroll.setWidget(inside)
        layout.addWidget(scroll)
        # Une lecture lancée depuis ici : la fenêtre s'efface devant le lecteur.
        play = self.ideas._play
        self.ideas._play = lambda paths: (play(paths), self.accept())
        self.ideas.refresh()
