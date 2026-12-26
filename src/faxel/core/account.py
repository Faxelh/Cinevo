"""Cinevo Pro : le compte (facultatif) et les amis, pour les trois apps.

Sans compte, rien de ce fichier ne touche au réseau. Le serveur est Supabase ; la clé ci-dessous est
publique par nature : elle n'ouvre rien sans être connecté, et tout passe par la fonction « cinevo »
(voir supabase/cinevo_pro.sql), qui vérifie qui demande quoi.

Le jeton qui garde la session n'est jamais écrit ici : chaque réponse le donne à l'app (« session ») quand il
change, et l'app le range dans le trousseau du système.
"""

import json
import logging
import threading
import time
import urllib.error
import urllib.request

log = logging.getLogger("faxel.compte")

BASE = "https://alsehtonnrpptsdigvdb.supabase.co"
KEY = "sb_publishable_hWaYk6Wfes2BXcPDgiu2xw_85agtmek"
SOCIAL = {"me", "save_profile", "delete", "search", "friends", "feed", "post", "unpost", "ask", "accept",
          "remove", "block", "unblock", "report"}

_lock = threading.RLock()
_state = {"access": "", "refresh": "", "until": 0.0, "email": ""}


class AccountError(Exception):
    """`code` : un mot que chaque app traduit."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


def _send(path, body, token=None):
    from faxel.core import net
    headers = {"apikey": KEY, "Content-Type": "application/json", "User-Agent": "Cinevo"}
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(BASE + path, data=json.dumps(body).encode(), headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=25, context=net.ssl_context()) as answer:
            data = answer.read(4 * 1024 * 1024)
            return answer.status, json.loads(data) if data else {}
    except urllib.error.HTTPError as error:
        try:
            value = json.loads(error.read(65536) or b"{}")
        except ValueError:
            value = {}
        return error.code, value if isinstance(value, dict) else {}
    except Exception as error:  # noqa: BLE001
        log.info("Serveur injoignable : %s", type(error).__name__)
        raise AccountError("reseau") from None


def _failure(status, value):
    code = str(value.get("error_code") or value.get("code") or value.get("error") or "")
    known = {"invalid_credentials": "identifiants", "invalid_grant": "identifiants", "email_not_confirmed": "a_confirmer",
             "user_already_exists": "deja_inscrit", "email_exists": "deja_inscrit", "weak_password": "mot_de_passe",
             "email_address_invalid": "email", "validation_failed": "email", "signup_disabled": "ferme",
             "over_email_send_rate_limit": "patience", "over_request_rate_limit": "patience", "user_banned": "suspendu"}
    if code in known:
        return AccountError(known[code])
    return AccountError("patience" if status == 429 else "serveur")


def _keep(value):
    _state.update(access=value["access_token"], refresh=value["refresh_token"],
                  until=time.time() + float(value.get("expires_in") or 3600) - 60,
                  email=(value.get("user") or {}).get("email") or _state["email"])


def _forget():
    _state.update(access="", refresh="", until=0.0, email="")


def _token():
    """Jeton valable, renouvelé si besoin. Une panne de réseau ne déconnecte jamais."""
    if not _state["refresh"]:
        raise AccountError("connexion")
    if not _state["access"] or time.time() >= _state["until"]:
        status, value = _send("/auth/v1/token?grant_type=refresh_token", {"refresh_token": _state["refresh"]})
        if status == 200 and value.get("access_token"):
            _keep(value)
        elif status in (400, 401, 403):
            _forget()
            raise AccountError("connexion")
        else:
            raise _failure(status, value)
    return _state["access"]


def _social(op, args):
    for attempt in (1, 2):
        status, value = _send("/rest/v1/rpc/cinevo", {"op": op, "args": args}, _token())
        if status == 401 and attempt == 1:
            _state["until"] = 0.0
            continue
        break
    if status != 200 or not isinstance(value, dict):
        raise _failure(status, value if isinstance(value, dict) else {})
    if value.get("error"):
        raise AccountError(str(value["error"]))
    if op == "delete":
        _forget()
    return value


def _credentials(args):
    email = str(args.get("email") or "").strip().lower()
    if "@" not in email or "." not in email.rpartition("@")[2] or len(email) > 254 or " " in email:
        raise AccountError("email")
    return email


def _run(op, args):
    if op == "restore":
        if args.get("session"):
            _state.update(refresh=str(args["session"]), access="", until=0.0)
        return _social("me", {}) if _state["refresh"] else {"profile": None, "requests": 0}
    if op == "signup":
        email, password = _credentials(args), str(args.get("password") or "")
        if len(password) < 8:
            raise AccountError("mot_de_passe")
        if not args.get("agreed"):
            raise AccountError("conditions")
        status, value = _send("/auth/v1/signup", {"email": email, "password": password, "data": {"app": "cinevo"}})
        if status != 200:
            raise _failure(status, value)
        if value.get("access_token"):
            _keep(value)
            return _social("me", {})
        return {"confirm": email}
    if op == "login":
        status, value = _send("/auth/v1/token?grant_type=password",
                              {"email": _credentials(args), "password": str(args.get("password") or "")})
        if status != 200 or not value.get("access_token"):
            raise _failure(status, value)
        _keep(value)
        return _social("me", {})
    if op == "recover":
        status, value = _send("/auth/v1/recover", {"email": _credentials(args)})
        if status != 200:
            raise _failure(status, value)
        return {"ok": True}
    if op == "logout":
        try:
            _send("/auth/v1/logout?scope=local", {}, _token())
        except AccountError:
            pass
        _forget()
        return {"ok": True}
    if op in SOCIAL:
        return _social(op, {key: value for key, value in args.items() if key not in ("op", "password")})
    raise AccountError("operation")


def run(op, args):
    """Point d'entrée des apps. « session » n'est présent que s'il faut ranger une nouvelle valeur (vide = déconnecté)."""
    with _lock:
        before = args.get("session") if op == "restore" and args.get("session") else _state["refresh"]
        try:
            result = dict(_run(op, args))
        except AccountError as error:
            result = {"failure": error.code}
        if _state["refresh"] != before:
            result["session"] = _state["refresh"]
        result["signed"] = bool(_state["refresh"])
        result["email"] = _state["email"]
        return result
