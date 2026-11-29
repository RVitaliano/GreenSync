"""Código de vínculo do vaso: geração, normalização e conferência. Funções puras.

O código em texto puro só existe na tela de quem roda o script e no que o usuário digita. No
Firestore fica apenas o HMAC-SHA256 dele, com o segredo CODIGO_PEPPER. Nada aqui registra log.
"""
import hashlib
import hmac
import secrets

from app.config import settings

# Sem caracteres que se confundem: 0/O, 1/I/L.
ALFABETO = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
TAMANHO = 8

# Usado para fazer a mesma comparação quando não há provisionamento (o tempo não revela o caso).
HASH_FICTICIO = "0" * 64


class PepperAusente(Exception):
    """CODIGO_PEPPER vazio: não dá para gerar nem conferir códigos."""


def gerar_codigo() -> str:
    return "".join(secrets.choice(ALFABETO) for _ in range(TAMANHO))


def formatar_codigo(codigo: str) -> str:
    """"ABCDEFGH" -> "ABCD-EFGH" (mais fácil de ler e digitar)."""
    return f"{codigo[:4]}-{codigo[4:]}"


def normalizar_codigo(digitado: str) -> str:
    """Aceita minúsculas, espaços e hífens."""
    return "".join(c for c in (digitado or "") if not c.isspace() and c != "-").upper()


def hash_codigo(device_id: str, codigo: str) -> str:
    """HMAC-SHA256 de "device_id:código" (o hash de um vaso não vale para outro)."""
    if not settings.codigo_pepper:
        raise PepperAusente()
    mensagem = f"{device_id}:{normalizar_codigo(codigo)}".encode()
    return hmac.new(settings.codigo_pepper.encode(), mensagem, hashlib.sha256).hexdigest()


def codigo_confere(device_id: str, codigo: str, hash_guardado) -> bool:
    """Comparação em tempo constante. Hash ausente ou torto compara com um fictício e dá False."""
    guardado = hash_guardado if isinstance(hash_guardado, str) and hash_guardado else None
    iguais = hmac.compare_digest(hash_codigo(device_id, codigo).encode(),
                                 (guardado or HASH_FICTICIO).encode())
    return iguais and guardado is not None
