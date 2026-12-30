"""Bibliothèque : vidéos, sons, favoris, playlists et Coffre (protégé par un code).

La liste est dessinée par un « délégué » Qt : même avec des milliers de fichiers, elle s'affiche
et défile sans ralentir (aucun widget par ligne)."""

import hashlib
import os
import subprocess
import sys

from PySide6.QtCore import QAbstractListModel, QModelIndex, QRect, QSettings, QSize, Qt
from PySide6.QtGui import QColor, QFont, QGuiApplication, QPainter
from PySide6.QtWidgets import (QComboBox, QHBoxLayout, QInputDialog, QLabel, QLineEdit, QListView,
                               QListWidget, QMenu, QMessageBox, QPushButton, QSplitter, QStyle,
                               QStyledItemDelegate, QTabBar, QVBoxLayout, QWidget)

from .. import theme
from ..i18n import L
from ..util import clock, found, is_audio, plain, placeholder, rounded, size
from .space import ReviewDialog

ROW_HEIGHT = 72
THUMB_W, THUMB_H = 104, 58


class EntryModel(QAbstractListModel):
    def __init__(self):
        super().__init__()
        self.entries = []

    def set_entries(self, entries):
        self.beginResetModel()
        self.entries = entries
        self.endResetModel()

    def rowCount(self, parent=QModelIndex()):
        return 0 if parent.isValid() else len(self.entries)

    def data(self, index, role=Qt.ItemDataRole.DisplayRole):
        if not index.isValid():
            return None
        entry = self.entries[index.row()]
        if role == Qt.ItemDataRole.DisplayRole:
            return entry.get("title") or os.path.basename(entry.get("filepath") or "")
        if role == Qt.ItemDataRole.UserRole:
            return entry
        if role == Qt.ItemDataRole.ToolTipRole:
            return entry.get("filepath")
        return None


