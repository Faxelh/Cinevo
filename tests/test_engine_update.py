"""Moteur qui se met à jour tout seul : ce qu'il accepte, ce qu'il refuse, et le retour en arrière."""

import hashlib
import io
import json
import os
import subprocess
import sys
import textwrap
import zipfile

import pytest

from faxel.core import engine_update as eu

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "src")


def wheel(top, files):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as archive:
        for name, text in files.items():
            archive.writestr(f"{top}/{name}" if not name.startswith("!") else name[1:], text)
        archive.writestr(f"{top}-1.dist-info/METADATA", "x")
    return out.getvalue()


def manifest(number, version, data, **more):
    package = {"nom": "yt-dlp", "version": version, "url": eu.PACKAGE_HOST + f"p/yt_dlp-{version}-py3-none-any.whl",
               "sha256": hashlib.sha256(data).hexdigest(), "taille": len(data)}
    return dict({"api": 1, "python": "3.11", "numero": number, "date": "2026-12-26T04:23:00Z", "paquets": [package]}, **more)


def good(version):
    return wheel("yt_dlp", {"__init__.py": "class YoutubeDL:\n    pass\n", "version.py": f"__version__ = '{version}'\n"})


@pytest.fixture
def folder(tmp_path, monkeypatch):
    eu._state.update(folder=str(tmp_path / "moteur"), active=None, waiting=None, checked=0, message="")
    monkeypatch.setattr(eu, "_bundled", lambda name: "2026.01.01")
    yield tmp_path / "moteur"
    eu._state.update(folder=None, active=None, waiting=None, checked=0, message="")


def serve(notice, data):
    return lambda url, limit: json.dumps(notice).encode() if url == eu.MANIFEST_URL else data


def start(tmp_path, trial="lambda: None"):
    """Une vraie ouverture de l'app, dans un autre processus, avec un yt-dlp livré plus ancien."""
    old = tmp_path / "livre" / "yt_dlp"
    old.mkdir(parents=True, exist_ok=True)
    (old / "__init__.py").write_text("")
    (old / "version.py").write_text("__version__ = '2026.01.01'\n")
    code = textwrap.dedent(f"""
        import sys; sys.path[:0] = [{str(tmp_path / 'livre')!r}, {ROOT!r}]
        import importlib.metadata
        def none(name): raise importlib.metadata.PackageNotFoundError(name)
        importlib.metadata.version = none
        from faxel.core import engine_update as eu
        ok = eu.activate({str(tmp_path)!r}, {trial})
        from yt_dlp.version import __version__
        print(ok, __version__)
    """)
    done = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=60)
    return done.stdout.strip().splitlines()[-1] if done.stdout.strip() else done.stderr


def test_versions():
    assert eu.version_key("2026.6.9") == eu.version_key("2026.06.09") < eu.version_key("2026.12.12")
    assert eu.version_key("2026.12.12") < eu.version_key("2026.12.12.232323")


def test_download_then_used_at_next_start(folder, tmp_path):
    data = good("2099.01.02")
    state = eu.check(force=True, get=serve(manifest(5, "2099.01.02", data), data))
    assert state["waiting"] == "2099.01.02" and state["message"] == "ok"
    assert (folder / "5" / "moteur.json").is_file() and not (folder / "en-cours").exists()
    assert start(tmp_path) == "True 2099.01.02"
    assert start(tmp_path) == "True 2099.01.02"


def test_once_a_day(folder):
    calls = []

    def get(url, limit):
        calls.append(url)
        return json.dumps(manifest(1, "2000.01.01", b"x")).encode()
    eu.check(get=get)
    eu.check(get=get)
    assert len(calls) == 1
    assert eu.check(force=True, get=get)["waiting"] is None


@pytest.mark.parametrize("change", [
    {"url": "https://exemple.com/yt_dlp-py3-none-any.whl"},
    {"url": eu.PACKAGE_HOST + "p/yt_dlp-cp313-linux.whl"},
    {"nom": "autre"},
    {"sha256": "0" * 63},
    {"taille": 99 * 1024 * 1024},
])
def test_refuses_strange_manifest(change):
    notice = manifest(3, "2099.01.01", b"x")
    assert eu.valid(notice)
    notice["paquets"][0].update(change)
    assert eu.valid(notice) is None


def test_refuses_other_api_or_python():
    assert eu.valid(manifest(3, "2099.01.01", b"x", api=2)) is None
    assert eu.valid(manifest(3, "2099.01.01", b"x", python="3.99")) is None
    assert eu.valid({}) is None


def test_refuses_wrong_fingerprint(folder):
    data = good("2099.01.02")
    state = eu.check(force=True, get=serve(manifest(5, "2099.01.02", data), data + b"!"))
    assert state["message"] == "erreur" and state["waiting"] is None and not (folder / "5").exists()


@pytest.mark.parametrize("name", ["yt_dlp/../../mechant.py", "yt_dlp/x.so", "yt_dlp/a\\b.py"])
def test_refuses_strange_content(folder, name):
    if "\\" in name and os.sep == "\\":
        pytest.skip("sur Windows, zipfile lit « \\ » comme « / » : le fichier reste dans le dossier du paquet")
    data = wheel("yt_dlp", {"__init__.py": "", "!" + name: "x"})
    state = eu.check(force=True, get=serve(manifest(5, "2099.01.02", data), data))
    assert state["message"] == "erreur" and not (folder / "5").exists()
    assert not (folder.parent / "mechant.py").exists()


def test_broken_version_goes_back(folder, tmp_path):
    data = wheel("yt_dlp", {"__init__.py": "raise RuntimeError('cassé')", "version.py": "__version__='2099.01.02'"})
    notice = manifest(5, "2099.01.02", data)
    eu.check(force=True, get=serve(notice, data))
    assert start(tmp_path) == "False 2026.01.01"
    assert not (folder / "5").exists()
    # Et elle n'est pas retéléchargée.
    assert eu.check(force=True, get=serve(notice, data))["waiting"] is None


def test_unusable_version_goes_back(folder, tmp_path):
    data = good("2099.01.02")
    eu.check(force=True, get=serve(manifest(5, "2099.01.02", data), data))
    assert start(tmp_path, "lambda: 1/0") == "False 2026.01.01"
    assert start(tmp_path) == "False 2026.01.01"


def test_app_closed_during_trial(folder, tmp_path):
    data = good("2099.01.02")
    eu.check(force=True, get=serve(manifest(5, "2099.01.02", data), data))
    for _ in range(2):
        start(tmp_path, "lambda: __import__('os')._exit(9)")
    assert start(tmp_path) == "False 2026.01.01"


def test_newer_app_wins(folder, tmp_path):
    data = good("2025.01.01")
    eu._download(str(folder), 5, manifest(5, "2025.01.01", data), manifest(5, "2025.01.01", data)["paquets"], lambda u, n: data)
    assert start(tmp_path) == "False 2026.01.01"
    assert not (folder / "5").exists()


def test_withdrawn_version(folder, tmp_path):
    data = good("2099.01.02")
    first = manifest(5, "2099.01.02", data)
    eu.check(force=True, get=serve(first, data))
    assert start(tmp_path) == "True 2099.01.02"
    eu._state["active"] = first
    eu.check(force=True, get=serve(dict(first, retires=[5]), data))
    assert start(tmp_path) == "False 2026.01.01"
