"""Réglages : dossier, téléchargements, apparence, langue, sous-titres, navigateur, sauvegarde, mises à jour."""

import html
import os
import re
import unicodedata

from PySide6.QtCore import QLocale, QSettings, QSize, Qt, QUrl
from PySide6.QtGui import QDesktopServices
from PySide6.QtWidgets import (QCheckBox, QComboBox, QFileDialog, QFormLayout, QFrame, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QMessageBox, QPushButton, QScrollArea, QSpinBox,
                               QStackedWidget, QVBoxLayout, QWidget)

from .. import i18n, theme
from ..i18n import L
from ..util import glyph_icon, size
from .download import QUALITIES, quality_label


def _orders():
    from faxel.core import orders
    from ..handsfree import language
    return orders.phrases(language())


def fold(text):
    """Minuscules sans accents : « memoire » trouve « Mémoire »."""
    text = unicodedata.normalize("NFD", text.strip().lower())
    return "".join(c for c in text if not unicodedata.combining(c))


def plain(text):
    return html.unescape(re.sub(r"<[^>]+>", " ", text))


class SettingsPage(QWidget):
    def __init__(self, window):
        super().__init__()
        self.window_ = window
        self.engine = window.engine
        self.setObjectName("page")
        # Catégories à gauche, de la plus utile à la plus rare (même rangement que sur iPhone et Android).
        outer = QVBoxLayout(self)
        outer.setContentsMargins(28, 22, 28, 0)
        outer.setSpacing(14)
        title = QLabel(L("Réglages"))
        title.setObjectName("title")
        self.search = QLineEdit()
        self.search.setPlaceholderText(L("Rechercher un réglage"))
        self.search.setClearButtonEnabled(True)
        self.search.setFixedWidth(280)
        self.search.textChanged.connect(self._find)
        head = QHBoxLayout()
        head.addWidget(title, 1)
        head.addWidget(self.search)
        outer.addLayout(head)
        columns = QHBoxLayout()
        columns.setSpacing(18)
        outer.addLayout(columns, 1)
        self.categories = QListWidget()
        self.categories.setObjectName("settingsNav")
        self.categories.setFixedWidth(236)
        self.categories.setIconSize(QSize(20, 20))
        self.categories.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.stack = QStackedWidget()
        columns.addWidget(self.categories)
        columns.addWidget(self.stack, 1)
        self.layouts = {}
        for key, glyph, label in (("downloads", "\uE896", L("Téléchargements")), ("playback", "\uE768", L("Lecture")),
                                  ("browser", "\uE774", L("Navigateur")), ("look", "\uE790", L("Apparence et langue")),
                                  ("files", "\uE8B7", L("Bibliothèque et stockage")), ("updates", "\uE72C", L("Mises à jour")),
                                  ("apps", "\uE71D", L("Nos applications")), ("help", "\uE897", L("Aide et à propos"))):
            item = QListWidgetItem(glyph_icon(glyph), label)
            item.setSizeHint(QSize(0, 44))
            item.setData(Qt.ItemDataRole.UserRole, key)
            self.categories.addItem(item)
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setFrameShape(QFrame.Shape.NoFrame)
            body = QWidget()
            body.setObjectName("page")
            scroll.setWidget(body)
            box = QVBoxLayout(body)
            box.setContentsMargins(0, 0, 8, 22)
            box.setAlignment(Qt.AlignmentFlag.AlignTop)
            self.layouts[key] = box
            self.stack.addWidget(scroll)
        self.categories.currentRowChanged.connect(self._category)
        self.categories.setCurrentRow(min(self.categories.count() - 1, max(0, QSettings().value("settingsCategory", 0, type=int))))

        self.toggles = {}
        # Mises à jour
        updates, form = self._section("updates", L("Mises à jour"))
        from ..updates import local_time, window_build_date
        built = window_build_date()
        self.version_label = QLabel(window.version + (f"  ·  {L('déployée le')} {local_time(built)}" if built else ""))
        check = QPushButton(L("Rechercher une mise à jour"))
        check.clicked.connect(lambda: window.check_updates(manual=True))
        form.addRow(L("Version"), self.version_label)
        self.update_button = QPushButton()
        self.update_button.setObjectName("updatePill")
        self.update_button.clicked.connect(lambda: window.open_update())
        self.update_button.hide()
        form.addRow("", self.update_button)
        form.addRow("", check)
        auto = QCheckBox(L("Rechercher les mises à jour au démarrage"))
        auto.setChecked(QSettings().value("autoUpdate", True, type=bool))
        auto.toggled.connect(lambda on: QSettings().setValue("autoUpdate", on))
        form.addRow("", auto)
        # Le moteur de téléchargement se met à jour tout seul, chaque jour, sans réinstaller l'app.
        engine_auto = self._toggle("engine_auto", L("Le moteur de téléchargement se met à jour tout seul, chaque jour"))
        engine_auto.setToolTip(L("Le moteur reçoit les corrections des sites et de sécurité sans réinstaller {app}. Environ 4 Mo, seulement quand il y a du nouveau.", app="Cinevo"))
        self.engine_check = QPushButton(L("Vérifier le moteur maintenant"))
        self.engine_check.clicked.connect(self._check_engine)
        self.engine_state = QLabel("")
        self.engine_state.setWordWrap(True)
        form.addRow("", engine_auto)
        form.addRow("", self.engine_check)
        form.addRow("", self.engine_state)
        news = QPushButton(L("Nouveautés"))
        news.clicked.connect(self._news)
        form.addRow("", news)

        # Nos applications
        from ..catalog import AppsPanel
        self.layouts["apps"].addWidget(AppsPanel(window.version))

        # Téléchargements
        _box, form = self._section("downloads", L("Téléchargements"))
        folder_row = QHBoxLayout()
        from ..engine import documents_dir
        self.folder = QLabel(documents_dir())
        self.folder.setWordWrap(True)
        change = QPushButton(L("Changer…"))
        change.clicked.connect(self._choose_folder)
        folder_row.addWidget(self.folder, 1)
        folder_row.addWidget(change)
        form.addRow(L("Dossier"), folder_row)
        self.media = QComboBox()
        self.media.addItem(L("Vidéo"), "video")
        self.media.addItem(L("Son"), "audio")
        self.media.setCurrentIndex(1 if QSettings().value("defaultMedia", "video") == "audio" else 0)
        self.media.currentIndexChanged.connect(lambda _i: QSettings().setValue("defaultMedia", self.media.currentData()))
        form.addRow(L("Type par défaut"), self.media)
        self.quality = QComboBox()
        for value in QUALITIES:
            self.quality.addItem(quality_label(value), value)
        self.quality.setCurrentIndex(max(0, self.quality.findData(QSettings().value("defaultQuality", "1080p"))))
        self.quality.currentIndexChanged.connect(lambda _i: QSettings().setValue("defaultQuality", self.quality.currentData()))
        form.addRow(L("Qualité par défaut"), self.quality)
        self.ask_format = QCheckBox(L("Toujours demander : vidéo ou son ?"))
        self.ask_format.setChecked(QSettings().value("askFormat", True, type=bool))
        self.ask_format.toggled.connect(lambda on: QSettings().setValue("askFormat", on))
        form.addRow("", self.ask_format)
        self.voice = QComboBox()
        self.voice.addItem(L("Voix d'origine"), "original")
        for code in ("fr", "en", "es", "pt", "de", "it", "ar"):
            self.voice.addItem(QLocale(code).nativeLanguageName().capitalize(), code)
        self.voice.setToolTip(L("Quand le site propose plusieurs langues pour la même vidéo."))
        self.voice.currentIndexChanged.connect(lambda _i: self._engine_setting("audio_language", self.voice.currentData()))
        form.addRow(L("Langue du son"), self.voice)
        self.parallel = QSpinBox()
        self.parallel.setRange(1, 8)
        self.parallel.valueChanged.connect(lambda v: self._engine_setting("max_parallel", v))
        form.addRow(L("Téléchargements simultanés"), self.parallel)
        for key, label in (("skip_duplicates", L("Ignorer les doublons")), ("clean_titles", L("Nettoyer les titres")),
                           ("auto_retry", L("Réessayer automatiquement")),
                           ("allow_av1", L("Autoriser AV1 (YouTube en 4K et 8K)"))):
            form.addRow("", self._toggle(key, label))

        # Budget Internet (le total est tenu par le moteur, le même sur les trois systèmes)
        _box, form = self._section("downloads", L("Budget Internet"))
        self.budget_used, self.budget_note = QLabel("0"), QLabel()
        self.budget_note.setObjectName("subtitle")
        self.budget_note.setWordWrap(True)
        form.addRow(L("Utilisé ce mois-ci"), self.budget_used)
        self.budget_on = QCheckBox(L("Plafond mensuel"))
        self.budget_on.setToolTip(L("Au plafond, la file s'arrête et repart toute seule en Wi-Fi ou le mois suivant."))
        self.budget_limit = QComboBox()
        for mega in (250, 500, 1024, 2048, 3072, 5120, 10_240, 20_480, 51_200):
            self.budget_limit.addItem(size(mega * 1_048_576), mega * 1_048_576)
        self.budget_limit.setCurrentIndex(3)
        self.budget_on.toggled.connect(lambda on: self._budget(on=on, limit=self.budget_limit.currentData()))
        self.budget_limit.currentIndexChanged.connect(lambda _i: self._budget(limit=self.budget_limit.currentData()))
        form.addRow(self.budget_on, self.budget_limit)
        self.budget_allow = QPushButton(L("Continuer quand même ce mois-ci"))
        self.budget_allow.clicked.connect(lambda: self._budget(allow=True))
        form.addRow("", self.budget_allow)
        self.budget_reset = QPushButton(L("Remettre le compteur à zéro"))
        self.budget_reset.clicked.connect(lambda: self._budget(reset=True))
        form.addRow("", self.budget_reset)
        form.addRow(self.budget_note)

        # Comptes connectés dans le navigateur
        _box, form = self._section("browser", L("Comptes connectés"))
        form.addRow(self._toggle("use_browser_cookies", L("Utiliser mes connexions du navigateur")))
        holder = QWidget()
        self.accounts = QVBoxLayout(holder)
        self.accounts.setContentsMargins(0, 0, 0, 0)
        form.addRow(holder)

        # Apparence
        _box, form = self._section("look", L("Apparence"))
        self.theme_choice = QComboBox()
        for label, key in ((L("Système"), "system"), (L("Clair"), "light"), (L("Sombre"), "dark")):
            self.theme_choice.addItem(label, key)
        self.theme_choice.setCurrentIndex(max(0, self.theme_choice.findData(theme.mode())))
        self.theme_choice.currentIndexChanged.connect(self._theme)
        form.addRow(L("Thème"), self.theme_choice)
        wishes = QCheckBox(L("Vœux des fêtes"))
        wishes.setToolTip(L("Du 24 décembre au 10 janvier : un nouveau message toutes les 5 minutes."))
        wishes.setChecked(QSettings().value("seasonWishes", True, type=bool))
        wishes.toggled.connect(self._wishes)
        accents = QHBoxLayout()
        self.swatches = {}
        for color in theme.ACCENTS:
            swatch = QPushButton("")
            swatch.setFixedSize(26, 26)
            swatch.setCursor(Qt.CursorShape.PointingHandCursor)
            self.swatches[color] = swatch
            swatch.clicked.connect(lambda _c=False, value=color: self._accent(value))
            accents.addWidget(swatch)
        accents.addStretch(1)
        self._paint_swatches()
        form.addRow(L("Couleur"), accents)
        form.addRow("", wishes)
        self.language = QComboBox()
        for code, name in i18n.LANGUAGES:
            self.language.addItem(name, code)
        self.language.setCurrentIndex(max(0, self.language.findData(i18n.code())))
        self.language.currentIndexChanged.connect(self._language)
        form.addRow(L("Langue"), self.language)

        # Icône de l'application (comme sur iPhone et Android)
        _box, form = self._section("look", L("Icône de l'application"))
        from PySide6.QtGui import QIcon
        from .. import appicon
        self.icons = QListWidget()
        self.icons.setViewMode(QListWidget.ViewMode.IconMode)
        self.icons.setIconSize(QSize(56, 56))
        self.icons.setGridSize(QSize(104, 92))
        self.icons.setMovement(QListWidget.Movement.Static)
        self.icons.setResizeMode(QListWidget.ResizeMode.Adjust)
        self.icons.setWordWrap(True)
        self.icons.setFixedHeight(292)
        self.icons.setStyleSheet("QListWidget { background: transparent; border: none; }"
                                 "QListWidget::item:selected { background: rgba(127,127,127,0.18); border-radius: 12px; }")
        for key, name, _ico, preview in appicon.options():
            item = QListWidgetItem(QIcon(preview), name)
            item.setData(Qt.ItemDataRole.UserRole, key)
            self.icons.addItem(item)
            if key == appicon.current():
                item.setSelected(True)
                self.icons.setCurrentItem(item)
        self.icons.itemClicked.connect(self._pick_icon)
        form.addRow(self.icons)
        hint = QLabel(L("La fenêtre et la barre des tâches changent tout de suite ; le menu Démarrer et le Bureau suivent en quelques secondes."))
        hint.setWordWrap(True)
        hint.setObjectName("subtitle")
        form.addRow(hint)

        # Lecture
        _box, form = self._section("playback", L("Vidéo"))
        from .. import otherplayer
        self.video_player = QComboBox()
        for key, text in (("cinevo", "Cinevo"), ("system", L("Lecteur système")), ("vlc", "VLC" if otherplayer.vlc() else L("VLC (pas installé)"))):
            self.video_player.addItem(text, key)
        self.video_player.setCurrentIndex(max(0, self.video_player.findData(QSettings().value("videoPlayer", "cinevo"))))
        self.video_player.activated.connect(lambda _i: QSettings().setValue("videoPlayer", self.video_player.currentData()))
        form.addRow(L("Lecteur par défaut"), self.video_player)
        note = QLabel(L("Les sous-titres ajoutés, la reprise et les outils de Cinevo ne fonctionnent que dans son lecteur. Le Coffre s'ouvre toujours dans Cinevo."))
        note.setObjectName("subtitle")
        note.setWordWrap(True)
        form.addRow("", note)
        for key, label, tip in (("resumeVideo", L("Reprendre là où je m'étais arrêté"), ""),
                                ("autoNextVideo", L("Enchaîner les vidéos"), L("À la fin, la vidéo suivante de la liste démarre toute seule.")),
                                ("recallOffer", L("Où en étais-je ?"), L("Après 3 jours sans regarder une vidéo commencée, un rappel de 30 secondes est proposé. Il n'utilise que des passages déjà vus, trouvés avec les sous-titres : sans eux, rien n'est proposé.")),
                                ("clearVoice", L("Voix claire"), L("Dialogues renforcés, sons forts adoucis. Le fichier n'est pas modifié.")),
                                ("flashAlert", L("Alerte flashs"), L("Cinevo examine la vidéo pendant la lecture, prévient et assombrit les passages qui clignotent vite. Ce n'est pas une garantie médicale : des passages peuvent être manqués, surtout au début ou après un saut. En cas d'épilepsie photosensible, demandez l'avis d'un médecin.")),
                                ("handsFree", L("Mains libres"), L("Dans le lecteur, dites par exemple : {examples}. Reconnu sur l'appareil, sans Internet, rien n'est enregistré. Le micro n'écoute que pendant une vidéo affichée, et un repère rouge le montre.", examples=", ".join(f"« {p} »" for p in _orders()[:8]))),
                                ("watchParty", L("Séance à deux"), L("Dans le lecteur : la même vidéo au même instant sur deux appareils du même Wi-Fi."))):
            box = QCheckBox(label)
            box.setToolTip(tip)
            box.setChecked(QSettings().value(key, key not in ("clearVoice", "flashAlert", "handsFree"), type=bool))
            box.toggled.connect(lambda on, k=key: QSettings().setValue(k, on))
            form.addRow("", box)
            if key in ("flashAlert", "handsFree"):      # l'avertissement doit se lire sans survoler
                note = QLabel(tip)
                note.setObjectName("subtitle")
                note.setWordWrap(True)
                form.addRow("", note)
        _box, form = self._section("playback", L("Sous-titres"))
        self.subtitle_size = QSpinBox()
        self.subtitle_size.setRange(12, 60)
        self.subtitle_size.setValue(int(QSettings().value("subtitleSize", 26)))
        self.subtitle_size.valueChanged.connect(self._subtitle_size)
        form.addRow(L("Taille des sous-titres"), self.subtitle_size)
        auto_subs = QCheckBox(L("Afficher les sous-titres trouvés à côté de la vidéo"))
        auto_subs.setChecked(QSettings().value("autoSubtitles", True, type=bool))
        auto_subs.toggled.connect(lambda on: QSettings().setValue("autoSubtitles", on))
        form.addRow("", auto_subs)
        polish = QCheckBox(L("Sous-titres soignés"))
        polish.setChecked(QSettings().value("subtitlePolish", True, type=bool))
        polish.toggled.connect(lambda on: QSettings().setValue("subtitlePolish", on))
        form.addRow("", polish)
        follow = QCheckBox(L("Le mot en cours s'illumine"))
        follow.setChecked(QSettings().value("subtitleWordFollow", False, type=bool))
        follow.toggled.connect(self._word_follow)
        form.addRow("", follow)
        learn = QCheckBox(L("Pause après chaque réplique"))
        learn.setChecked(QSettings().value("pauseAfterCue", False, type=bool))
        learn.toggled.connect(lambda on: QSettings().setValue("pauseAfterCue", on))
        form.addRow("", learn)

        # Navigateur
        _box, form = self._section("browser", L("Navigateur"))
        gpu = QCheckBox(L("Accélération graphique du navigateur"))
        gpu.setChecked(QSettings().value("browserGpu", True, type=bool))
        gpu.toggled.connect(self._gpu)
        form.addRow("", gpu)
        hint = QLabel(L("Décochez si les pages scintillent encore quand vous les faites défiler, puis redémarrez Cinevo."))
        hint.setObjectName("subtitle")
        hint.setWordWrap(True)
        form.addRow("", hint)
        forget = QPushButton(L("Se déconnecter de tous les sites"))
        forget.setObjectName("danger")
        forget.clicked.connect(self._forget)
        form.addRow("", forget)

        # Données
        _box, form = self._section("files", L("Corbeille"))
        trash = QPushButton(L("Ouvrir la corbeille"))
        trash.clicked.connect(self._trash)
        form.addRow(L("Récupérer un fichier supprimé, 30 jours"), trash)
        _box, form = self._section("files", L("Valise de voyage"))
        bag = QPushButton(L("Préparer ma valise"))
        bag.clicked.connect(self._suitcase)
        form.addRow(L("De quoi regarder pendant le trajet"), bag)
        _box, form = self._section("files", L("Espace enfant"))
        kids = QPushButton(L("Choisir les vidéos et la durée…"))
        kids.clicked.connect(self._kids)
        form.addRow(L("Vidéos choisies, durée limitée, sortie par code"), kids)
        _box, form = self._section("files", L("Données"))
        backup = QPushButton(L("Sauvegarder la bibliothèque"))
        backup.clicked.connect(lambda: self.engine.call_async(
            "backup", lambda r: [window.toast(L("Sauvegarde enregistrée.") if r.get("ok") else L("Sauvegarde impossible.")), self._show_backup()]))
        self.backup_state = QLabel("")
        self.backup_state.setObjectName("subtitle")
        self.backup_state.setWordWrap(True)
        self._show_backup()
        restore = QPushButton(L("Restaurer la sauvegarde"))
        restore.clicked.connect(self._restore)
        rescan = QPushButton(L("Relire le dossier"))
        rescan.clicked.connect(lambda: self.engine.refresh_library(force=True))
        logs = QPushButton(L("Ouvrir le dossier des journaux"))
        logs.clicked.connect(self._logs)
        for widget in (self.backup_state, backup, restore, rescan, logs):
            form.addRow("", widget)
        self._help()
        self.engine.ready.connect(lambda _i: self._load_engine_settings())
        if self.engine.started:
            self._load_engine_settings()

    def _pick_icon(self, item):
        from .. import appicon
        appicon.apply(self.window_, item.data(Qt.ItemDataRole.UserRole))
        self.window_.toast(L("Icône changée : {name}", name=item.text()))

    def set_update(self, info):
        self.update_button.setText(L("Cinevo {version} est disponible · voir", version=info.get("version")))
        self.update_button.show()
        for row in range(self.categories.count()):
            if self.categories.item(row).data(Qt.ItemDataRole.UserRole) == "updates":
                self.categories.item(row).setText("● " + L("Mises à jour"))

    def _news(self):
        """Historique des nouveautés de Cinevo Windows, classées comme sur iPhone."""
        from ..updates import HistoryDialog
        HistoryDialog(self).exec()

    def _toggle(self, key, label):
        box = QCheckBox(label)
        box.toggled.connect(lambda on, k=key: self._engine_setting(k, on))
        self.toggles[key] = box
        return box

    def _check_engine(self):
        self.engine_check.setEnabled(False)
        self.engine_state.setText("…")

        def done(state):
            self.engine_check.setEnabled(True)
            if state.get("waiting"):
                text = L("La version {version} est prête : elle servira à la prochaine ouverture.", version=state["waiting"])
            elif state.get("message") == "erreur" or state.get("error"):
                text = L("Vérification impossible. Vérifiez la connexion.")
            else:
                text = L("Le moteur est à jour.")
            self.engine_state.setText(text)
        self.engine.call_async("engine_update", done, check=True)

    def _wishes(self, on):
        QSettings().setValue("seasonWishes", on)
        if on:
            from ..season import turned_on
            turned_on(self.window_)
        self.window_.home.refresh()

    def _help(self):
        """Centre d'aide, avis, à propos et informations légales, en mots simples."""
        from .space import REPO, FeedbackDialog
        window = self.window_

        def text(form, title, body):
            label = QLabel(f"<b>{html.escape(title)}</b><br><span>{html.escape(body)}</span>")
            label.setWordWrap(True)
            label.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            form.addRow(label)

        _box, form = self._section("help", L("Centre d'aide"))
        for question, answer in (
                (L("Comment télécharger une vidéo ou une musique ?"), L("Copiez le lien de la vidéo, collez-le sur l'accueil et cliquez sur Télécharger. Vous pouvez aussi ouvrir le site dans le Navigateur de Cinevo et cliquer sur le bouton de téléchargement.")),
                (L("Comment enlever un filigrane ?"), L("Outils › Retirer un filigrane, puis choisissez la vidéo. Cinevo cherche le logo tout seul, même s'il change de coin. Comparez Avant et Après, puis créez la copie. S'il ne trouve rien, cliquez sur le logo dans l'image.")),
                (L("Comment rendre une vidéo plus légère ?"), L("Outils › Compresser une copie. Choisissez une ou plusieurs vidéos, puis une qualité ou une taille à ne pas dépasser. La taille obtenue est annoncée avant de commencer.")),
                (L("Pourquoi un téléchargement échoue ?"), L("Le contenu est peut-être privé, supprimé, en direct ou protégé (DRM). Pour un contenu réservé aux abonnés, connectez-vous dans le Navigateur puis réessayez."))):
            text(form, question, answer)
        check = QPushButton(L("Bilan de santé"))
        check.clicked.connect(self._checkup)
        form.addRow("", check)
        feedback = QPushButton(L("Donner mon avis"))
        feedback.clicked.connect(lambda: FeedbackDialog(self, window.version).exec())
        form.addRow("", feedback)

        _box, form = self._section("help", L("À propos"))
        text(form, "Cinevo " + str(window.version), L("Votre musique et vos vidéos, partout, hors ligne.") + " " + L("Fait avec passion à Abidjan") + ". © 2026 Faxel Kwadio")
        links = QHBoxLayout()
        for name, address in (("GitHub", "https://github.com/" + REPO), (L("Site de Faxel Kwadio"), "https://faxelh.github.io")):
            button = QPushButton(name)
            button.clicked.connect(lambda _c=False, a=address: QDesktopServices.openUrl(QUrl(a)))
            links.addWidget(button)
        links.addStretch(1)
        form.addRow(links)

        _box, form = self._section("help", L("Informations légales"))
        for title, body in (
                (L("Ce que Cinevo garde"), L("Sans compte, votre profil, vos favoris, votre historique, vos notes et vos réglages restent sur cet appareil. Cinevo n'a pas de publicité et ne mesure pas ce que vous faites.")),
                (L("Compte Cinevo Pro"), L("Facultatif. Si vous créez un compte, votre e-mail, votre profil public, vos amis, vos avis, réactions, réponses, humeurs et votes sont gardés sur un serveur Supabase, en Allemagne. Vos fichiers, vos liens, vos favoris et le Coffre n'y vont jamais. Le partage de vos titres et de vos tops (titres et temps passé) est désactivé au départ. « Supprimer mon compte » efface tout cela.")),
                (L("Ce qui sort de l'appareil"), L("Les sites que vous ouvrez ou dont vous téléchargez un lien voient votre visite, comme avec un navigateur. Les paroles, pochettes, sous-titres et traductions sont demandés aux services qui les fournissent, avec le titre ou le texte à traduire. Les mises à jour sont cherchées sur GitHub.")),
                (L("Ce que vous téléchargez"), L("Téléchargez, modifiez et partagez seulement ce que vous avez le droit d'utiliser : vos propres vidéos, des œuvres libres, ou avec l'accord de leur auteur. Vous êtes responsable de l'usage que vous en faites.")),
                (L("Filigranes"), L("Retirer un filigrane ne vous donne aucun droit sur une vidéo. Citez toujours l'auteur quand elle n'est pas de vous.")),
                (L("Sans garantie"), L("Cinevo est un projet personnel, fourni tel quel. Gardez une copie de ce qui compte pour vous."))):
            text(form, title, body)

    def _category(self, row):
        self.stack.setCurrentIndex(row)
        QSettings().setValue("settingsCategory", row)

    def _checkup(self):
        from .checkup import CheckupDialog
        CheckupDialog(self.window_).open()

    def _section(self, category, title):
        layout = self.layouts[category]
        label = QLabel(title)
        label.setStyleSheet("font-size:17px; font-weight:700; margin-top:14px;")
        layout.addWidget(label)
        card = QFrame()
        card.setObjectName("card")
        form = QFormLayout(card)
        form.setContentsMargins(16, 12, 16, 12)
        form.setLabelAlignment(Qt.AlignmentFlag.AlignLeft)
        layout.addWidget(card)
        return card, form

    def _load_engine_settings(self):
        def done(values):
            self.parallel.blockSignals(True)
            self.parallel.setValue(int(values.get("max_parallel") or 2))
            self.parallel.blockSignals(False)
            self.voice.blockSignals(True)
            self.voice.setCurrentIndex(max(0, self.voice.findData(values.get("audio_language") or "original")))
            self.voice.blockSignals(False)
            for key, box in self.toggles.items():
                box.blockSignals(True)
                box.setChecked(bool(values.get(key)))
                box.blockSignals(False)
            self.window_.browser._write_cookies()
        self.engine.call_async("settings", done, values={})

    def _trash(self):
        from ..trash import TrashDialog
        TrashDialog(self.window_).exec()

    def _suitcase(self):
        from ..suitcase import SuitcaseDialog
        SuitcaseDialog(self.window_).exec()

    def _kids(self):
        from ..kids import KidsSetup
        KidsSetup(self.window_).exec()

    def _budget(self, **values):
        def done(state):
            if "used" not in state:
                return
            for widget in (self.budget_on, self.budget_limit):
                widget.blockSignals(True)
            self.budget_on.setChecked(state["on"])
            if state["limit"]:
                self.budget_limit.setCurrentIndex(max(0, self.budget_limit.findData(state["limit"])))
            for widget in (self.budget_on, self.budget_limit):
                widget.blockSignals(False)
            self.budget_limit.setEnabled(state["on"])
            self.budget_used.setText(size(state["used"]) if state["used"] else "0")
            self.budget_allow.setVisible(state["reached"])
            self.budget_reset.setVisible(state["used"] > 0)
            place = (L("Windows ne dit pas si cette connexion est limitée : rien n'est compté.") if self.window_.engine.metered is None else
                     L("Connexion limitée en ce moment : les téléchargements sont comptés.") if state["metered"] else
                     L("Connexion non limitée en ce moment : rien n'est compté. Pour un partage de connexion, activez « Connexion limitée » dans Windows : Paramètres › Réseau et Internet."))
            self.budget_note.setText((L("Plafond Internet du mois atteint : la file attend le Wi-Fi ou le mois prochain.") + "\n" if state["reached"] else "") + place)
        self.engine.call_async("budget", done, **values)

    def _engine_setting(self, key, value):
        self.engine.call_async("settings", None, values={key: value})
        if key == "use_browser_cookies":
            self.window_.browser._write_cookies()

    def showEvent(self, event):
        super().showEvent(event)
        self._budget()
        self._fill_accounts()
        self.subtitle_size.blockSignals(True)          # peut avoir changé dans le lecteur
        self.subtitle_size.setValue(self.window_.video.view.size_points)
        self.subtitle_size.blockSignals(False)

    def _fill_accounts(self):
        while self.accounts.count():
            widget = self.accounts.takeAt(0).widget()
            if widget:
                widget.deleteLater()
        for name, connected in self.window_.browser.accounts():
            if not connected:
                continue
            line = QWidget()
            row = QHBoxLayout(line)
            row.setContentsMargins(0, 0, 0, 0)
            label = QLabel(f"<span style='color:#10B981'>●</span>&nbsp; {name}")
            button = QPushButton(L("Se déconnecter"))
            button.clicked.connect(lambda _c=False, n=name: self._sign_out(n))
            row.addWidget(label, 1)
            row.addWidget(button)
            self.accounts.addWidget(line)
        if not self.accounts.count():
            empty = QLabel(L("Aucun compte connecté. Connectez-vous à un site dans le Navigateur."))
            empty.setObjectName("subtitle")
            empty.setWordWrap(True)
            self.accounts.addWidget(empty)

    def _sign_out(self, name):
        self.window_.browser.sign_out(name)
        self._fill_accounts()
        self.window_.toast(L("Déconnecté de {name}.", name=name))

    def _choose_folder(self):
        from ..engine import documents_dir
        path = QFileDialog.getExistingDirectory(self, L("Dossier des téléchargements"), documents_dir())
        if path:
            QSettings().setValue("documents", path)
            self.folder.setText(path)
            self.window_.offer_restart(L("Dossier"), L("Redémarrez Cinevo pour utiliser le nouveau dossier."))

    def _subtitle_size(self, value):
        QSettings().setValue("subtitleSize", value)
        self.window_.video.view.size_points = value

    def _word_follow(self, on):
        QSettings().setValue("subtitleWordFollow", on)
        self.window_.video.word_follow = on

    def _theme(self):
        QSettings().setValue("theme", self.theme_choice.currentData())
        self.window_.apply_theme()

    def _accent(self, color):
        QSettings().setValue("accent", color)
        self.window_.apply_theme()
        self._paint_swatches()

    def _paint_swatches(self):
        """La couleur choisie porte une coche."""
        for color, swatch in self.swatches.items():
            swatch.setText("✓" if color == theme.accent() else "")
            swatch.setStyleSheet(f"background:{color}; color:white; font-weight:700; padding:0; border-radius:13px; border:none;")

    def _language(self):
        i18n.set_language(self.language.currentData())
        self.engine.call_async("language", None, language=i18n.code())
        self.window_.offer_restart(L("Langue"), L("Redémarrez Cinevo pour changer la langue partout."))

    def _gpu(self, on):
        QSettings().setValue("browserGpu", on)
        self.window_.offer_restart(L("Navigateur"), L("Redémarrez Cinevo pour appliquer ce réglage."))

    def _forget(self):
        if QMessageBox.question(self, L("Navigateur"), L("Se déconnecter de tous les sites ? Il faudra vous reconnecter à chacun.")) \
                != QMessageBox.StandardButton.Yes:
            return
        self.window_.browser.forget_cookies()
        self._fill_accounts()
        self.engine.call_async("forget_cookies", None)
        self.window_.toast(L("Déconnecté de tous les sites."))

    def _restore(self):
        if QMessageBox.question(self, L("Restaurer"), L("Remplacer la bibliothèque par la dernière sauvegarde ?")) \
                != QMessageBox.StandardButton.Yes:
            return
        self.engine.call_async("restore", lambda r: (self.engine.refresh_library(),
                               self.window_.toast(L("Bibliothèque restaurée.") if r.get("ok") else L("Aucune sauvegarde trouvée."))))

    def _show_backup(self):
        """La date de la sauvegarde, pour savoir ce que l'on restaurerait."""
        from datetime import datetime
        from faxel.bridge import BACKUP_NAME
        from ..engine import documents_dir
        try:
            moment = datetime.fromtimestamp(os.path.getmtime(os.path.join(documents_dir(), BACKUP_NAME)))
        except OSError:
            self.backup_state.setText(L("Aucune sauvegarde pour l'instant."))
            return
        self.backup_state.setText(L("Dernière sauvegarde : {date}", date=moment.strftime("%d/%m/%Y %H:%M")))

    def _find(self, text):
        """Garde les catégories qui contiennent ces mots, et montre le premier réglage trouvé."""
        words = fold(text)
        first = None
        for row in range(self.categories.count()):
            scroll = self.stack.widget(row)
            hits = [w for kind in (QCheckBox, QPushButton, QLabel) for w in scroll.widget().findChildren(kind)
                    if words and words in fold(plain(w.text()))]
            shown = not words or bool(hits) or words in fold(self.categories.item(row).text())
            self.categories.item(row).setHidden(not shown)
            if words and shown and first is None:
                first = (row, scroll, hits[0] if hits else None)
        if first:
            row, scroll, hit = first
            self.stack.setCurrentIndex(row)
            self.categories.blockSignals(True)
            self.categories.setCurrentRow(row)
            self.categories.blockSignals(False)
            if hit:
                scroll.ensureWidgetVisible(hit, 0, 120)

    def _logs(self):
        from ..engine import data_dir
        from .library import reveal
        folder = os.path.join(data_dir(), "logs")
        os.makedirs(folder, exist_ok=True)
        reveal(folder)
