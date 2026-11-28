"""Login com Firebase Authentication (ID token) e a checagem de dono do vaso.

    Authorization: Bearer <idToken>

- `exigir_usuario`: só o token vale (rota de vínculo).
- `autenticar`: token ou, durante a transição (AUTH_LEGADO_API_KEY=true), a X-API-Key antiga.
  Se vier o cabeçalho Authorization, vale o token: nunca cai para a chave.
- `exigir_dono` / `checar_dono`: o vaso precisa ser do usuário (404 se não existe, 403 se é de
  outro ou não tem dono). No modo legado, com a chave antiga, o dono não é conferido.

Nada aqui registra token, chave nem a mensagem das exceções (ela pode citar o token).
"""
import asyncio
import logging
from dataclasses import dataclass

from fastapi import Depends, Header, HTTPException, Path
from firebase_admin import auth as firebase_auth

from app.config import settings
from app.firebase_client import init_firebase
from app.seguranca import DEVICE_ID_PADRAO, chave_valida
from app.vinculo import repositorio

log = logging.getLogger("greensync.auth")

PRAZO_TOKEN_S = 10      # a conferência pode baixar os certificados do Google na primeira vez


@dataclass(frozen=True)
class Usuario:
    uid: str
    email: str | None = None


def _nao_autenticado(detalhe: str) -> HTTPException:
    return HTTPException(status_code=401, detail=detalhe, headers={"WWW-Authenticate": "Bearer"})


def _indisponivel() -> HTTPException:
    return HTTPException(status_code=503, detail="não foi possível conferir o login agora")


def token_do_cabecalho(authorization: str) -> str | None:
    """"Bearer abc" -> "abc". None se faltar ou não for desse formato."""
    partes = (authorization or "").split()
    if len(partes) != 2 or partes[0].lower() != "bearer":
        return None
    return partes[1]


async def verificar_token(authorization: str) -> Usuario:
    """Valida o ID token. 401 se ausente/inválido/expirado; 503 se não der para conferir."""
    token = token_do_cabecalho(authorization)
    if token is None:
        raise _nao_autenticado("envie Authorization: Bearer <idToken>")
    try:
        await asyncio.to_thread(init_firebase)
    except Exception as e:
        log.error("Firebase indisponível para conferir o login (%s)", type(e).__name__)
        raise _indisponivel() from None
    try:
        # Bloqueante (rede e criptografia): fora do loop de eventos.
        dados = await asyncio.wait_for(
            asyncio.to_thread(firebase_auth.verify_id_token, token), timeout=PRAZO_TOKEN_S)
    except firebase_auth.CertificateFetchError as e:
        log.error("Não consegui baixar os certificados do Google (%s)", type(e).__name__)
        raise _indisponivel() from None
    except (ValueError, firebase_auth.InvalidIdTokenError, firebase_auth.UserDisabledError) as e:
        # Expirado e revogado são subclasses de InvalidIdTokenError.
        log.info("Token recusado (%s)", type(e).__name__)
        raise _nao_autenticado("token inválido ou expirado") from None
    except Exception as e:
        log.error("Falha ao conferir o token (%s)", type(e).__name__)
        raise _indisponivel() from None
    uid = dados.get("uid") or dados.get("sub")
    if not isinstance(uid, str) or not uid:
        raise _nao_autenticado("token inválido ou expirado")
    return Usuario(uid=uid, email=dados.get("email"))


async def exigir_usuario(authorization: str = Header(default="")) -> Usuario:
    return await verificar_token(authorization)


async def autenticar(authorization: str = Header(default=""),
                     x_api_key: str = Header(default="")) -> Usuario | None:
    """Usuário do token, ou None quando entrou pela X-API-Key do modo legado."""
    if authorization.strip() or not settings.auth_legado_api_key:
        return await verificar_token(authorization)
    # Modo legado: a chave vale como valia antes do login (vazia no servidor = aberta, só dev).
    if not chave_valida(x_api_key):
        raise _nao_autenticado("X-API-Key inválida")
    return None


async def checar_dono(usuario: Usuario | None, device_id: str) -> None:
    """Levanta 404/403 se o vaso não for do usuário. Modo legado (None): não confere."""
    if usuario is None:
        return
    try:
        existe, dono = await repositorio.ler_dono(device_id)
    except Exception as e:
        # Sem conseguir conferir, não deixa passar.
        log.error("[%s] não consegui conferir o dono do vaso (%s)", device_id, type(e).__name__)
        raise HTTPException(status_code=502, detail="não foi possível conferir o acesso ao vaso") from None
    if not existe:
        raise HTTPException(status_code=404, detail="vaso não encontrado")
    if dono != usuario.uid:
        raise HTTPException(status_code=403, detail="este vaso não é seu")


async def exigir_dono(device_id: str = Path(pattern=DEVICE_ID_PADRAO),
                      usuario: Usuario | None = Depends(autenticar)) -> Usuario | None:
    """Dependência das rotas /dispositivos/{device_id}/...: login e dono do vaso."""
    await checar_dono(usuario, device_id)
    return usuario
