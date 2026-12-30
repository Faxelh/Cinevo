"""Règles de l'Espace enfant : durée, code et essais. Même calcul que KidsRules.swift et KidsRules.kt."""

import hashlib
import hmac
import re
import secrets


def valid_code(code):
    return bool(re.fullmatch(r"[0-9]{4,8}", code or ""))


def remaining(limit_minutes, watched):
    """Temps restant (secondes) ; None : pas de limite."""
    return max(0.0, limit_minutes * 60.0 - watched) if limit_minutes > 0 else None


def counted(gap):
    """Une pause, une veille ou un changement d'heure ne comptent pas."""
    return gap if 0 < gap <= 5 else 0.0


def wait(fails):
    """Attente avant un nouvel essai (secondes) : rien jusqu'à quatre erreurs, puis de plus en plus."""
    return 0.0 if fails < 5 else min(900.0, 60.0 * 2.0 ** (min(fails, 20) - 5))


def lock(code):
    """Le code n'est jamais gardé, seulement son empreinte salée."""
    salt = secrets.token_hex(16)
    return salt, hashlib.pbkdf2_hmac("sha256", code.encode(), bytes.fromhex(salt), 200_000).hex()


def opens(code, salt, digest):
    try:
        found = hashlib.pbkdf2_hmac("sha256", (code or "").encode(), bytes.fromhex(salt), 200_000).hex()
    except ValueError:
        return False
    return hmac.compare_digest(found, digest or "")
