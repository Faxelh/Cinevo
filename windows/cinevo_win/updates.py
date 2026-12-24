"""Mises à jour de Cinevo Windows : carte « Nouvelle version », rappel discret et « Quoi de neuf ».

Même présentation que sur iPhone et Android :
  * une carte avec la version, la date, la taille et les changements classés en
    Nouveautés / Correctifs / Plus rapide ;
  * « Plus tard » remet la proposition à demain et laisse une pastille discrète dans la barre latérale ;
  * « Ignorer cette version » attend la suivante ;
  * après l'installation, « Quoi de neuf » montre ce qui a changé depuis la version d'avant.
"""

from __future__ import annotations

import datetime
import hashlib
import json
import os
import re
import tempfile
import time
import urllib.request

from PySide6.QtCore import QSettings, Qt, QThread, Signal
from PySide6.QtGui import QColor, QFont, QLinearGradient, QPainter, QPainterPath
from PySide6.QtWidgets import (QDialog, QFrame, QHBoxLayout, QLabel, QProgressBar, QPushButton, QScrollArea,
                               QVBoxLayout, QWidget)

from . import theme
from .i18n import L

REPO = "Faxelh/Cinevo"
# Même historique que l'iPhone et Android (points pour les utilisateurs, traduits) ; les points
# propres à Windows y ont la plateforme « windows ».
CHANGES_URL = f"https://raw.githubusercontent.com/{REPO}/main/ios/Resources/historique.json"
SNOOZE_HOURS = 24

# -- classement des changements -----------------------------------------------

_FIX = re.compile(r"corrig|bug|plant|crash|répar|réglé|erreur|échou|figé|écran noir|bloqu|ne s'ouvr|disparai|"
                  r"n'appara|ne marchait|ne fonctionn|fixed|fix ", re.I)
_PERF = re.compile(r"rapide|fluide|perform|batterie|chauff|mémoire|lenteur|plus léger|économ|"
                   r"faster|smooth", re.I)

KINDS = ("new", "fix", "perf")


def classify(text: str) -> str:
    """« fix » pour un correctif, « perf » pour la vitesse, sinon « new »."""
    if _FIX.search(text):
        return "fix"
    if _PERF.search(text):
        return "perf"
    return "new"


def kind_style(kind):
    """(titre, glyphe Windows, couleur) d'une catégorie."""
    return {
        "new": (L("Nouveautés"), "\uE735", "#8B5CF6"),
        "fix": (L("Correctifs"), "\uE90F", "#10B981"),
        "perf": (L("Plus rapide"), "\uE945", "#F59E0B"),
    }[kind]


def _parse_date(text):
    text = (text or "").strip().rstrip("Z")
    for pattern in ("%Y-%m-%dT%H:%M:%S", "%Y-%m-%dT%H:%M", "%Y-%m-%d"):
        try:
            return datetime.datetime.strptime(text, pattern).replace(tzinfo=datetime.timezone.utc)
        except ValueError:
            continue
    return None


def decode_changes(entries):
    """Entrées d'HISTORIQUE.json qui concernent Windows, les plus récentes d'abord.
    Chaque ligne peut avoir sa propre heure de mise en ligne (« date » du point)."""
    result = []
    for entry in entries or []:
        when = _parse_date(entry.get("date"))
        items = [item for item in entry.get("items") or []
                 if (item.get("plateforme") or "tous").lower() in ("windows", "tous") and item.get("texte")]
        if when and items:
            from . import i18n
            code = i18n.code()
            result.append({"date": when, "title": (entry.get("titre_" + code) if code != "fr" else None) or entry.get("titre") or "",
                           "lines": [(item.get(code) if code != "fr" else None) or item["texte"] for item in items],
                           "times": [_parse_date(item.get("date")) for item in items]})
    result.sort(key=lambda e: e["date"], reverse=True)
    return result


def _keep(change, keep):
    indices = [i for i in range(len(change["lines"])) if keep(i)]
    times = change.get("times") or [None] * len(change["lines"])
    return dict(change, lines=[change["lines"][i] for i in indices], times=[times[i] for i in indices])


def local_time(when):
    """« 23/12/2026 · 20:44:12 » à l'heure de l'ordinateur."""
    return when.astimezone().strftime("%d/%m/%Y · %H:%M:%S") if when else ""


