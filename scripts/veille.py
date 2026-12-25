"""Veille de chaque jour, lancée par GitHub (.github/workflows/veille.yml).

1. `moteur` : prend les dernières versions des paquets du moteur de téléchargement (les mêmes que l'app
   sait recevoir toute seule, voir src/faxel/core/engine_update.py). Les tests de Cinevo tournent avec ;
   s'ils passent, `publier` les inscrit dans moteur.json et les apps les prennent dans la journée.
2. `publier` : cherche les failles connues (base publique osv.dev) de tous les composants de Cinevo et de
   Music, note ce qui est en retard, et dit quelles apps recompiler (nouveau Python pour iPhone, nouveau
   Qt/Chromium pour Windows). Le compte rendu est écrit dans veille/rapport.json.
"""

import datetime
import json
import os
import re
import sys
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.join(ROOT, "src"))

from faxel.core import engine_update  # noqa: E402

MANIFEST = os.path.join(ROOT, "moteur.json")
REPORT = os.path.join(ROOT, "veille", "rapport.json")
HISTORY = (os.path.join(ROOT, "ios", "Resources", "historique.json"),
           os.path.join(ROOT, "android", "app", "src", "main", "assets", "historique.json"))
REPO = os.environ.get("GITHUB_REPOSITORY", "Faxelh/Cinevo")
MUSIC_GRADLE = "https://raw.githubusercontent.com/Faxelh/Music/main/android/app/build.gradle.kts"
MONTHS = {
    "fr": "janvier février mars avril mai juin juillet août septembre octobre novembre décembre".split(),
    "en": "January February March April May June July August September October November December".split(),
    "es": "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre".split(),
    "de": "Januar Februar März April Mai Juni Juli August September Oktober November Dezember".split(),
    "ru": "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split(),
}


def now():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def stamp(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def moment(text):
    return datetime.datetime.fromisoformat(re.sub(r"(\.\d+)?Z?$", "", text)).replace(tzinfo=datetime.timezone.utc)


def fetch(url, data=None, token=None):
    headers = {"User-Agent": "Cinevo-veille", "Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(data).encode()
    if token:
        headers["Authorization"] = "Bearer " + token
    with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=headers), timeout=40) as answer:
        return answer.read()


def fetch_json(url, data=None, token=None):
    return json.loads(fetch(url, data, token))


def read(path, default):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return default


