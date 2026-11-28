"""Limite de perguntas por chave de API (REQ-FUNC-015, SRS 3.6.3).

Contador por janela fixa no Redis: cada chave de API tem um contador por
janela de tempo (ex.: 10 perguntas por minuto). Passou do limite, a rota
responde 429. Protege a cota do Gemini.

Se o Redis não estiver configurado ou cair, a pergunta passa (e o erro é
logado): preferimos o assistente no ar a derrubá-lo por causa do contador.
"""
import hashlib
import logging
import math
import time

from redis.exceptions import RedisError

from app import redis_client
from app.config import settings

log = logging.getLogger("greensync.limite")


def _agora() -> float:
    """Isolado numa função para os testes poderem controlar o relógio."""
    return time.time()


def _chave_redis(x_api_key: str, janela: int) -> str:
    # Só o hash vai para o Redis: a chave de API nunca fica guardada em texto.
    h = hashlib.sha256(x_api_key.encode()).hexdigest()[:16]
    return f"rl:{h}:{janela}"


async def verificar_limite(x_api_key: str) -> int | None:
    """Conta uma pergunta para esta chave.

    Devolve None se pode seguir, ou os segundos até a próxima janela se o
    limite estourou (vira o cabeçalho Retry-After).
    """
    r = redis_client.get_redis()
    if r is None:
        return None

    agora = _agora()
    janela_s = settings.janela_limite_s
    janela = int(agora // janela_s)
    chave = _chave_redis(x_api_key, janela)

    try:
        # MULTI/EXEC: o contador e a expiração andam juntos, então nunca
        # sobra uma chave sem prazo de validade.
        async with r.pipeline(transaction=True) as pipe:
            pipe.incr(chave)
            pipe.expire(chave, janela_s * 2)
            contagem, _ = await pipe.execute()
    except (RedisError, OSError) as e:
        log.error("Redis indisponível, limite ignorado nesta pergunta: %s", e)
        return None

    if contagem > settings.limite_perguntas:
        return max(1, math.ceil((janela + 1) * janela_s - agora))
    return None

def _chave_clipes(x_api_key: str, janela: int) -> str:
    h = hashlib.sha256(x_api_key.encode()).hexdigest()[:16]
    return f"wk:{h}:{janela}"


async def verificar_limite_clipes(x_api_key: str) -> int | None:
    """Palavra de ativação ligada: conta mais uma FALA (qualquer uma, ativada ou não) para esta chave.

    Mesmo critério do limite de perguntas (por chave de API), mas com janela fixa de 1 minuto e o
    limite WAKE_LIMITE_CLIPES_POR_MIN. Protege a cota do Gemini de um microfone que não para de
    mandar falas. Devolve None se pode seguir, ou os segundos até a próxima janela. Sem Redis, ou
    com o Redis fora do ar, deixa passar (igual ao limite de perguntas).
    """
    r = redis_client.get_redis()
    if r is None:
        return None

    agora = _agora()
    janela_s = 60
    janela = int(agora // janela_s)
    chave = _chave_clipes(x_api_key, janela)

    try:
        async with r.pipeline(transaction=True) as pipe:
            pipe.incr(chave)
            pipe.expire(chave, janela_s * 2)
            contagem, _ = await pipe.execute()
    except (RedisError, OSError) as e:
        log.error("Redis indisponível, limite de falas por minuto ignorado: %s", e)
        return None

    if contagem > settings.wake_limite_clipes_por_min:
        return max(1, math.ceil((janela + 1) * janela_s - agora))
    return None


# -------------------------------------------------- tentativas de vínculo ----

class LimiteIndisponivel(Exception):
    """Sem Redis não dá para contar tentativas: quem chama deve NEGAR."""


def _chave_vinculo(tipo: str, valor: str, janela: int) -> str:
    h = hashlib.sha256(valor.encode()).hexdigest()[:16]
    return f"vk:{tipo}:{h}:{janela}"


async def verificar_limite_vinculo(uid: str, ip: str) -> int | None:
    """Conta uma tentativa de vínculo para o usuário e para o IP.

    Devolve None se pode seguir, ou os segundos até a próxima janela se um dos dois estourou.
    Ao contrário do limite de perguntas, aqui a falha é FECHADA: sem Redis, levanta
    LimiteIndisponivel, para o código do vaso nunca poder ser tentado sem limite.
    """
    r = redis_client.get_redis()
    if r is None:
        raise LimiteIndisponivel("REDIS_URL vazia")

    agora = _agora()
    janela_s = max(1, settings.vinculo_janela_s)
    janela = int(agora // janela_s)

    try:
        async with r.pipeline(transaction=True) as pipe:
            for chave in (_chave_vinculo("u", uid, janela), _chave_vinculo("ip", ip, janela)):
                pipe.incr(chave)
                pipe.expire(chave, janela_s * 2)
            por_usuario, _, por_ip, _ = await pipe.execute()
    except (RedisError, OSError) as e:
        log.error("Redis indisponível, vínculo negado: %s", type(e).__name__)
        raise LimiteIndisponivel("Redis fora do ar") from None

    if por_usuario > settings.vinculo_max_tentativas or por_ip > settings.vinculo_max_tentativas_ip:
        return max(1, math.ceil((janela + 1) * janela_s - agora))
    return None