def bundled_changes():
    from .app import resource
    for path in (resource("historique.json"), resource("..", "ios", "Resources", "historique.json")):
        try:
            with open(path, encoding="utf-8") as handle:
                return decode_changes(json.load(handle))
        except (OSError, ValueError):
            continue
    return []


def since(changes, when):
    """Lignes mises en ligne après `when`, ligne par ligne (une carte peut mélanger anciens et nouveaux points)."""
    if when is None:
        return changes[:1]
    result = []
    for change in changes:
        times = change.get("times") or [None] * len(change["lines"])
        kept = _keep(change, lambda i: (times[i] or change["date"]) > when)
        if kept["lines"]:
            result.append(kept)
    return result


def pending(remote):
    """Les vrais nouveaux points de la version en ligne : ceux qui ne sont pas dans l'app installée."""
    installed = {line for change in bundled_changes() for line in change["lines"]}
    result = []
    for change in remote:
        kept = _keep(change, lambda i: change["lines"][i] not in installed)
        if kept["lines"]:
            result.append(kept)
    return result


def grouped(changes):
    """{"new": [...], "fix": [...], "perf": [...]} sans doublons, dans l'ordre."""
    groups = {kind: [] for kind in KINDS}
    seen = set()
    for change in changes:
        for line in change["lines"]:
            if line in seen:
                continue
            seen.add(line)
            groups[classify(line)].append(line)
    return groups