def write(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(value, handle, ensure_ascii=False, indent=1)
        handle.write("\n")


# ----------------------------------------------------------------------
# Le moteur que les apps reçoivent toutes seules
# ----------------------------------------------------------------------

def wheel(name, version, get=fetch_json):
    """Adresse, empreinte et taille du paquet, telles que PyPI les publie."""
    for item in get(f"https://pypi.org/pypi/{name}/{version}/json")["urls"]:
        if item["filename"].endswith("-none-any.whl") and not item.get("yanked"):
            return {"nom": name, "version": version, "url": item["url"], "sha256": item["digests"]["sha256"], "taille": item["size"]}
    raise SystemExit(f"{name} {version} : pas de paquet en Python pur")


def new_manifest(old, versions, moment_, get=fetch_json):
    """moteur.json à publier, ou None si rien n'a changé. Un paquet ne revient jamais en arrière tout seul."""
    before = {p["nom"]: p["version"] for p in old.get("paquets") or []}
    if before == versions:
        return None
    manifest = {"api": engine_update.API, "python": "3.11", "numero": int(moment_.strftime("%Y%m%d%H")), "date": stamp(moment_),
                "paquets": [wheel(name, version, get) for name, version in versions.items()], "retires": old.get("retires") or []}
    if manifest["numero"] <= int(old.get("numero") or 0):
        manifest["numero"] = int(old["numero"]) + 1
    if engine_update.valid(manifest) is None:
        raise SystemExit("moteur.json refusé par la vérification de l'app")
    return manifest


def installed():
    """Versions que pip vient d'installer ensemble (donc compatibles entre elles)."""
    from importlib.metadata import version
    return {name: version(name) for name in engine_update.PACKAGES}


# ----------------------------------------------------------------------
# Composants et failles
# ----------------------------------------------------------------------

def gradle_components(text, app, system):
    found = []
    for name, version in re.findall(r'implementation\("([\w.\-]+:[\w.\-]+):([\w.\-]+)(?:@\w+)?"\)', text):
        found.append({"app": app, "systeme": system, "source": "Maven", "nom": name, "installe": version})
    return found


def latest(component, get=fetch):
    """Dernière version stable publiée."""
    if component["source"] == "PyPI":
        return json.loads(get(f"https://pypi.org/pypi/{component['nom']}/json"))["info"]["version"]
    group, name = component["nom"].split(":")
    google = group.startswith(("androidx.", "com.google.mlkit", "com.google.android", "com.google.mediapipe"))
    base = "https://dl.google.com/dl/android/maven2/" if google else "https://repo.maven.apache.org/maven2/"
    xml = get(f"{base}{group.replace('.', '/')}/{name}/maven-metadata.xml").decode()
    versions = [v for v in re.findall(r"<version>([^<]+)</version>", xml) if not re.search(r"alpha|beta|rc|dev|snapshot|-M\d", v, re.I)]
    return max(versions, key=engine_update.version_key) if versions else ""


def flaws(components, get=fetch_json):
    """Failles connues des versions installées, d'après osv.dev."""
    queries = [{"package": {"name": c["nom"], "ecosystem": c["source"]}, "version": c["installe"]} for c in components]
    results = get("https://api.osv.dev/v1/querybatch", {"queries": queries})["results"]
    found = []
    for component, result in zip(components, results):
        for item in result.get("vulns") or []:
            detail = get("https://api.osv.dev/v1/vulns/" + item["id"])
            if detail.get("withdrawn"):
                continue
            fixed = sorted({event["fixed"] for affected in detail.get("affected") or []
                            if affected.get("package", {}).get("name") == component["nom"]
                            for window in affected.get("ranges") or [] for event in window.get("events") or [] if "fixed" in event},
                           key=engine_update.version_key)
            found.append({"id": next((a for a in detail.get("aliases") or [] if a.startswith("CVE-")), item["id"]),
                          "app": component["app"], "systeme": component["systeme"], "nom": component["nom"],
                          "installe": component["installe"], "corrige": [v for v in fixed if engine_update.version_key(v) > engine_update.version_key(component["installe"])],
                          "gravite": (detail.get("database_specific") or {}).get("severity") or "",
                          "resume": (detail.get("summary") or detail.get("details") or "")[:240]})
    return found


# ----------------------------------------------------------------------
# Compilations
# ----------------------------------------------------------------------

def last_build(workflow, token, get=fetch_json):
    """(date de la dernière compilation réussie, état de la toute dernière)."""
    runs = get(f"https://api.github.com/repos/{REPO}/actions/workflows/{workflow}/runs?branch=main&per_page=30", token=token)["workflow_runs"]
    done = [r for r in runs if r["status"] == "completed" and r["conclusion"] != "cancelled"]
    good = next((r["created_at"] for r in done if r["conclusion"] == "success"), None)
    return (moment(good) if good else None), (done[0]["conclusion"] if done else ""), (done[0]["run_number"] if done else 0)


def apple_support(token, get=fetch_json):
    """Dernier Python 3.13 pour iPhone (il apporte OpenSSL) : (nom, date)."""
    for release in get("https://api.github.com/repos/beeware/Python-Apple-support/releases?per_page=40", token=token):
        if release["tag_name"].startswith("3.13-b") and not release["draft"] and not release["prerelease"]:
            return release["tag_name"], moment(release["published_at"])
    return "", None


def pypi_date(name, get=fetch_json):
    info = get(f"https://pypi.org/pypi/{name}/json")
    return info["info"]["version"], moment(info["urls"][0]["upload_time_iso_8601"])


def add_point(entries, moment_, point):
    """Ajoute un point daté à la carte du jour (créée si besoin)."""
    day = stamp(moment_)[:10]
    if not entries or entries[0]["date"][:10] != day:
        d, m = moment_.day, moment_.month - 1
        entries.insert(0, {"date": stamp(moment_), "titre": f"Nouveautés du {'1er' if d == 1 else d} {MONTHS['fr'][m]}",
                           "titre_en": f"What's new on {MONTHS['en'][m]} {d}", "titre_es": f"Novedades del {d} de {MONTHS['es'][m]}",
                           "titre_de": f"Neu am {d}. {MONTHS['de'][m]}", "titre_ru": f"Новое {d} {MONTHS['ru'][m]}", "items": []})
    entries[0]["items"].insert(0, dict(point, date=stamp(moment_)))
    entries[0]["date"] = stamp(moment_)
    return entries


def point_for(system, what):
    text = {
        "fr": f"Sécurité : composants mis à jour ({what}).", "en": f"Security: updated components ({what}).",
        "es": f"Seguridad: componentes actualizados ({what}).", "de": f"Sicherheit: aktualisierte Komponenten ({what}).",
        "ru": f"Безопасность: обновлены компоненты ({what}).",
    }
    return {"plateforme": system, "texte": text["fr"], **{code: text[code] for code in ("en", "es", "de", "ru")}}


# ----------------------------------------------------------------------

def publish(tests_ok):
    token = os.environ.get("GH_TOKEN")
    moment_ = now()
    report = {"date": stamp(moment_), "tests_moteur": bool(tests_ok), "erreurs": [], "actions": []}

    def attempt(label, work, default):
        try:
            return work()
        except Exception as error:  # noqa: BLE001 — un site muet n'arrête pas la veille, mais il est noté
            report["erreurs"].append(f"{label} : {type(error).__name__} {error}"[:200])
            return default

    old = read(MANIFEST, {})
    versions = installed()
    if tests_ok:
        manifest = attempt("moteur", lambda: new_manifest(old, versions, moment_), None)
        if manifest:
            write(MANIFEST, manifest)
            before = {p["nom"]: p["version"] for p in old.get("paquets") or []}
            changed = [f"{n} {v}" for n, v in versions.items() if before.get(n) != v]
            report["actions"].append("moteur publié : " + ", ".join(changed))
            old = manifest
    else:
        report["actions"].append("nouveau moteur refusé : les tests de Cinevo ne passent pas")
    report["moteur"] = {p["nom"]: p["version"] for p in old.get("paquets") or []}

    # Ce que contiennent les apps.
    with open(os.path.join(ROOT, "android", "app", "build.gradle.kts"), encoding="utf-8") as handle:
        components = gradle_components(handle.read(), "Cinevo", "Android")
    components += attempt("Music", lambda: gradle_components(fetch(MUSIC_GRADLE).decode(), "Music", "Android"), [])
    components += [{"app": "Cinevo", "systeme": "tous", "source": "PyPI", "nom": n, "installe": v} for n, v in report["moteur"].items()]
    qt, qt_date = attempt("PySide6", lambda: pypi_date("pyside6"), ("", None))
    if qt:
        components.append({"app": "Cinevo", "systeme": "Windows", "source": "PyPI", "nom": "pyside6", "installe": qt})
    for component in components:
        component["dernier"] = attempt(component["nom"], lambda c=component: latest(c), "")
    report["composants"] = components
    report["failles"] = attempt("osv.dev", lambda: flaws(components), None)

    # Apps à recompiler : un composant qu'elles prennent à la compilation est sorti depuis.
    support, support_date = attempt("Python pour iPhone", lambda: apple_support(token), ("", None))
    report["python_iphone"] = support
    rebuild, points = [], []
    builds = {}
    for system, workflow, what, when in (("ios", "faxel.yml", f"Python {support}", support_date),
                                         ("android", "faxel-android.yml", "", None),
                                         ("windows", "cinevo-windows.yml", f"Qt {qt}", qt_date)):
        good, state, number = attempt("compilation " + system, lambda w=workflow: last_build(w, token), (None, "", 0))
        builds[system] = {"derniere": state, "numero": number, "reussie": stamp(good) if good else ""}
        if when and good and when > good:
            rebuild.append(system)
            points.append((system, what))
    report["compilations"] = builds
    if points:
        entries = read(HISTORY[0], [])
        for system, what in points:
            add_point(entries, moment_, point_for(system, what))
            report["actions"].append(f"{system} recompilé : {what}")
        for path in HISTORY:
            write_history(path, entries)
    write(REPORT, report)
    output = os.environ.get("GITHUB_OUTPUT")
    if output:
        with open(output, "a", encoding="utf-8") as handle:
            for system in ("ios", "windows"):
                handle.write(f"{system}={'oui' if system in rebuild else 'non'}\n")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as handle:
            handle.write(markdown(report))
    return report


def write_history(path, entries):
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(entries, handle, ensure_ascii=False, indent=2)


def markdown(report):
    lines = ["## Veille du " + report["date"], ""]
    lines += ["- " + action for action in report["actions"]] or ["- Rien de nouveau à publier."]
    found = report["failles"]
    if found is None:
        lines.append("- Failles : la base osv.dev n'a pas répondu.")
    elif not found:
        lines.append(f"- Aucune faille connue dans les {len(report['composants'])} composants.")
    for flaw in found or []:
        lines.append(f"- **{flaw['id']}** {flaw['gravite']} · {flaw['app']} {flaw['systeme']} · {flaw['nom']} {flaw['installe']}"
                     f" → {', '.join(flaw['corrige']) or 'pas encore corrigé'} · {flaw['resume']}")
    late = [c for c in report["composants"] if c["dernier"] and engine_update.version_key(c["dernier"]) > engine_update.version_key(c["installe"])]
    if late:
        lines += ["", "| App | Composant | Installé | Dernier |", "|---|---|---|---|"]
        lines += [f"| {c['app']} | {c['nom']} | {c['installe']} | {c['dernier']} |" for c in late]
    lines += ["- ⚠ " + error for error in report["erreurs"]]
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    if sys.argv[1:2] == ["versions"]:
        print(json.dumps(installed(), indent=1))
    elif sys.argv[1:2] == ["publier"]:
        print(json.dumps(publish(os.environ.get("TESTS") == "ok"), ensure_ascii=False, indent=1))
    else:
        raise SystemExit("veille.py versions | publier")
