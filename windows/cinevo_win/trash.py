"""Corbeille de 30 jours. `vault` : celle du Coffre, ouverte depuis le Coffre."""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QCheckBox, QDialog, QHBoxLayout, QLabel, QListWidget, QListWidgetItem, QMessageBox, QPushButton, QVBoxLayout

from .i18n import L
from .util import size


class TrashDialog(QDialog):
    def __init__(self, window, vault=False):
        super().__init__(window)
        self.window_, self.engine, self.vault = window, window.engine, vault
        self.setWindowTitle(L("Corbeille du Coffre") if vault else L("Corbeille"))
        self.resize(640, 560)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(24, 22, 24, 20)
        layout.setSpacing(10)
        self.keep = QCheckBox(L("Garder 30 jours les fichiers supprimés"))
        self.keep.setVisible(not vault)
        self.keep.clicked.connect(lambda on: self._send("turn", on=on))
        layout.addWidget(self.keep)
        self.space = QLabel("")
        self.space.setStyleSheet("font-weight:700;")
        layout.addWidget(self.space)
        hint = QLabel(L("Ces fichiers restent protégés dans le Coffre.") if vault else
                      L("La place n'est libérée qu'après 30 jours, ou quand vous videz la corbeille. Les fichiers du Coffre ont leur propre corbeille, dans le Coffre."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        layout.addWidget(hint)
        self.list = QListWidget()
        self.list.setSelectionMode(QListWidget.SelectionMode.ExtendedSelection)
        self.list.itemSelectionChanged.connect(self._buttons)
        layout.addWidget(self.list, 1)
        row = QHBoxLayout()
        self.back = QPushButton(L("Récupérer"))
        self.back.setObjectName("primary")
        self.back.clicked.connect(lambda: self._send("restore", ids=self._ids()))
        self.erase = QPushButton(L("Effacer"))
        self.erase.clicked.connect(lambda: self._sure(L("Effacer {count} fichier(s) ? Cette action est définitive.", count=len(self._ids())), "erase", ids=self._ids()))
        self.empty = QPushButton(L("Vider la corbeille"))
        self.empty.setObjectName("danger")
        self.empty.clicked.connect(lambda: self._sure(L("Vider la corbeille ? Cette action est définitive."), "empty"))
        row.addWidget(self.back)
        row.addWidget(self.erase)
        row.addStretch(1)
        row.addWidget(self.empty)
        layout.addLayout(row)
        self._send("list")

    def _ids(self):
        return [i.data(Qt.ItemDataRole.UserRole) for i in self.list.selectedItems()]

    def _buttons(self):
        chosen = bool(self._ids())
        self.back.setEnabled(chosen)
        self.erase.setEnabled(chosen)
        self.empty.setEnabled(self.list.count() > 0)

    def _sure(self, text, what, **values):
        if QMessageBox.question(self, self.windowTitle(), text) == QMessageBox.StandardButton.Yes:
            self._send(what, **values)

    def _send(self, what, **values):
        def done(result):
            try:
                self._show(what, result)
            except RuntimeError:            # fenêtre fermée entre-temps
                pass
        self.engine.call_async("trash", done, do=what, vault=self.vault, **values)

    def _show(self, what, result):
        if what == "restore":
            self.engine.refresh_library()
        if "items" not in result:
            return
        self.keep.setChecked(bool(result.get("on")))
        self.space.setText(L("Place occupée") + " : " + size(result.get("size")))
        self.list.clear()
        for item in result["items"]:
            line = QListWidgetItem(f"{item['title']}\n{L('{n} jour(s) restant(s)', n=item['days'])} · {size(item['size'])}")
            line.setData(Qt.ItemDataRole.UserRole, item["id"])
            self.list.addItem(line)
        self._buttons()
        if not result.get("ok"):
            QMessageBox.warning(self, self.windowTitle(), L("Cela n'a pas marché pour tous les fichiers."))
