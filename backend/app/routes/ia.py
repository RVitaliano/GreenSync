"""Rota de texto do assistente (ADR-018, camada 1: testável sem hardware)."""
import asyncio
import logging

from fastapi import APIRouter, Depends, Header, HTTPException
from pydantic import BaseModel, Field, field_validator

from app.agenda.servico import tratar_acao
from app.ai.responder import IAError, responder
from app.ai.tela import decidir_tela
from app.auth import Usuario, autenticar, checar_dono
from app.contexto import ler_contexto, salvar_turno
from app.firebase_client import ler_leitura_segura
from app.limite import verificar_limite
from app.seguranca import DEVICE_ID_PADRAO

log = logging.getLogger("greensync.ia")
router = APIRouter()


class PerguntaIn(BaseModel):
    device_id: str = Field(pattern=DEVICE_ID_PADRAO)
    pergunta: str = Field(min_length=1, max_length=500)

    @field_validator("pergunta")
    @classmethod
    def sem_espacos_nas_pontas(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("a pergunta está vazia")
        return v


@router.post("/perguntar")
async def perguntar(body: PerguntaIn, usuario: Usuario | None = Depends(autenticar),
                    x_api_key: str = Header(default="")):
    # Esta rota também rega (pedido em texto), então exige o dono do vaso.
    await checar_dono(usuario, body.device_id)

    # Só chega aqui quem é dono do vaso (ou tem a chave, no modo legado), então tentativa recusada
    # não gasta o limite. Com login, o limite é por usuário; no legado, por chave de API.
    espera = await verificar_limite(f"uid:{usuario.uid}" if usuario else x_api_key)
    if espera is not None:
        raise HTTPException(
            status_code=429,
            detail="limite de perguntas atingido, tente de novo em instantes",
            headers={"Retry-After": str(espera)},
        )

    # Dados do vaso e conversa recente, buscados ao mesmo tempo.
    leitura, historico = await asyncio.gather(
        ler_leitura_segura(body.device_id), ler_contexto(body.device_id)
    )

    try:
        r = await responder(body.pergunta, leitura, historico=historico)
    except IAError as e:
        log.error("IA falhou: %s", e)
        raise HTTPException(status_code=502, detail="assistente indisponível")

    # Pedido de rega/cancelamento: o backend valida e responde com a frase oficial.
    rega = await tratar_acao(r.get("acao"), body.pergunta, body.device_id, leitura, r["estado"], "texto")

    texto = rega["fala"] if rega else r["texto"]
    await salvar_turno(body.device_id, body.pergunta, texto)   # a planta lembra desta troca

    return {
        "texto": texto,
        "estado": r["estado"],
        "tela": decidir_tela(body.pergunta),
        "modelo": r["modelo"],
        # None = não houve pedido de rega. Senão: resultado (agendada, recusada, cancelada...) e id.
        "rega": {"resultado": rega["resultado"], "id": rega["id"]} if rega else None,
    }