"""Veille quotidienne : ce qu'elle publie et ce qu'elle décide de recompiler (sans réseau)."""

import datetime
import importlib.util
import json
import os

import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("veille", os.path.join(HERE, "..", "scripts", "veille.py"))
if not os.path.isfile(spec.origin):
    pytest.skip("scripts/veille.py absent", allow_module_level=True)
veille = importlib.util.module_from_spec(spec)
spec.loader.exec_module(veille)

DAY = datetime.datetime(2026, 12, 26, 4, 23, tzinfo=datetime.timezone.utc)
VERSIONS = {"yt-dlp": "2026.12.20", "yt-dlp-ejs": "0.9.0", "certifi": "2026.11.20", "requests": "2.34.2", "urllib3": "2.8.1", "idna": "3.22"}


def pypi(url, data=None, token=None):
    name, version = url.split("/")[4:6]
    return {"urls": [{"filename": f"{name}-{version}.tar.gz", "url": "x", "digests": {"sha256": "1"}, "size": 1},
                     {"filename": f"{name}-{version}-py3-none-any.whl", "size": 1000, "digests": {"sha256": "a" * 64},
                      "url": f"https://files.pythonhosted.org/packages/{name}-{version}-py3-none-any.whl"}]}


def test_manifest_is_accepted_by_the_app():
    first = veille.new_manifest({}, VERSIONS, DAY, pypi)
    assert veille.engine_update.valid(first) and first["numero"] == 2026122604
    assert veille.new_manifest(first, VERSIONS, DAY, pypi) is None
    second = veille.new_manifest(dict(first, retires=[3]), dict(VERSIONS, certifi="2027.1.1"), DAY, pypi)
    assert second["numero"] == 2026122605 and second["retires"] == [3]


def test_gradle_components():
    text = 'implementation("androidx.media3:media3-ui:1.4.1")\nimplementation(composeBom)\nimplementation("net.java.dev.jna:jna:5.13.0@aar")'
    assert [(c["nom"], c["installe"]) for c in veille.gradle_components(text, "Cinevo", "Android")] == \
        [("androidx.media3:media3-ui", "1.4.1"), ("net.java.dev.jna:jna", "5.13.0")]


def test_latest_ignores_previews():
    xml = b"<version>1.9.0</version><version>1.10.0-beta01</version><version>1.10.1</version><version>1.11.0-rc01</version>"
    component = {"source": "Maven", "nom": "androidx.media3:media3-ui"}
    assert veille.latest(component, lambda url: xml if "dl.google.com" in url else b"") == "1.10.1"


def test_flaws():
    components = [{"app": "Cinevo", "systeme": "Android", "source": "Maven", "nom": "a:b", "installe": "1.4"},
                  {"app": "Cinevo", "systeme": "tous", "source": "PyPI", "nom": "requests", "installe": "2"}]

    def get(url, data=None, token=None):
        if data:
            assert data["queries"][0] == {"package": {"name": "a:b", "ecosystem": "Maven"}, "version": "1.4"}
            return {"results": [{"vulns": [{"id": "GHSA-1"}, {"id": "GHSA-2"}]}, {}]}
        if url.endswith("GHSA-2"):
            return {"withdrawn": "2026"}
        return {"aliases": ["CVE-2026-1"], "summary": "Fuite", "database_specific": {"severity": "HIGH"},
                "affected": [{"package": {"name": "a:b"}, "ranges": [{"events": [{"introduced": "0"}, {"fixed": "1.10"}, {"fixed": "1.3"}]}]}]}
    found = veille.flaws(components, get)
    assert [(f["id"], f["corrige"], f["gravite"]) for f in found] == [("CVE-2026-1", ["1.10"], "HIGH")]


def test_history_card_of_the_day():
    entries = [{"date": "2026-12-25T16:01:20Z", "titre": "Nouveautés du 25 décembre", "items": [{"texte": "a"}]}]
    veille.add_point(entries, DAY, veille.point_for("windows", "Qt 6.12.2"))
    veille.add_point(entries, DAY, veille.point_for("ios", "Python 3.13-b21"))
    assert len(entries) == 2 and entries[0]["titre"] == "Nouveautés du 26 décembre" and len(entries[0]["items"]) == 2
    assert entries[0]["items"][0]["plateforme"] == "ios" and entries[0]["items"][0]["date"] == "2026-12-26T04:23:00Z"
    assert entries[0]["titre_ru"] == "Новое 26 декабря"


