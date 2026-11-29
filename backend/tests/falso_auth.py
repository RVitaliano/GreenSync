"""Firebase Authentication falso: troca `verify_id_token` por uma tabela de tokens (sem rede)."""
from firebase_admin import auth as firebase_auth

from app import auth as app_auth

USUARIOS = {"token-ana": {"uid": "ana", "email": "ana@exemplo.com"},
            "token-bia": {"uid": "bia", "email": "bia@exemplo.com"},
            **{f"token-u{i}": {"uid": f"u{i}", "email": f"u{i}@exemplo.com"} for i in range(30)}}


def verificar(token):
    if token == "token-expirado":
        raise firebase_auth.ExpiredIdTokenError(f"expirou: {token}", None)
    if token == "token-certificado":
        raise firebase_auth.CertificateFetchError(f"sem certificado: {token}", None)
    if token not in USUARIOS:
        raise firebase_auth.InvalidIdTokenError(f"token ruim: {token}")     # a mensagem cita o token
    return dict(USUARIOS[token])


def instalar(monkeypatch):
    monkeypatch.setattr(app_auth.firebase_auth, "verify_id_token", verificar)
    monkeypatch.setattr(app_auth, "init_firebase", lambda: None)


def bearer(token="token-ana"):
    return {"Authorization": f"Bearer {token}"}
