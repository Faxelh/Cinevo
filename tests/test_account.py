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

    def __call__(self, path, body, token=None, method="POST"):
        self.calls.append(path)
        if self.down:
            raise account.AccountError("reseau")
        if "refresh_token" in path:
            return self.grant() if body["refresh_token"] == self.valid else (400, {"error_code": "refresh_token_not_found"})
        if "cinevo-connexion" in path:
            self.asked = body
            if body["op"] == "recover":
                return 200, {}
            return self.grant() if (body["handle"], body["password"]) == ("faxel_01", "bonmotdepasse") else (400, {"error_code": "invalid_credentials"})
        if "grant_type=password" in path:
            return self.grant() if body["password"] == "bonmotdepasse" else (400, {"error_code": "invalid_credentials"})
        if "verify" in path:
            self.proof = body
            return self.grant() if body.get("token_hash") == "h" * 40 or body.get("token") == "123456" else (403, {"error_code": "otp_expired"})
        if path == "/auth/v1/user":
            assert method == "PUT" and token == f"a{self.token}"
            self.change = body
            return 200, {}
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


@pytest.mark.parametrize("proof", [
    "123 456", "https://x.supabase.co/auth/v1/verify?token=" + "h" * 40 + "&type=recovery&redirect_to=https://site.org",
    "https://site.org/reset?token_hash=" + "h" * 40 + "&type=recovery",
    "https://www.google.com/url?q=https%3A%2F%2Fx.supabase.co%2Fauth%2Fv1%2Fverify%3Ftoken%3D" + "h" * 40 + "%26type%3Drecovery&sa=D"])
def test_reset_with_link_or_code(server, proof):
    result = account.run("reset", {"email": "a@b.fr", "proof": proof, "password": "nouveaumotdepasse"})
    assert result["signed"] and result["session"] == "r1" and server.change == {"password": "nouveaumotdepasse"}


def test_reset_refused(server):
    values = {"email": "a@b.fr", "password": "nouveaumotdepasse"}
    assert account.run("reset", dict(values, proof="bonjour"))["failure"] == "lien"
    assert account.run("reset", dict(values, proof="999999"))["failure"] == "lien_expire"
    assert account.run("reset", dict(values, proof="123456", password="court"))["failure"] == "mot_de_passe"
    assert not hasattr(server, "change")


def test_password_and_email_need_current_password(server):
    account.run("login", {"email": "a@b.fr", "password": "bonmotdepasse"})
    assert account.run("password", {"current": "faux", "password": "nouveaumotdepasse"})["failure"] == "identifiants"
    assert not hasattr(server, "change")
    assert account.run("password", {"current": "bonmotdepasse", "password": "nouveaumotdepasse"})["ok"]
    assert account.run("change_email", {"current": "bonmotdepasse", "email": "c@d.fr"})["ok"]
    assert server.change == {"email": "c@d.fr"}
    assert account.run("confirm", {"email": "a@b.fr", "proof": "123456"})["signed"]


def test_login_with_handle(server):
    result = account.run("login", {"email": " @Faxel_01 ", "password": "bonmotdepasse"})
    assert result["signed"] and result["session"] == "r1" and result["email"] == "a@b.fr"
    assert server.asked == {"op": "login", "handle": "faxel_01", "password": "bonmotdepasse"}
    assert not any("grant_type=password" in call for call in server.calls)
    account._forget()
    assert account.run("login", {"email": "faxel_01", "password": "non"})["failure"] == "identifiants"
    assert account.run("login", {"email": "a b", "password": "x"})["failure"] == "email"
    assert account.run("recover", {"email": "faxel_01"})["ok"] and server.asked["op"] == "recover"
    # À l'inscription, il faut un vrai e-mail.
    assert account.run("signup", {"email": "faxel_01", "password": "bonmotdepasse", "agreed": True})["failure"] == "email"