class EntryDelegate(QStyledItemDelegate):
    """Dessine une ligne (liste) ou une affiche (grille), avec la progression de lecture."""
    GRID_W, GRID_H = 236, 196

    def __init__(self, page):
        super().__init__(page)
        self.page = page

    def sizeHint(self, option, index):
        if self.page.grid:
            return QSize(self.GRID_W, self.GRID_H)
        return QSize(option.rect.width(), ROW_HEIGHT)

    def _thumb(self, entry, width, height):
        if entry.get("kind") == "series":
            first = entry.get("episodes", [{}])[0]
            pixmap = self.page.window_.thumbnails.for_entry(first)
        else:
            pixmap = self.page.window_.thumbnails.for_entry(entry)
        return rounded(pixmap, width, height, 10) if pixmap else placeholder(width, height, is_audio(entry))

    def _progress(self, entry):
        path = entry.get("filepath") or ""
        settings = QSettings()
        position = float(settings.value("pos/" + path, 0) or 0)
        duration = float(settings.value("posDuration/" + path, 0) or 0) or (float(entry.get("duration") or 0) * 1000)
        return position / duration if position and duration else 0

    def _bar(self, painter, x, y, width, fraction):
        c = theme.colors()
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor(0, 0, 0, 140))
        painter.drawRoundedRect(QRect(x, y, width, 4), 2, 2)
        painter.setBrush(QColor(c["accent"]))
        painter.drawRoundedRect(QRect(x, y, int(width * min(1, fraction)), 4), 2, 2)

    def _details(self, entry):
        if entry.get("kind") == "series":
            return L("{count} épisodes", count=len(entry.get("episodes") or []))
        parts = []
        if entry.get("platform_name"):
            parts.append(entry["platform_name"])
        if entry.get("duration"):
            parts.append(clock(entry["duration"]))
        if entry.get("filesize"):
            parts.append(size(entry["filesize"]))
        if not self.page.grid and entry.get("date"):
            parts.append(entry["date"])
        if not entry.get("exists", True):
            parts.insert(0, L("Fichier introuvable"))
        return "  ·  ".join(parts)

    def paint(self, painter: QPainter, option, index):
        entry = index.data(Qt.ItemDataRole.UserRole)
        c = theme.colors()
        painter.save()
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        rect = option.rect.adjusted(5, 4, -5, -4)
        hover = option.state & QStyle.StateFlag.State_MouseOver
        if option.state & QStyle.StateFlag.State_Selected or hover:
            color = QColor(c["surface2"])
            if not option.state & QStyle.StateFlag.State_Selected:
                color.setAlpha(140)
            painter.setBrush(color)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(rect, 12, 12)
        title = index.data()
        title_font = QFont(option.font)
        title_font.setWeight(QFont.Weight.DemiBold)
        if self.page.grid:
            tw, th = rect.width() - 12, int((rect.width() - 12) * 9 / 16)
            x, y = rect.left() + 6, rect.top() + 6
            painter.drawPixmap(x, y, self._thumb(entry, tw, th))
            fraction = self._progress(entry)
            if fraction:
                self._bar(painter, x + 8, y + th - 10, tw - 16, fraction)
            if entry.get("duration") and entry.get("kind") != "series":
                badge = clock(entry["duration"])
                painter.setFont(option.font)
                width = painter.fontMetrics().horizontalAdvance(badge) + 12
                painter.setBrush(QColor(0, 0, 0, 170))
                painter.setPen(Qt.PenStyle.NoPen)
                painter.drawRoundedRect(QRect(x + tw - width - 6, y + 6, width, 20), 6, 6)
                painter.setPen(QColor("white"))
                painter.drawText(QRect(x + tw - width - 6, y + 6, width, 20), Qt.AlignmentFlag.AlignCenter, badge)
            if entry.get("filepath") in self.page.favorites:
                painter.setFont(theme.icon_font(14))
                painter.setPen(QColor("#EF4444"))
                painter.drawText(QRect(x + 8, y + 6, 20, 20), Qt.AlignmentFlag.AlignLeft, theme.ICON["heartfill"])
            painter.setFont(title_font)
            painter.setPen(QColor(c["text"]))
            text_rect = QRect(x, y + th + 8, tw, 38)
            painter.drawText(text_rect, Qt.AlignmentFlag.AlignLeft | Qt.TextFlag.TextWordWrap,
                             painter.fontMetrics().elidedText(title, Qt.TextElideMode.ElideRight, tw * 2 - 20))
            painter.setFont(option.font)
            painter.setPen(QColor(c["muted"]))
            painter.drawText(QRect(x, y + th + 44, tw, 18), Qt.AlignmentFlag.AlignLeft,
                             painter.fontMetrics().elidedText(self._details(entry), Qt.TextElideMode.ElideRight, tw))
        else:
            top = rect.top() + (rect.height() - THUMB_H) // 2
            painter.drawPixmap(rect.left() + 6, top, self._thumb(entry, THUMB_W, THUMB_H))
            fraction = self._progress(entry)
            if fraction:
                self._bar(painter, rect.left() + 10, top + THUMB_H - 8, THUMB_W - 8, fraction)
            if entry.get("filepath") in self.page.favorites:
                painter.setFont(theme.icon_font(13))
                painter.setPen(QColor("#EF4444"))
                painter.drawText(QRect(rect.left() + 8, top + 2, 20, 18), Qt.AlignmentFlag.AlignLeft, theme.ICON["heartfill"])
            text_left = rect.left() + THUMB_W + 18
            width = rect.right() - text_left - 10
            painter.setFont(title_font)
            painter.setPen(QColor(c["text"] if entry.get("exists", True) else c["muted"]))
            painter.drawText(QRect(text_left, rect.top() + 12, width, 22), Qt.AlignmentFlag.AlignLeft,
                             painter.fontMetrics().elidedText(title, Qt.TextElideMode.ElideRight, width))
            painter.setFont(option.font)
            painter.setPen(QColor(c["muted"]))
            painter.drawText(QRect(text_left, rect.top() + 36, width, 20), Qt.AlignmentFlag.AlignLeft,
                             painter.fontMetrics().elidedText(self._details(entry), Qt.TextElideMode.ElideRight, width))
        painter.restore()


