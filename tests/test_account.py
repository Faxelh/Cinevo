"""Compte Cinevo Pro : session, renouvellement, pannes (faux serveur)."""

import time

import pytest

from faxel.core import account


class Server:
    def __init__(self):
        self.calls, self.valid, self.token, self.down, self.confirm = [], "", 0, False, True

    def grant(self):
        self.token += 1
        self.valid = f"r{self.token}"
        return 200, {"access_token": f"a{self.token}", "refresh_token": self.valid, "expires_in": 3600, "user": {"email": "a@b.fr"}}

    def __call__(self, path, body, token=None):
        self.calls.append(path)
        if self.down:
            raise account.AccountError("reseau")
        if "refresh_token" in path:
            return self.grant() if body["refresh_token"] == self.valid else (400, {"error_code": "refresh_token_not_found"})
        if "grant_type=password" in path:
            return self.grant() if body["password"] == "bonmotdepasse" else (400, {"error_code": "invalid_credentials"})
        if "signup" in path:
            assert body["data"] == {"app": "cinevo"}
            return (200, {"id": "x"}) if self.confirm else self.grant()
        if "rpc" in path:
            if token != f"a{self.token}":
                return 401, {}
            return 200, {"error": "pseudo_pris"} if body["op"] == "save_profile" else {"profile": None, "requests": 2}
        return 200, {}


@pytest.fixture
def server(monkeypatch):
    fake = Server()
    monkeypatch.setattr(account, "_send", fake)
    account._forget()
    yield fake
    account._forget()


def test_without_account_no_network(server):
    assert account.run("restore", {})["signed"] is False
    assert account.run("feed", {})["failure"] == "connexion"
    assert server.calls == []


def test_login_restore_logout(server):
    assert account.run("login", {"email": "A@b.fr", "password": "non"})["failure"] == "identifiants"
    result = account.run("login", {"email": "A@b.fr ", "password": "bonmotdepasse"})
    assert result["session"] == "r1" and result["signed"] and result["requests"] == 2
    assert "session" not in account.run("feed", {})
    account._forget()
    again = account.run("restore", {"session": "r1"})
    assert again["session"] == "r2" and again["signed"]
    assert account.run("logout", {})["session"] == ""


def test_signup(server):
    assert account.run("signup", {"email": "a@b.fr", "password": "court", "agreed": True})["failure"] == "mot_de_passe"
    assert account.run("signup", {"email": "a@b.fr", "password": "bonmotdepasse"})["failure"] == "conditions"
    assert account.run("signup", {"email": "nimporte", "password": "bonmotdepasse", "agreed": True})["failure"] == "email"
    assert account.run("signup", {"email": "a@b.fr", "password": "bonmotdepasse", "agreed": True})["confirm"] == "a@b.fr"


def test_network_down_keeps_session(server):
    account.run("login", {"email": "a@b.fr", "password": "bonmotdepasse"})
    server.down = True
    account._state["until"] = 0
    result = account.run("feed", {})
    assert result["failure"] == "reseau" and result["signed"] and "session" not in result


def test_expired_and_revoked(server):
    account.run("login", {"email": "a@b.fr", "password": "bonmotdepasse"})
    account._state["access"] = "vieux"
    assert account.run("feed", {})["session"] == "r2"
    server.valid = "autre"
    account._state["until"] = time.time() - 5
    result = account.run("feed", {})
    assert result["failure"] == "connexion" and result["session"] == "" and not result["signed"]


def test_social_failure_and_unknown(server):
    account.run("login", {"email": "a@b.fr", "password": "bonmotdepasse"})
    assert account.run("save_profile", {"handle": "x"})["failure"] == "pseudo_pris"
    assert account.run("autre", {})["failure"] == "operation"
