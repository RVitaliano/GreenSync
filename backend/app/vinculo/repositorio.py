"""Firestore do vínculo: dono do vaso, provisionamento e perfil do usuário.

    devices/{deviceId}         ... + ownerUid (uid do dono; vazio ou ausente = sem dono)
    users/{uid}                email, criado_em
    provisionamento/{deviceId} codigo_hash, vinculado, atualizado_em

O SDK é síncrono, então tudo roda em asyncio.to_thread (como nos outros repositórios).
"""
import asyncio
from datetime import datetime, timezone

from firebase_admin import firestore

from app.config import settings
from app.firebase_client import init_firebase


class VasoJaVinculado(Exception):
    """O vaso já tem dono; só `redefinir=True` troca o código."""


def _agora() -> datetime:
    return datetime.now(timezone.utc)


def _ref(colecao: str, doc_id: str):
    return init_firebase().collection(colecao).document(doc_id)


def _dados(snap) -> dict:
    return (snap.to_dict() or {}) if snap.exists else {}


def dono_de(dados: dict) -> str | None:
    """O ownerUid do documento do vaso, ou None se vazio, ausente ou de tipo errado."""
    dono = dados.get("ownerUid")
    return dono if isinstance(dono, str) and dono else None


def _ler_dono_sync(device_id: str) -> tuple[bool, str | None]:
    snap = _ref("devices", device_id).get()
    return (True, dono_de(_dados(snap))) if snap.exists else (False, None)


def _ler_provisionamento_sync(device_id: str) -> dict | None:
    snap = _ref("provisionamento", device_id).get()
    return _dados(snap) if snap.exists else None


def _vincular_sync(device_id: str, uid: str, email: str | None, codigo_hash: str) -> bool:
    """Transação: confere de novo tudo o que pode ter mudado e grava dono, provisionamento e usuário."""
    db = init_firebase()
    vaso_ref = _ref("devices", device_id)
    prov_ref = _ref("provisionamento", device_id)
    usuario_ref = _ref("users", uid)

    @firestore.transactional
    def _tx(transaction) -> bool:
        # Todas as leituras antes de qualquer escrita (exigência do Firestore).
        vaso = vaso_ref.get(transaction=transaction)
        prov = prov_ref.get(transaction=transaction)
        usuario = usuario_ref.get(transaction=transaction)
        dados_prov = _dados(prov)
        if not prov.exists or dados_prov.get("vinculado") is not False:
            return False                       # alguém vinculou nesse meio tempo
        if dados_prov.get("codigo_hash") != codigo_hash:
            return False                       # o código foi trocado nesse meio tempo
        if dono_de(_dados(vaso)) not in (None, uid):
            return False
        # merge: cria o documento se preciso e preserva status, leitura_atual etc.
        transaction.set(vaso_ref, {"ownerUid": uid}, merge=True)
        transaction.update(prov_ref, {"vinculado": True, "atualizado_em": _agora()})
        if not usuario.exists:
            transaction.set(usuario_ref, {"email": email, "criado_em": _agora()})
        return True

    return _tx(db.transaction())


def criar_provisionamento_sync(device_id: str, codigo_hash: str, redefinir: bool = False) -> bool:
    """Grava o hash de um código novo. Devolve True se um vaso vinculado foi desvinculado.

    Recusa (VasoJaVinculado) um vaso com dono ou já marcado como vinculado, a não ser com
    `redefinir`, que também apaga o dono.
    """
    db = init_firebase()
    vaso_ref = _ref("devices", device_id)
    prov_ref = _ref("provisionamento", device_id)

    @firestore.transactional
    def _tx(transaction) -> bool:
        vaso = vaso_ref.get(transaction=transaction)
        prov = prov_ref.get(transaction=transaction)
        vinculado = dono_de(_dados(vaso)) is not None or _dados(prov).get("vinculado") is True
        if vinculado and not redefinir:
            raise VasoJaVinculado()
        if vinculado and vaso.exists:
            transaction.set(vaso_ref, {"ownerUid": ""}, merge=True)
        transaction.set(prov_ref, {"codigo_hash": codigo_hash, "vinculado": False, "atualizado_em": _agora()})
        return vinculado

    return _tx(db.transaction())


async def _com_prazo(funcao, *args):
    return await asyncio.wait_for(asyncio.to_thread(funcao, *args), timeout=settings.firestore_timeout_s)


async def ler_dono(device_id: str) -> tuple[bool, str | None]:
    """(o vaso existe?, uid do dono ou None)."""
    return await _com_prazo(_ler_dono_sync, device_id)


async def ler_provisionamento(device_id: str) -> dict | None:
    return await _com_prazo(_ler_provisionamento_sync, device_id)


async def vincular(device_id: str, uid: str, email: str | None, codigo_hash: str) -> bool:
    # Sem wait_for: abandonar uma transação de escrita no meio deixaria o resultado incerto.
    return await asyncio.to_thread(_vincular_sync, device_id, uid, email, codigo_hash)
