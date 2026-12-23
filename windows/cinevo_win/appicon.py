"""Icône de Cinevo au choix (comme sur iPhone et Android).

Windows garde l'icône des raccourcis en cache et l'installateur recrée ses raccourcis à
chaque mise à jour : on applique donc le choix à la fenêtre, à la barre des tâches, au menu
Démarrer et au Bureau, avec un fichier .ico au nom unique (le cache ne peut pas garder
l'ancienne image), puis on demande à Windows de rafraîchir ses icônes. Le choix est
réappliqué après chaque mise à jour.
"""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
import sys
import time

from PySide6.QtCore import QSettings
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QApplication

from .i18n import L

NAMES = {
    "Original": "Original", "Bleu": "Bleu", "Cercle": "Cercle", "Anneau": "Anneau", "Pellicule": "Pellicule",
    "Clap": "Clap", "Bobine": "Bobine", "Camera": "Caméra", "Ecran": "Écran", "Direct": "Direct", "Avance": "Avance",
    "Telecharger": "Téléchargement", "Neon": "Néon", "Contour": "Contour", "Corail": "Corail", "Graphite": "Graphite",
    "Clair": "Clair",
}


def _folder():
    from .app import resource
    return resource("icons")


def options():
    """[(clé, nom affiché, chemin .ico, chemin aperçu .png)]"""
    folder = _folder()
    result = []
    for key, name in NAMES.items():
        ico = os.path.join(folder, key + ".ico")
        if os.path.exists(ico):
            png = os.path.join(folder, key + ".png")
            result.append((key, L(name), ico, png if os.path.exists(png) else ico))
    return result


def current():
    key = QSettings().value("appIcon", "Original") or "Original"
    return key if key in NAMES else "Original"


def icon_file(key=None):
    key = key or current()
    path = os.path.join(_folder(), key + ".ico")
    if os.path.exists(path):
        return path
    from .app import resource
    return resource("cinevo.ico")


def _stable_copy(key):
    """Copie du .ico dans les données de Cinevo, au nom unique (contourne le cache d'icônes de Windows)."""
    from .engine import data_dir
    folder = os.path.join(data_dir(), "icone")
    os.makedirs(folder, exist_ok=True)
    for old in glob.glob(os.path.join(folder, "cinevo-*.ico")):  # anciennes copies
        try:
            os.remove(old)
        except OSError:
            pass
    target = os.path.join(folder, f"cinevo-{key.lower()}-{int(time.time())}.ico")
    shutil.copyfile(icon_file(key), target)
    return target


_SCRIPT = r"""
$ErrorActionPreference = 'SilentlyContinue'
param([string]$icon)
$shell = New-Object -ComObject WScript.Shell
$places = @(
  [Environment]::GetFolderPath('Programs'),
  [Environment]::GetFolderPath('Desktop'),
  [Environment]::GetFolderPath('CommonDesktopDirectory'),
  (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'),
  (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu')
)
foreach ($place in $places) {
  if (-not $place -or -not (Test-Path $place)) { continue }
  Get-ChildItem -Path $place -Filter '*.lnk' -Recurse -Depth 2 | ForEach-Object {
    $link = $shell.CreateShortcut($_.FullName)
    if ($link.TargetPath -like '*\Cinevo.exe') { $link.IconLocation = "$icon,0"; $link.Save() }
  }
}
$ie = Join-Path $env:WINDIR 'System32\ie4uinit.exe'
if (Test-Path $ie) { & $ie -show }
"""


def _update_shortcuts(ico):
    if sys.platform != "win32":
        return
    try:
        script = os.path.join(os.path.dirname(ico), "icone.ps1")
        with open(script, "w", encoding="utf-8-sig") as handle:
            handle.write(_SCRIPT)
        subprocess.Popen(
            ["powershell", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script, ico],
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), close_fds=True)
    except OSError:
        pass


def apply(window=None, key=None, shortcuts=True):
    """Change l'icône partout : fenêtre et barre des tâches tout de suite, raccourcis en arrière-plan."""
    key = key or current()
    QSettings().setValue("appIcon", key)
    icon = QIcon(icon_file(key))
    QApplication.instance().setWindowIcon(icon)
    if window is not None:
        window.setWindowIcon(icon)
        logo = getattr(window, "logo", None)
        if logo is not None:
            from PySide6.QtCore import QSize
            logo.setPixmap(icon.pixmap(QSize(34, 34)))
    if shortcuts:
        try:
            _update_shortcuts(_stable_copy(key))
        except OSError:
            pass


def startup(window, build):
    """Au lancement : l'icône choisie sur la fenêtre, et sur les raccourcis après une mise à jour
    (l'installateur vient de les recréer avec l'icône d'origine)."""
    settings = QSettings()
    key = current()
    done = int(settings.value("appIconBuild", -1) or -1)
    apply(window, key, shortcuts=(key != "Original" and done != build))
    settings.setValue("appIconBuild", build)
