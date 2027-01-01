"""Ouvrir une vidéo avec VLC ou le lecteur de Windows. Le Coffre et les vidéos en ligne restent dans Cinevo."""

import logging
import os
import subprocess

log = logging.getLogger("cinevo.lecteurs")


def vlc():
    """Chemin de VLC, ou '' s'il n'est pas installé."""
    try:
        import winreg
        for root in (winreg.HKEY_LOCAL_MACHINE, winreg.HKEY_CURRENT_USER):
            for view in (winreg.KEY_WOW64_64KEY, winreg.KEY_WOW64_32KEY):
                try:
                    with winreg.OpenKey(root, r"SOFTWARE\VideoLAN\VLC", 0, winreg.KEY_READ | view) as key:
                        path = os.path.join(winreg.QueryValueEx(key, "InstallDir")[0], "vlc.exe")
                        if os.path.isfile(path):
                            return path
                except OSError:
                    continue
    except ImportError:
        pass
    for base in ("ProgramFiles", "ProgramFiles(x86)"):
        path = os.path.join(os.environ.get(base) or "C:\\", "VideoLAN", "VLC", "vlc.exe")
        if os.path.isfile(path):
            return path
    return ""


def allowed(path, library):
    """Un fichier du Coffre ne quitte jamais Cinevo."""
    hidden = {os.path.normcase(str(item.get("filepath"))) for item in library.get("vault") or []}
    return "://" not in path and ".coffre" not in path and os.path.normcase(path) not in hidden and os.path.isfile(path)


def open_with(kind, files, index, seconds, library):
    """`kind` : « system » ou « vlc ». Faux si c'est impossible : la vidéo s'ouvre alors dans Cinevo."""
    wanted = [path for path in files[index:] if allowed(path, library)]
    if not wanted or not allowed(files[index], library):
        return False
    try:
        if kind == "vlc":
            program = vlc()
            if not program:
                return False
            # « :start-time » ne concerne que la première vidéo de la liste.
            subprocess.Popen([program, "--no-video-title-show", wanted[0]] + ([f":start-time={int(seconds)}"] if seconds > 5 else []) + wanted[1:100])
        else:
            os.startfile(wanted[0])  # noqa: S606
        return True
    except (OSError, AttributeError) as error:
        log.info("Autre lecteur impossible : %s", error)
        return False
