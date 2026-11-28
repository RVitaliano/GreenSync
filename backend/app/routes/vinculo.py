"""POST /dispositivos/vincular: o usuário digita no app o código do vaso e passa a ser o dono."""
import hashlib
import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field

from app.auth import Usuario, exigir_usuario
from app.config import settings
from app.limite import LimiteIndisponivel, verificar_limite_vinculo
from app.seguranca import DEVICE_ID_PADRAO
from app.vinculo import codigo, repositorio

log = logging.getLogger("greensync.vinculo")
router = APIRouter()

# Uma mensagem só para "não existe", "já vinculado" e "código errado": não revela qual foi.
INVALIDO = "código ou vaso inválido"


class VincularIn(BaseModel):
    device_id: str = Field(pattern=DEVICE_ID_PADRAO)
    codigo: str = Field(min_length=1, max_length=32)


def ip_do_cliente(request: Request) -> str:
    """IP de quem chamou. Atrás de N proxies confiáveis, é o N-ésimo de trás para frente no
    X-Forwarded-For (o que vem antes pode ter sido inventado pelo cliente)."""
    n = settings.proxies_confiaveis
    if n > 0:
        cadeia = [p.strip() for p in ",".join(request.headers.getlist("x-forwarded-for")).split(",") if p.strip()]
        if len(cadeia) >= n:
            return cadeia[-n]
    return request.client.host if request.client else "desconhecido"


def _marca_do_ip(ip: str) -> str:
    """Pedaço do SHA-256 do IP: serve para conferir PROXIES_CONFIAVEIS sem escrever o IP no log."""
    return hashlib.sha256(ip.encode()).hexdigest()[:16]


def _invalido() -> HTTPException:
    return HTTPException(status_code=404, detail=INVALIDO)


@router.post("/dispositivos/vincular")
async def vincular(body: VincularIn, request: Request, usuario: Usuario = Depends(exigir_usuario)):
    if not settings.codigo_pepper:
        raise HTTPException(status_code=503, detail="vínculo indisponível")

    ip = ip_do_cliente(request)
    log.info("[%s] tentativa de vínculo: ip#%s, X-Forwarded-For com %d entrada(s)", body.device_id,
             _marca_do_ip(ip), len([p for p in request.headers.get("x-forwarded-for", "").split(",") if p.strip()]))
    try:
        espera = await verificar_limite_vinculo(usuario.uid, ip)
    except LimiteIndisponivel:
        # Sem contador não há como segurar tentativa e erro: nega.
        raise HTTPException(status_code=503, detail="vínculo indisponível, tente mais tarde") from None
    if espera is not None:
        raise HTTPException(status_code=429, detail="muitas tentativas de vínculo, tente mais tarde",
                            headers={"Retry-After": str(espera)})

    try:
        _, dono = await repositorio.ler_dono(body.device_id)
        if dono == usuario.uid:
            raise HTTPException(status_code=409, detail="este vaso já está vinculado a você")
        prov = await repositorio.ler_provisionamento(body.device_id)
        # Compara sempre, exista ou não o provisionamento.
        confere = codigo.codigo_confere(body.device_id, body.codigo, (prov or {}).get("codigo_hash"))
        if not confere or prov.get("vinculado") is not False or dono is not None:
            raise _invalido()
        if not await repositorio.vincular(body.device_id, usuario.uid, usuario.email, prov["codigo_hash"]):
            raise _invalido()
    except HTTPException:
        raise
    except Exception as e:
        log.error("[%s] erro ao vincular (%s)", body.device_id, type(e).__name__)
        raise HTTPException(status_code=502, detail="não foi possível vincular o vaso agora") from None

    log.info("[%s] vaso vinculado", body.device_id)
    return {"device_id": body.device_id, "vinculado": True}
