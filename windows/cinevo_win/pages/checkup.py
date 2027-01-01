"""Bilan de santé : le moteur regarde (checkup.py), cette fenêtre le dit."""

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QDialog, QHBoxLayout, QLabel, QPushButton, QVBoxLayout

from ..i18n import L
from ..util import size

COLORS = {"ok": "#22C55E", "warn": "#F97316", "bad": "#EF4444"}


def sentence(point):
    good, n, amount = point["level"] == "ok", point["count"], size(point["size"])
    return {
        "storage": lambda: L("Place libre : {size}", size=amount) if good else L("Place libre : {size}. C'est peu : supprimez ou compressez des vidéos.", size=amount),
        "library": lambda: L("Bibliothèque : {n} fichier(s), tous présents", n=n) if good else L("{n} fichier(s) introuvable(s) : supprimés ailleurs, ou carte débranchée", n=n),
        "empty": lambda: L("{n} fichier(s) vide(s), illisible(s)", n=n),
        "leftovers": lambda: L("Aucun reste de téléchargement") if good else L("Restes de téléchargements interrompus : {size}", size=amount),
        "queue": lambda: L("Aucun téléchargement en échec") if good else L("{n} téléchargement(s) en échec dans la file", n=n),
        "engine": lambda: L("Moteur de téléchargement récent : {n} jour(s)", n=n) if good else L("Moteur de téléchargement ancien : {n} jours. Regardez Mises à jour.", n=n),
        "copies": lambda: L("Copie de secours de la bibliothèque prête") if good else L("Copie de secours de la bibliothèque : créée au prochain changement"),
    }[point["key"]]()


class CheckupDialog(QDialog):
    def __init__(self, window):
        super().__init__(window)
        self.window_ = window
        self.setWindowTitle(L("Bilan de santé"))
        self.setMinimumWidth(520)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(26, 22, 26, 20)
        layout.setSpacing(14)
        self.title = QLabel()
        self.title.setObjectName("title")
        self.detail = QLabel()
        self.detail.setObjectName("subtitle")
        self.list = QLabel()
        self.list.setTextFormat(Qt.TextFormat.RichText)
        self.list.setWordWrap(True)
        for widget in (self.title, self.detail, self.list):
            layout.addWidget(widget)
        row = QHBoxLayout()
        row.addStretch(1)
        self.again, self.clean = QPushButton(L("Vérifier à nouveau")), QPushButton()
        self.clean.setObjectName("primary")
        self.again.clicked.connect(lambda: self.look(False))
        self.clean.clicked.connect(lambda: self.look(True))
        for button in (self.again, self.clean):
            button.setMinimumHeight(40)
            row.addWidget(button)
        layout.addLayout(row)
        self.clean.hide()
        self.look(False)

    def look(self, fix):
        self.title.setText(L("Vérification…"))
        self.again.setEnabled(False)
        self.clean.setEnabled(False)
        self.window_.engine.call_async("checkup", self._show, fix=fix)

    def _show(self, result):
        points = result.get("points") or []
        worries = [p for p in points if p["level"] != "ok"]
        self.title.setText(L("{n} point(s) à regarder", n=len(worries)) if worries or not points else L("Tout va bien."))
        self.detail.setText(L("{size} libérés.", size=size(result["freed"])) if result.get("freed") else "")
        self.detail.setVisible(bool(result.get("freed")))
        self.list.setText("".join(f"<p style='margin:7px 0'><span style='color:{COLORS[p['level']]}; font-size:16px'>●</span>&nbsp;&nbsp;{sentence(p)}</p>"
                                  for p in points))
        rest = next((p["size"] for p in worries if p["key"] == "leftovers"), 0)
        self.clean.setVisible(bool(rest))
        self.clean.setText(L("Nettoyer les restes ({size})", size=size(rest)))
        self.again.setEnabled(True)
        self.clean.setEnabled(True)
        self.adjustSize()