@pytest.mark.parametrize("qt_day,wanted", [("2026-12-26T01:00:00Z", "oui"), ("2026-12-20T01:00:00Z", "non")])
def test_whole_run(tmp_path, monkeypatch, qt_day, wanted):
    root = tmp_path
    (root / "android" / "app" / "src" / "main" / "assets").mkdir(parents=True)
    (root / "ios" / "Resources").mkdir(parents=True)
    (root / "android" / "app" / "build.gradle.kts").write_text('implementation("androidx.media3:media3-ui:1.4.1")')
    history = [str(root / "ios" / "Resources" / "historique.json"), str(root / "android" / "app" / "src" / "main" / "assets" / "historique.json")]
    for path in history:
        veille.write_history(path, [{"date": "2026-12-25T16:01:20Z", "titre": "x", "items": []}])
    monkeypatch.setattr(veille, "ROOT", str(root))
    monkeypatch.setattr(veille, "MANIFEST", str(root / "moteur.json"))
    monkeypatch.setattr(veille, "REPORT", str(root / "veille" / "rapport.json"))
    monkeypatch.setattr(veille, "HISTORY", history)
    monkeypatch.setattr(veille, "installed", lambda: VERSIONS)
    monkeypatch.setattr(veille, "now", lambda: DAY)
    monkeypatch.setenv("GITHUB_OUTPUT", str(root / "sortie"))
    monkeypatch.setenv("GITHUB_STEP_SUMMARY", str(root / "resume"))

    def get(url, data=None, token=None):
        if "osv.dev" in url:
            return {"results": [{} for _ in data["queries"]]}
        if "api.github.com" in url and "/runs" in url:
            return {"workflow_runs": [{"status": "in_progress", "conclusion": None, "created_at": "2026-12-26T04:00:00Z", "run_number": 9},
                                      {"status": "completed", "conclusion": "success", "created_at": "2026-12-25T16:04:00Z", "run_number": 8}]}
        if "releases" in url:
            return [{"tag_name": "3.13-b20", "draft": False, "prerelease": False, "published_at": "2026-12-01T00:00:00Z"}]
        if url.endswith("/pyside6/json"):
            return {"info": {"version": "6.12.2"}, "urls": [{"upload_time_iso_8601": qt_day.replace("Z", ".123456Z")}]}
        return pypi(url)
    monkeypatch.setattr(veille, "fetch_json", get)
    monkeypatch.setattr(veille, "fetch", lambda url, data=None, token=None: b'implementation("a:b:1")' if "Music" in url else
                        b'{"info":{"version":"9"}}' if "pypi" in url else b"<version>1.10.1</version>")
    for function in (veille.wheel, veille.new_manifest, veille.flaws, veille.last_build, veille.apple_support, veille.pypi_date):
        monkeypatch.setattr(function, "__defaults__", tuple(get if d is not None and callable(d) else d for d in function.__defaults__))
    monkeypatch.setattr(veille.latest, "__defaults__", (veille.fetch,))
    report = veille.publish(True)
    assert report["erreurs"] == [] and report["failles"] == []
    assert (root / "sortie").read_text() == f"ios=non\nwindows={wanted}\n"
    assert json.loads((root / "moteur.json").read_text())["paquets"][0]["version"] == "2026.12.20"
    first, second = (open(p, encoding="utf-8").read() for p in history)
    assert first == second and ("Qt 6.12.2" in first) == (wanted == "oui")
    assert "Aucune faille connue" in (root / "resume").read_text()
    # Tests en échec : le moteur publié ne bouge pas.
    monkeypatch.setattr(veille, "installed", lambda: dict(VERSIONS, **{"yt-dlp": "2027.1.1"}))
    assert "refusé" in veille.publish(False)["actions"][0]
    assert json.loads((root / "moteur.json").read_text())["paquets"][0]["version"] == "2026.12.20"
