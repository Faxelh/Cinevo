# Construction de Cinevo pour Windows (PyInstaller) : python -m PyInstaller cinevo.spec
import os

from PyInstaller.utils.hooks import collect_data_files, collect_submodules, copy_metadata

HERE = os.path.abspath(".")
SRC = os.path.abspath(os.path.join(HERE, "..", "src"))

datas = [
    ("cinevo_win/i18n/*.json", "cinevo_win/i18n"),
    ("cinevo_win/reel.js", "cinevo_win"),
    ("cinevo_win/apps/*.png", "cinevo_win/apps"),
    ("cinevo.ico", "."),
    ("cinevo.png", "."),
    ("icons/*", "icons"),
    ("fetes/*.png", "fetes"),
    ("edge/*.dll", "edge"),
    ("../ios/Resources/historique.json", "."),
    ("../ios/Resources/voeux.json", "."),
]
if os.path.exists("version.json"):
    datas.append(("version.json", "."))
datas += collect_data_files("yt_dlp_ejs")
# Onglets des abonnements : Edge WebView2, piloté par .NET.
datas += collect_data_files("pythonnet") + collect_data_files("clr_loader")
# Versions livrées : le moteur qui se met à jour tout seul les compare à celles qu'il reçoit.
for package in ("yt-dlp", "yt-dlp-ejs", "certifi", "requests", "urllib3", "idna"):
    datas += copy_metadata(package)
binaries = []
for tool in ("deno.exe", "ffmpeg.exe"):
    if os.path.exists(os.path.join("bin", tool)):
        binaries.append((os.path.join("bin", tool), "bin"))

hidden = ["numpy"] + collect_submodules("faxel") + collect_submodules("yt_dlp") + collect_submodules("yt_dlp_ejs") \
    + collect_submodules("cinevo_win") + ["clr", "pythonnet"] + collect_submodules("clr_loader")

a = Analysis(
    ["Cinevo.pyw"],
    pathex=[HERE, SRC],
    binaries=binaries,
    datas=datas,
    hiddenimports=hidden,
    excludes=["tkinter", "PySide6.Qt3DCore", "PySide6.QtCharts", "PySide6.QtDataVisualization",
              "PySide6.QtQuick3D", "PySide6.QtDesigner", "PySide6.QtBluetooth", "PySide6.QtSensors"],
    noarchive=False,
)
# Allègement : modules Qt inutiles à Cinevo, et traductions de Qt limitées aux langues de l'app.
UNUSED = ("3D", "Charts", "DataVisualization", "Graphs", "Quick3D", "Location", "Bluetooth", "Nfc", "Sensors",
          "SerialPort", "SerialBus", "Scxml", "RemoteObjects", "TextToSpeech", "VirtualKeyboard", "Designer",
          "Help", "Test", "SpatialAudio", "HttpServer", "WebView", "Pdf", "Lottie", "ShaderTools")
LANGS = ("_fr", "_en", "_es", "_de", "_ru", "fr.pak", "en-US.pak", "en-GB.pak", "es.pak", "de.pak", "ru.pak")


def keep(entry):
    name = entry[0].replace("\\", "/")
    base = name.rsplit("/", 1)[-1]
    if any(("Qt6" + word) in base or ("Qt" + word) in base for word in UNUSED):
        return False
    if "/translations/" in name and base.endswith((".qm", ".pak")) and not any(tag in base for tag in LANGS):
        return False
    if "qtwebengine_locales/" in name and not any(base == tag for tag in LANGS if tag.endswith(".pak")):
        return False
    return True


a.binaries = [entry for entry in a.binaries if keep(entry)]
a.datas = [entry for entry in a.datas if keep(entry)]
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, [], exclude_binaries=True, name="Cinevo", console=False, icon="cinevo.ico",
          version=None, upx=False)
coll = COLLECT(exe, a.binaries, a.datas, name="Cinevo", upx=False)