def relative(when):
    """« il y a 3 h », « hier », « il y a 4 jours »."""
    if when is None:
        return ""
    seconds = (datetime.datetime.now(datetime.timezone.utc) - when).total_seconds()
    if seconds < 3600:
        return L("il y a {n} min", n=max(1, int(seconds // 60)))
    if seconds < 86400:
        return L("il y a {n} h", n=int(seconds // 3600))
    if seconds < 172800:
        return L("hier")
    return L("il y a {n} jours", n=int(seconds // 86400))


def megabytes(size):
    return f"{size / 1_048_576:.0f} Mo".replace(".", ",") if size else ""


# -- vérification en ligne -------------------------------------------------------

class UpdateCheck(QThread):
    """Dernière release windows-N, avec sa taille, sa date et l'historique en ligne."""
    found = Signal(dict)

    def _json(self, url):
        request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": "Cinevo"})
        with urllib.request.urlopen(request, timeout=12) as response:
            return json.loads(response.read().decode("utf-8"))

    def run(self):
        try:
            releases = self._json(f"https://api.github.com/repos/{REPO}/releases?per_page=30")
        except Exception:  # noqa: BLE001
            self.found.emit({"error": True})
            return
        best = None
        for release in releases:
            tag = release.get("tag_name") or ""
            if not tag.startswith("windows-") or release.get("draft"):
                continue
            asset = next((a for a in release.get("assets") or [] if a.get("name", "").lower().endswith(".exe")), None)
            try:
                build = int(tag.split("-", 1)[1])
            except ValueError:
                continue
            if asset and (best is None or build > best["build"]):
                name = release.get("name") or tag
                best = {"build": build, "url": asset.get("browser_download_url"), "name": name,
                        "version": name.split()[-1], "size": asset.get("size") or 0,
                        "digest": asset.get("digest") or "",
                        "published": release.get("published_at") or ""}
        if best is None:
            self.found.emit({})
            return
        try:
            best["changes"] = self._json(CHANGES_URL)
        except Exception:  # noqa: BLE001
            best["changes"] = []
        self.found.emit(best)


def trusted(url):
    """Seuls les fichiers publiés dans le dépôt de Cinevo sont acceptés."""
    return url.startswith(f"https://github.com/{REPO}/releases/download/")


def genuine(received, sha256, size, digest):
    if size and received != size:
        return False
    return not digest.startswith("sha256:") or digest[7:].lower() == sha256


class Download(QThread):
    progress = Signal(int, int)
    done = Signal(str)

    def __init__(self, info, parent=None):
        super().__init__(parent)
        self.url, self.size, self.digest = info["url"], info.get("size") or 0, info.get("digest") or ""

    def run(self):
        # Dossier neuf et privé : aucun autre programme n'a pu y préparer un faux installateur.
        target = os.path.join(tempfile.mkdtemp(prefix="cinevo-maj-"), "Cinevo-Setup.exe")
        try:
            if not trusted(self.url):
                raise ValueError("adresse inattendue")
            digest = hashlib.sha256()
            request = urllib.request.Request(self.url, headers={"User-Agent": "Cinevo"})
            with urllib.request.urlopen(request, timeout=30) as response, open(target + ".part", "wb") as out:
                total = int(response.headers.get("Content-Length") or 0)
                received = 0
                while True:
                    chunk = response.read(256 * 1024)
                    if not chunk:
                        break
                    out.write(chunk)
                    digest.update(chunk)
                    received += len(chunk)
                    self.progress.emit(received, total)
            # L'installateur n'est lancé que s'il est complet et identique à celui publié sur GitHub.
            if not genuine(received, digest.hexdigest(), self.size, self.digest):
                raise ValueError("fichier incomplet ou modifié")
            os.replace(target + ".part", target)
            self.done.emit(target)
        except Exception:  # noqa: BLE001
            self.done.emit("")


# -- mémoire des choix -------------------------------------------------------------

def snoozed():
    return time.time() < float(QSettings().value("updates/snoozedUntil", 0) or 0)


def snooze():
    QSettings().setValue("updates/snoozedUntil", time.time() + SNOOZE_HOURS * 3600)


def ignored(build):
    return int(QSettings().value("updates/ignored", 0) or 0) == build


def ignore(build):
    QSettings().setValue("updates/ignored", build)


# -- dessin ------------------------------------------------------------------------

class _Hero(QWidget):
    """En-tête dégradé avec l'icône de l'app et la version."""

    def __init__(self, badge, title, subtitle, parent=None):
        super().__init__(parent)
        self.setFixedHeight(150)
        self.badge, self.title, self.subtitle = badge, title, subtitle
        from .app import resource
        from PySide6.QtGui import QPixmap
        self.icon = QPixmap(resource("cinevo.png"))

    def paintEvent(self, _event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        rect = self.rect()
        path = QPainterPath()
        path.addRoundedRect(rect.adjusted(0, 0, 0, 20), 18, 18)
        gradient = QLinearGradient(0, 0, rect.width(), rect.height())
        gradient.setColorAt(0, QColor(theme.colors()["accent"]))
        gradient.setColorAt(1, QColor("#6D28D9"))
        painter.setClipRect(rect)
        painter.fillPath(path, gradient)
        # cercles décoratifs
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor(255, 255, 255, 22))
        painter.drawEllipse(rect.width() - 140, -60, 220, 220)
        painter.drawEllipse(rect.width() - 60, 80, 120, 120)
        x = 28
        if not self.icon.isNull():
            size = 72
            icon = self.icon.scaled(size, size, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation)
            painter.setBrush(QColor(0, 0, 0, 50))
            painter.drawRoundedRect(x + 2, 42, size, size, 18, 18)
            painter.drawPixmap(x, 38, icon)
            x += size + 20
        font = QFont(self.font())
        font.setPointSizeF(8.5)
        font.setWeight(QFont.Weight.Bold)
        painter.setFont(font)
        width = painter.fontMetrics().horizontalAdvance(self.badge.upper()) + 18
        painter.setBrush(QColor(255, 255, 255, 50))
        painter.drawRoundedRect(x, 36, width, 22, 11, 11)
        painter.setPen(QColor("white"))
        painter.drawText(x, 36, width, 22, Qt.AlignmentFlag.AlignCenter, self.badge.upper())
        font.setPointSizeF(21)
        font.setWeight(QFont.Weight.Black)
        painter.setFont(font)
        painter.drawText(x, 62, rect.width() - x - 20, 40, Qt.AlignmentFlag.AlignVCenter, self.title)
        font.setPointSizeF(10)
        font.setWeight(QFont.Weight.Normal)
        painter.setFont(font)
        painter.setPen(QColor(255, 255, 255, 215))
        painter.drawText(x, 102, rect.width() - x - 20, 22, Qt.AlignmentFlag.AlignVCenter, self.subtitle)


def _soft(color, alpha=0.14):
    tint = QColor(color)
    return f"rgba({tint.red()},{tint.green()},{tint.blue()},{alpha})"


def _chip(kind, count):
    title, glyph, color = kind_style(kind)
    if count == 1:
        title = {"new": L("Nouveauté"), "fix": L("Correctif"), "perf": L("Plus rapide")}[kind]
    label = QLabel(f"<span style='font-family:\"Segoe Fluent Icons\",\"Segoe MDL2 Assets\"'>{glyph}</span>"
                   f"&nbsp; <b>{count}</b> {title.lower()}")
    label.setStyleSheet(f"background:{_soft(color)}; color:{color}; border-radius:12px; padding:5px 11px;")
    return label


def _line(text, color, clock=""):
    """Une ligne « ● texte » qui se replie sur plusieurs lignes (avec son heure hh:mm:ss si connue)."""
    row = QWidget()
    box = QHBoxLayout(row)
    box.setContentsMargins(0, 0, 0, 0)
    box.setSpacing(10)
    dot = QLabel("●")
    dot.setStyleSheet(f"color:{color}; font-size:11px;")
    dot.setAlignment(Qt.AlignmentFlag.AlignTop)
    dot.setFixedWidth(12)
    label = QLabel(text if not clock else
                   f"{text}<br><span style='color:{theme.colors()['muted']}; font-size:11px'>{clock}</span>")
    label.setWordWrap(True)
    label.setStyleSheet(f"color:{theme.colors()['text']}; font-size:13px;")
    box.addWidget(dot, 0, Qt.AlignmentFlag.AlignTop)
    box.addWidget(label, 1)
    return row


def changes_view(groups, collapsed=4):
    """Liste des changements par catégorie, avec « Tout voir » quand il y en a beaucoup."""
    c = theme.colors()
    body = QWidget()
    body.setObjectName("changes")
    body.setStyleSheet("#changes { background: transparent; }")
    layout = QVBoxLayout(body)
    layout.setContentsMargins(0, 0, 8, 0)
    layout.setSpacing(6)
    for kind in KINDS:
        lines = groups.get(kind) or []
        if not lines:
            continue
        title, glyph, color = kind_style(kind)
        head = QLabel(f"<span style='font-family:\"Segoe Fluent Icons\",\"Segoe MDL2 Assets\"; color:{color}'>{glyph}</span>"
                      f"&nbsp; <span style='font-weight:700'>{title}</span>")
        head.setStyleSheet("font-size:14px; margin-top:8px;")
        layout.addWidget(head)
        rows = []
        for index, line in enumerate(lines):
            row = _line(line, color)
            row.setVisible(index < collapsed)
            layout.addWidget(row)
            rows.append(row)
        if len(lines) > collapsed:
            more = QPushButton(L("Tout voir ({count})", count=len(lines)))
            more.setFlat(True)
            more.setCursor(Qt.CursorShape.PointingHandCursor)
            more.setStyleSheet(f"color:{color}; text-align:left; border:none; padding:2px 0; background:transparent;")

            def expand(_c=False, rows=rows, button=more):
                for item in rows:
                    item.show()
                button.hide()
            more.clicked.connect(expand)
            layout.addWidget(more)
    layout.addStretch(1)
    scroll = QScrollArea()
    scroll.setWidget(body)
    scroll.setWidgetResizable(True)
    scroll.setFrameShape(QFrame.Shape.NoFrame)
    scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
    scroll.setStyleSheet("QScrollArea { background: transparent; }")
    scroll.viewport().setAutoFillBackground(False)
    return scroll


# -- carte « Nouvelle version » -----------------------------------------------------

class UpdateDialog(QDialog):
    """Proposition de mise à jour : quoi, quand, combien, et trois choix clairs."""

    def __init__(self, window, info):
        super().__init__(window)
        self.window_, self.info = window, info
        self.setWindowTitle(L("Mise à jour disponible"))
        self.setMinimumSize(560, 600)
        self.resize(600, 680)
        c = theme.colors()
        self.setStyleSheet(f"QDialog {{ background:{c['surface']}; }}")
        published = _parse_date(info.get("published"))
        changes = pending(decode_changes(info.get("changes")))
        groups = grouped(changes)
        behind = max(1, info.get("build", 0) - getattr(window, "build", 0)) if getattr(window, "build", 0) else 0

        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 18)
        layout.setSpacing(12)
        subtitle = " · ".join(p for p in (L("vous avez la {old}", old=getattr(window, "version", "?")),
                                           relative(published), megabytes(info.get("size"))) if p)
        layout.addWidget(_Hero(L("Nouvelle version"), f"Cinevo {info.get('version')}", subtitle))

        inner = QVBoxLayout()
        inner.setContentsMargins(24, 0, 24, 0)
        inner.setSpacing(10)
        chips = QHBoxLayout()
        chips.setSpacing(8)
        for kind in KINDS:
            if groups[kind]:
                chips.addWidget(_chip(kind, len(groups[kind])))
        if behind > 1:
            late = QLabel(L("{n} versions de retard", n=behind))
            late.setStyleSheet(f"background:{c['surface2']}; color:{c['muted']}; border-radius:12px; padding:5px 11px;")
            chips.addWidget(late)
        chips.addStretch(1)
        inner.addLayout(chips)
        if any(groups.values()):
            inner.addWidget(changes_view(groups), 1)
        else:
            generic = QLabel(L("Corrections de stabilité et améliorations des performances."))
            generic.setStyleSheet(f"color:{c['muted']}; font-size:14px;")
            inner.addWidget(generic)
            inner.addStretch(1)

        self.bar = QProgressBar()
        self.bar.setTextVisible(False)
        self.bar.setFixedHeight(6)
        self.bar.hide()
        self.state = QLabel("")
        self.state.setStyleSheet(f"color:{c['muted']};")
        self.state.hide()
        inner.addWidget(self.bar)
        inner.addWidget(self.state)

        buttons = QHBoxLayout()
        self.ignore_button = QPushButton(L("Ignorer cette version"))
        self.ignore_button.setFlat(True)
        self.ignore_button.setStyleSheet(f"color:{c['muted']}; border:none; background:transparent;")
        self.ignore_button.clicked.connect(self._ignore)
        self.later_button = QPushButton(L("Plus tard"))
        self.later_button.clicked.connect(self._later)
        self.install_button = QPushButton(L("Mettre à jour maintenant"))
        self.install_button.setObjectName("primary")
        self.install_button.setMinimumHeight(38)
        self.install_button.clicked.connect(self._install)
        buttons.addWidget(self.ignore_button)
        buttons.addStretch(1)
        buttons.addWidget(self.later_button)
        buttons.addWidget(self.install_button)
        inner.addLayout(buttons)
        hint = QLabel(L("Vos vidéos, playlists et réglages sont gardés. Cinevo redémarre tout seul."))
        hint.setStyleSheet(f"color:{c['muted']}; font-size:12px;")
        hint.setAlignment(Qt.AlignmentFlag.AlignRight)
        inner.addWidget(hint)
        layout.addLayout(inner, 1)

    def _later(self):
        snooze()
        self.window_.show_update_pill(self.info)
        self.reject()

    def _ignore(self):
        ignore(self.info.get("build", 0))
        self.window_.show_update_pill(None)
        self.reject()

    def _install(self):
        for button in (self.install_button, self.later_button, self.ignore_button):
            button.setEnabled(False)
        self.bar.show()
        self.state.show()
        self.state.setText(L("Téléchargement de la mise à jour…"))
        self._started = time.time()
        self.download = Download(self.info, self)
        self.download.progress.connect(self._progress)
        self.download.done.connect(self._downloaded)
        self.download.start()

    def _progress(self, received, total):
        if total:
            self.bar.setRange(0, 1000)
            self.bar.setValue(int(received * 1000 / total))
            speed = received / max(0.5, time.time() - self._started)
            left = int((total - received) / speed) if speed else 0
            self.state.setText(L("{done} sur {total} · encore {left} s", done=megabytes(received),
                                 total=megabytes(total), left=left))
        else:
            self.bar.setRange(0, 0)

    def _downloaded(self, path):
        if not path:
            self.state.setText(L("Téléchargement impossible. Vérifiez la connexion et réessayez."))
            for button in (self.install_button, self.later_button, self.ignore_button):
                button.setEnabled(True)
            self.bar.hide()
            return
        self.state.setText(L("Installation… Cinevo va redémarrer."))
        QSettings().setValue("updates/previousBuild", getattr(self.window_, "build", 0))
        self.window_.install_update(path)


# -- « Quoi de neuf » après la mise à jour -------------------------------------------

class WhatsNewDialog(QDialog):
    def __init__(self, window, changes):
        super().__init__(window)
        self.setWindowTitle(L("Quoi de neuf"))
        self.resize(580, 620)
        c = theme.colors()
        self.setStyleSheet(f"QDialog {{ background:{c['surface']}; }}")
        groups = grouped(changes)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 18)
        layout.setSpacing(12)
        layout.addWidget(_Hero(L("Mise à jour installée"), f"Cinevo {getattr(window, 'version', '')}",
                               L("Voici ce qui a changé depuis votre dernière version.")))
        inner = QVBoxLayout()
        inner.setContentsMargins(24, 0, 24, 0)
        chips = QHBoxLayout()
        for kind in KINDS:
            if groups[kind]:
                chips.addWidget(_chip(kind, len(groups[kind])))
        chips.addStretch(1)
        inner.addLayout(chips)
        inner.addWidget(changes_view(groups, collapsed=6), 1)
        row = QHBoxLayout()
        row.addStretch(1)
        ok = QPushButton(L("C'est parti"))
        ok.setObjectName("primary")
        ok.setMinimumHeight(36)
        ok.clicked.connect(self.accept)
        row.addWidget(ok)
        inner.addLayout(row)
        layout.addLayout(inner, 1)


class HistoryDialog(QDialog):
    """Toutes les nouveautés, par date, avec la couleur de leur catégorie."""

    def __init__(self, parent):
        super().__init__(parent)
        self.setWindowTitle(L("Nouveautés"))
        self.resize(640, 680)
        c = theme.colors()
        body = QWidget()
        layout = QVBoxLayout(body)
        layout.setContentsMargins(24, 18, 24, 18)
        layout.setSpacing(6)
        changes = bundled_changes()
        if not changes:
            layout.addWidget(QLabel(L("Aucune nouveauté.")))
        for change in changes[:40]:
            head = QLabel(f"<span style='font-size:15px; font-weight:700'>{change['title']}</span><br>"
                          f"<span style='color:{c['muted']}'>{local_time(change['date'])} · {relative(change['date'])}</span>")
            head.setStyleSheet("margin-top:12px;")
            head.setWordWrap(True)
            layout.addWidget(head)
            times = change.get("times") or [None] * len(change["lines"])
            for line, at in zip(change["lines"], times):
                _title, _glyph, color = kind_style(classify(line))
                layout.addWidget(_line(line, color, at.astimezone().strftime("%H:%M:%S") if at else ""))
        legend = QHBoxLayout()
        for kind in KINDS:
            title, _glyph, color = kind_style(kind)
            label = QLabel(f"<span style='color:{color}'>●</span> {title}")
            legend.addWidget(label)
        legend.addStretch(1)
        layout.addStretch(1)
        scroll = QScrollArea()
        scroll.setWidget(body)
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.Shape.NoFrame)
        scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 8, 0, 0)
        box = QWidget()
        box.setLayout(legend)
        box.setContentsMargins(20, 0, 20, 0)
        outer.addWidget(box)
        outer.addWidget(scroll, 1)


def window_build_date():
    """Date de construction de la version installée (version.json)."""
    from .app import resource
    try:
        with open(resource("version.json"), encoding="utf-8") as handle:
            return _parse_date(json.load(handle).get("date"))
    except (OSError, ValueError):
        return None


def just_updated(build):
    """Date de la version d'avant si l'app vient d'être mise à jour (une seule fois), sinon None."""
    settings = QSettings()
    previous = int(settings.value("updates/lastBuild", 0) or 0)
    previous_date = _parse_date(settings.value("updates/lastBuildDate", "") or "")
    current = window_build_date()
    settings.setValue("updates/lastBuild", build)
    if current:
        settings.setValue("updates/lastBuildDate", current.strftime("%Y-%m-%dT%H:%M:%SZ"))
    if 0 < previous < build:
        return previous_date or (current - datetime.timedelta(days=1) if current else None)
    return None