class LibraryPage(QWidget):
    TABS = ["videos", "series", "films", "sounds", "favorites", "playlists", "vault"]

    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        self.favorites = set()
        self.vault_open = False
        self.current_playlist = None
        self.current_series = None
        self.grid = QSettings().value("libraryGrid", True, type=bool)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(28, 22, 28, 16)
        header = QHBoxLayout()
        title = QLabel(L("Bibliothèque"))
        title.setObjectName("title")
        header.addWidget(title)
        header.addStretch(1)
        self.count = QLabel("")
        self.count.setObjectName("subtitle")
        header.addWidget(self.count)
        self.vault_trash = QPushButton(L("Corbeille du Coffre"))
        self.vault_trash.clicked.connect(self._open_vault_trash)
        self.vault_trash.hide()
        header.addWidget(self.vault_trash)
        open_folder = QPushButton(L("Ouvrir le dossier"))
        open_folder.clicked.connect(lambda: reveal(self.engine.library and self._documents()))
        header.addWidget(open_folder)
        layout.addLayout(header)

        self.tabs = QTabBar()
        for label in (L("Vidéos"), L("Séries"), L("Films"), L("Sons"), L("Favoris"), L("Playlists"), L("Coffre")):
            self.tabs.addTab(label)
        self.tabs.currentChanged.connect(self._tab_changed)
        layout.addWidget(self.tabs)

        tools = QHBoxLayout()
        self.search = QLineEdit()
        self.search.setPlaceholderText(L("Titre, artiste, album…"))
        self.search.setClearButtonEnabled(True)
        self.search.textChanged.connect(lambda _t: self.refresh())
        self.sort = QComboBox()
        for label, key in ((L("Plus récents"), "recent"), (L("Titre"), "title"), (L("Taille"), "size"),
                           (L("Durée"), "duration")):
            self.sort.addItem(label, key)
        self.sort.setCurrentIndex(max(0, self.sort.findData(QSettings().value("librarySort", "recent"))))
        self.sort.currentIndexChanged.connect(self._sort_changed)
        self.play_all = QPushButton(L("Tout lire"))
        self.play_all.setObjectName("primary")
        self.play_all.clicked.connect(lambda: self._play(0))
        self.back_series = QPushButton(L("‹ Toutes les séries"))
        self.back_series.clicked.connect(self._leave_series)
        self.back_series.hide()
        self.layout_button = QPushButton(L("Liste") if self.grid else L("Grille"))
        self.layout_button.clicked.connect(self._toggle_layout)
        tools.addWidget(self.back_series)
        tools.addWidget(self.search, 1)
        tools.addWidget(self.sort)
        tools.addWidget(self.layout_button)
        tools.addWidget(self.play_all)
        layout.addLayout(tools)

        self.model = EntryModel()
        self.view = QListView()
        self.view.setModel(self.model)
        self.view.setItemDelegate(EntryDelegate(self))
        self.view.setMouseTracking(True)
        self.view.setUniformItemSizes(True)
        self.view.setSelectionMode(QListView.SelectionMode.ExtendedSelection)
        self.view.doubleClicked.connect(self._open)
        self.view.setResizeMode(QListView.ResizeMode.Adjust)
        self._apply_layout()
        self.view.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.view.customContextMenuRequested.connect(self._menu)

        self.playlists = QListWidget()
        self.playlists.setMaximumWidth(260)
        self.playlists.currentRowChanged.connect(self._pick_playlist)
        self.playlists.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.playlists.customContextMenuRequested.connect(self._playlist_menu)
        side = QWidget()
        side_layout = QVBoxLayout(side)
        side_layout.setContentsMargins(0, 0, 8, 0)
        new_playlist = QPushButton(L("Nouvelle playlist"))
        new_playlist.clicked.connect(self._new_playlist)
        side_layout.addWidget(new_playlist)
        side_layout.addWidget(self.playlists, 1)
        self.side = side
        split = QSplitter()
        split.addWidget(side)
        split.addWidget(self.view)
        split.setStretchFactor(1, 1)
        layout.addWidget(split, 1)
        self.empty = QLabel("")
        self.empty.setObjectName("subtitle")
        self.empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(self.empty)
        self.engine.library_changed.connect(lambda _l: self.refresh())
        window.thumbnails.loaded.connect(lambda _u: self.view.viewport().update())
        self.refresh()

    def _documents(self):
        from ..engine import documents_dir
        return documents_dir()

    def _apply_layout(self):
        self.view.setViewMode(QListView.ViewMode.IconMode if self.grid else QListView.ViewMode.ListMode)
        self.view.setFlow(QListView.Flow.LeftToRight if self.grid else QListView.Flow.TopToBottom)
        self.view.setWrapping(self.grid)
        self.view.setMovement(QListView.Movement.Static)
        self.view.setSpacing(4 if self.grid else 0)
        self.view.setUniformItemSizes(True)
        self.view.doItemsLayout()

    def _toggle_layout(self):
        self.grid = not self.grid
        QSettings().setValue("libraryGrid", self.grid)
        self.layout_button.setText(L("Liste") if self.grid else L("Grille"))
        self._apply_layout()
        self.refresh()

    def _tab_changed(self, _index):
        self.current_series = None
        self.refresh()

    def _leave_series(self):
        self.current_series = None
        self.refresh()

    def _open(self, index):
        entry = index.data(Qt.ItemDataRole.UserRole)
        if entry.get("kind") == "series":
            self.current_series = entry.get("title")
            self.refresh()
            return
        self._play(index.row())

    def _sort_changed(self):
        QSettings().setValue("librarySort", self.sort.currentData())
        self.refresh()

    # -- contenu ----------------------------------------------------------

    def tab(self):
        return self.TABS[self.tabs.currentIndex()]

    def refresh(self):
        library = self.engine.library or {}
        entries = [e for e in library.get("entries") or [] if not e.get("is_folder")]
        self.favorites = set(library.get("favorites") or [])
        tab = self.tab()
        self.side.setVisible(tab == "playlists")
        from .. import series as series_mod
        videos = [e for e in entries if not is_audio(e)]
        self.back_series.setVisible(tab == "series" and self.current_series is not None)
        if tab == "videos":
            episodes = series_mod.episode_paths(videos)
            film_paths = {e.get("filepath") for e in series_mod.films(videos)}
            shown = [e for e in videos if e.get("filepath") not in episodes and e.get("filepath") not in film_paths]
        elif tab == "series":
            groups = series_mod.groups(videos)
            if self.current_series and self.current_series in groups:
                shown = groups[self.current_series]
            else:
                self.current_series = None
                self.back_series.hide()
                shown = [{"kind": "series", "title": name, "episodes": items, "filepath": "serie:" + name}
                         for name, items in groups.items()]
        elif tab == "films":
            shown = series_mod.films(videos)
        elif tab == "sounds":
            shown = [e for e in entries if is_audio(e)]
        elif tab == "favorites":
            by_path = {e.get("filepath"): e for e in entries}
            shown = [by_path.get(item.get("filepath"), dict(item, exists=os.path.exists(item.get("filepath") or "")))
                     for item in library.get("favorite_items") or []]
        elif tab == "playlists":
            self._fill_playlists(library.get("playlists") or [])
            playlist = next((p for p in library.get("playlists") or [] if p.get("uid") == self.current_playlist), None)
            shown = [dict(item, exists=os.path.exists(item.get("filepath") or "")) for item in (playlist or {}).get("items") or []]
        else:
            if not self.vault_open and not self._unlock():
                self.tabs.setCurrentIndex(0)
                return
            shown = [dict(item, exists=os.path.exists(item.get("filepath") or "")) for item in library.get("vault") or []]
        words = plain(self.search.text()).split()
        if words:
            shown = [e for e in shown if found(e, words)]
        key = self.sort.currentData()
        if tab not in ("playlists", "series"):
            if key == "title":
                shown.sort(key=lambda e: (e.get("title") or "").lower())
            elif key == "size":
                shown.sort(key=lambda e: -(e.get("filesize") or 0))
            elif key == "duration":
                shown.sort(key=lambda e: -(e.get("duration") or 0))
        self.vault_trash.setVisible(tab == "vault" and self.vault_open)
        self.model.set_entries(shown)
        self.count.setText(L("1 élément") if len(shown) == 1 else L("{count} éléments", count=len(shown)))
        self.empty.setVisible(not shown)
        messages = {"videos": L("Aucune vidéo. Téléchargez-en depuis l'onglet Télécharger ou le navigateur."),
                    "series": L("Aucune série : nommez les épisodes « Ma série S01E02 » pour les regrouper."),
                    "films": L("Aucun film : les vidéos de plus de 40 minutes qui ne sont pas des épisodes apparaissent ici."),
                    "sounds": L("Aucun son pour le moment."),
                    "favorites": L("Aucun favori : clic droit sur une vidéo › Ajouter aux favoris."),
                    "playlists": L("Choisissez ou créez une playlist."),
                    "vault": L("Le Coffre est vide : clic droit sur une vidéo › Ranger dans le Coffre.")}
        self.empty.setText(messages.get(tab, ""))

    def _fill_playlists(self, playlists):
        names = [f"{p.get('name')}  ({len(p.get('items') or [])})" for p in playlists]
        if [self.playlists.item(i).text() for i in range(self.playlists.count())] == names:
            return
        self.playlists.blockSignals(True)
        self.playlists.clear()
        for playlist, name in zip(playlists, names):
            self.playlists.addItem(name)
            self.playlists.item(self.playlists.count() - 1).setData(Qt.ItemDataRole.UserRole, playlist.get("uid"))
            if playlist.get("uid") == self.current_playlist:
                self.playlists.setCurrentRow(self.playlists.count() - 1)
        self.playlists.blockSignals(False)

    def _pick_playlist(self, row):
        item = self.playlists.item(row)
        self.current_playlist = item.data(Qt.ItemDataRole.UserRole) if item else None
        self.refresh()

    # -- Coffre -----------------------------------------------------------

    def _unlock(self):
        saved = QSettings().value("vaultPin", "")
        if not saved:
            pin, ok = QInputDialog.getText(self, L("Coffre"), L("Choisissez un code pour protéger le Coffre :"),
                                           QLineEdit.EchoMode.Password)
            if not ok or len(pin) < 4:
                if ok:
                    QMessageBox.information(self, L("Coffre"), L("Le code doit faire au moins 4 caractères."))
                return False
            QSettings().setValue("vaultPin", hashlib.sha256(pin.encode()).hexdigest())
            self.vault_open = True
            return True
        pin, ok = QInputDialog.getText(self, L("Coffre"), L("Code du Coffre :"), QLineEdit.EchoMode.Password)
        if ok and hashlib.sha256(pin.encode()).hexdigest() == saved:
            self.vault_open = True
            return True
        if ok:
            QMessageBox.warning(self, L("Coffre"), L("Code incorrect."))
        return False

    # -- actions ----------------------------------------------------------

    def _play(self, row):
        entries = self.model.entries
        if not entries:
            return
        row = max(0, min(row, len(entries) - 1))
        entry = entries[row]
        if entry.get("kind") == "series":
            entries = entry.get("episodes") or []
            if not entries:
                return
            entry, row = entries[0], 0
        same = [e for e in entries if e.get("kind") != "series" and is_audio(e) == is_audio(entry) and e.get("exists", True)]
        files = [e.get("filepath") for e in same]
        index = files.index(entry.get("filepath")) if entry.get("filepath") in files else 0
        if is_audio(entry):
            self.window_.play_audio(files, index)
        else:
            self.window_.play_videos(files, index)

    def _selected(self):
        return [index.data(Qt.ItemDataRole.UserRole) for index in self.view.selectionModel().selectedIndexes()]

    def _menu(self, point):
        index = self.view.indexAt(point)
        if not index.isValid():
            return
        entry = index.data(Qt.ItemDataRole.UserRole)
        if entry.get("kind") == "series":
            return
        selected = self._selected() or [entry]
        menu = QMenu(self)
        menu.addAction(L("Lire")).triggered.connect(lambda: self._play(index.row()))
        favorite = entry.get("filepath") in self.favorites
        menu.addAction(L("Retirer des favoris") if favorite else L("Ajouter aux favoris")).triggered.connect(
            lambda: [self.engine.call_async("toggle_favorite", lambda _r: self.engine.refresh_library(), entry=e)
                     for e in selected])
        add = menu.addMenu(L("Ajouter à une playlist"))
        for playlist in (self.engine.library or {}).get("playlists") or []:
            add.addAction(playlist.get("name")).triggered.connect(
                lambda _c=False, uid=playlist.get("uid"): self._add_to(uid, selected))
        add.addSeparator()
        add.addAction(L("Nouvelle playlist…")).triggered.connect(lambda: self._new_playlist(selected))
        tab = self.tab()
        if tab == "playlists" and self.current_playlist:
            menu.addAction(L("Retirer de la playlist")).triggered.connect(lambda: [
                self.engine.call_async("playlist_remove", lambda _r: self.engine.refresh_library(),
                                       uid=self.current_playlist, filepath=e.get("filepath")) for e in selected])
        if tab == "vault":
            menu.addAction(L("Sortir du Coffre")).triggered.connect(lambda: [
                self.engine.call_async("vault_remove", lambda _r: self.engine.refresh_library(), item=e) for e in selected])
        else:
            menu.addAction(L("Ranger dans le Coffre")).triggered.connect(lambda: [
                self.engine.call_async("vault_add", lambda _r: self.engine.refresh_library(), entry=e) for e in selected])
        if tab != "vault":
            menu.addAction(L("Ma note")).triggered.connect(
                lambda: ReviewDialog(self, self.window_.space, entry.get("filepath"), entry.get("title") or "").exec())
        tools = menu.addMenu(L("Outils"))
        for key, label in (("compress", L("Compresser une copie")), ("clip", L("Couper un extrait…")),
                           ("audio", L("Extraire le son")), ("watermark", L("Retirer un filigrane…")),
                           ("burn", L("Incruster les sous-titres"))):
            tools.addAction(label).triggered.connect(lambda _c=False, k=key: self.window_.open_tool(entry.get("filepath"), k))
        menu.addSeparator()
        menu.addAction(L("Afficher dans l'Explorateur")).triggered.connect(lambda: reveal(entry.get("filepath")))
        if entry.get("url"):
            menu.addAction(L("Copier le lien d'origine")).triggered.connect(
                lambda: QGuiApplication.clipboard().setText(entry.get("url")))
        menu.addSeparator()
        menu.addAction(L("Supprimer")).triggered.connect(lambda: self._delete(selected))
        menu.exec(self.view.viewport().mapToGlobal(point))

    def _add_to(self, uid, entries):
        for entry in entries:
            self.engine.call_async("playlist_add", lambda _r: self.engine.refresh_library(), uid=uid, entry=entry)
        self.window_.toast(L("Ajouté à la playlist."))

    def _new_playlist(self, entries=None):
        name, ok = QInputDialog.getText(self, L("Nouvelle playlist"), L("Nom de la playlist :"))
        if not ok or not name.strip():
            return

        def created(result):
            if entries and result.get("uid"):
                self._add_to(result["uid"], entries)
            self.engine.refresh_library()
        self.engine.call_async("playlist_create", created, name=name.strip())

    def _playlist_menu(self, point):
        item = self.playlists.itemAt(point)
        if not item:
            return
        uid = item.data(Qt.ItemDataRole.UserRole)
        menu = QMenu(self)
        menu.addAction(L("Renommer")).triggered.connect(lambda: self._rename_playlist(uid))
        menu.addAction(L("Supprimer la playlist")).triggered.connect(
            lambda: self.engine.call_async("playlist_delete", lambda _r: self.engine.refresh_library(), uid=uid))
        menu.exec(self.playlists.viewport().mapToGlobal(point))

    def _rename_playlist(self, uid):
        name, ok = QInputDialog.getText(self, L("Renommer"), L("Nouveau nom :"))
        if ok and name.strip():
            self.engine.call_async("playlist_rename", lambda _r: self.engine.refresh_library(), uid=uid, name=name.strip())

    def _delete(self, entries):
        def ask(state):
            text = (L("Mettre {count} fichier(s) à la corbeille ? Ils y restent 30 jours.", count=len(entries)) if state.get("on")
                    else L("Supprimer {count} fichier(s) ? Cette action est définitive.", count=len(entries)))
            if QMessageBox.question(self, L("Supprimer"), text) != QMessageBox.StandardButton.Yes:
                return
            for entry in entries:
                self.engine.call_async("delete", self._deleted, entry=entry)
        self.engine.call_async("trash", ask, do="list")

    def _deleted(self, result):
        if not result.get("ok"):
            self.window_.toast(L("Le fichier n'a pas pu être supprimé."))
        self.engine.refresh_library()

    def _open_vault_trash(self):
        from ..trash import TrashDialog
        TrashDialog(self.window_, vault=True).exec()


def reveal(path):
    """Ouvre l'Explorateur sur le fichier (ou le dossier)."""
    if not path:
        return
    if sys.platform.startswith("win"):
        if os.path.isfile(path):
            subprocess.Popen(["explorer", "/select,", os.path.normpath(path)])
        else:
            os.startfile(path)  # noqa: S606
    else:
        target = path if os.path.isdir(path) else os.path.dirname(path)
        subprocess.Popen(["xdg-open", target])
