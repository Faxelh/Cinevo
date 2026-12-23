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
from ..util import clock, is_audio, placeholder, rounded, size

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
    def __init__(self, page):
        super().__init__(page)
        self.page = page

    def sizeHint(self, option, index):
        return QSize(option.rect.width(), ROW_HEIGHT)

    def paint(self, painter: QPainter, option, index):
        entry = index.data(Qt.ItemDataRole.UserRole)
        c = theme.colors()
        painter.save()
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        rect = option.rect.adjusted(4, 3, -4, -3)
        if option.state & QStyle.StateFlag.State_Selected:
            painter.setBrush(QColor(c["surface2"]))
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(rect, 10, 10)
        elif option.state & QStyle.StateFlag.State_MouseOver:
            hover = QColor(c["surface2"])
            hover.setAlpha(120)
            painter.setBrush(hover)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.drawRoundedRect(rect, 10, 10)
        audio = is_audio(entry)
        pixmap = self.page.window_.thumbnails.get(entry.get("thumbnail") or "")
        thumb = rounded(pixmap, THUMB_W, THUMB_H, 8) if pixmap else placeholder(THUMB_W, THUMB_H, audio)
        top = rect.top() + (rect.height() - THUMB_H) // 2
        painter.drawPixmap(rect.left() + 6, top, thumb)
        if entry.get("filepath") in self.page.favorites:
            painter.setFont(theme.icon_font(13))
            painter.setPen(QColor("#EF4444"))
            painter.drawText(QRect(rect.left() + 8, top + 2, 20, 18), Qt.AlignmentFlag.AlignLeft, theme.ICON["heartfill"])
        text_left = rect.left() + THUMB_W + 18
        width = rect.right() - text_left - 10
        title_font = QFont(option.font)
        title_font.setPointSizeF(option.font.pointSizeF() + 0.5)
        title_font.setWeight(QFont.Weight.DemiBold)
        painter.setFont(title_font)
        painter.setPen(QColor(c["text"] if entry.get("exists", True) else c["muted"]))
        title = index.data()
        metrics = painter.fontMetrics()
        painter.drawText(QRect(text_left, rect.top() + 12, width, 22), Qt.AlignmentFlag.AlignLeft,
                         metrics.elidedText(title, Qt.TextElideMode.ElideRight, width))
        parts = []
        if entry.get("platform_name"):
            parts.append(entry["platform_name"])
        if entry.get("duration"):
            parts.append(clock(entry["duration"]))
        if entry.get("filesize"):
            parts.append(size(entry["filesize"]))
        if entry.get("date"):
            parts.append(entry["date"])
        if not entry.get("exists", True):
            parts.insert(0, L("Fichier introuvable"))
        painter.setFont(option.font)
        painter.setPen(QColor(c["muted"]))
        painter.drawText(QRect(text_left, rect.top() + 36, width, 20), Qt.AlignmentFlag.AlignLeft,
                         painter.fontMetrics().elidedText("  ·  ".join(parts), Qt.TextElideMode.ElideRight, width))
        painter.restore()


class LibraryPage(QWidget):
    TABS = ["videos", "sounds", "favorites", "playlists", "vault"]

    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        self.favorites = set()
        self.vault_open = False
        self.current_playlist = None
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
        open_folder = QPushButton(L("Ouvrir le dossier"))
        open_folder.clicked.connect(lambda: reveal(self.engine.library and self._documents()))
        header.addWidget(open_folder)
        layout.addLayout(header)

        self.tabs = QTabBar()
        for label in (L("Vidéos"), L("Sons"), L("Favoris"), L("Playlists"), L("Coffre")):
            self.tabs.addTab(label)
        self.tabs.currentChanged.connect(lambda _i: self.refresh())
        layout.addWidget(self.tabs)

        tools = QHBoxLayout()
        self.search = QLineEdit()
        self.search.setPlaceholderText(L("Rechercher dans la bibliothèque"))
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
        tools.addWidget(self.search, 1)
        tools.addWidget(self.sort)
        tools.addWidget(self.play_all)
        layout.addLayout(tools)

        self.model = EntryModel()
        self.view = QListView()
        self.view.setModel(self.model)
        self.view.setItemDelegate(EntryDelegate(self))
        self.view.setMouseTracking(True)
        self.view.setUniformItemSizes(True)
        self.view.setSelectionMode(QListView.SelectionMode.ExtendedSelection)
        self.view.doubleClicked.connect(lambda index: self._play(index.row()))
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
        if tab == "videos":
            shown = [e for e in entries if not is_audio(e)]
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
        query = self.search.text().strip().lower()
        if query:
            shown = [e for e in shown if query in (e.get("title") or "").lower()
                     or query in (e.get("uploader") or "").lower() or query in (e.get("filepath") or "").lower()]
        key = self.sort.currentData()
        if tab != "playlists":
            if key == "title":
                shown.sort(key=lambda e: (e.get("title") or "").lower())
            elif key == "size":
                shown.sort(key=lambda e: -(e.get("filesize") or 0))
            elif key == "duration":
                shown.sort(key=lambda e: -(e.get("duration") or 0))
        self.model.set_entries(shown)
        self.count.setText(L("{count} éléments", count=len(shown)))
        self.empty.setVisible(not shown)
        messages = {"videos": L("Aucune vidéo. Téléchargez-en depuis l'onglet Télécharger ou le navigateur."),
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
        same = [e for e in entries if is_audio(e) == is_audio(entry) and e.get("exists", True)]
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
        text = L("Supprimer {count} fichier(s) ? Cette action est définitive.", count=len(entries))
        if QMessageBox.question(self, L("Supprimer"), text) != QMessageBox.StandardButton.Yes:
            return
        for entry in entries:
            self.engine.call_async("delete", lambda _r: self.engine.refresh_library(), entry=entry)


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
