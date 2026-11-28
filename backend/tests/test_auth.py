"""Login por ID token, dono do vaso, modo legado e o que NÃO mudou (/audio, firmware, reverter)."""
import logging
import threading

import google.auth.credentials
import pytest
import firebase_admin
from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient
from firebase_admin import auth as firebase_auth
from firebase_admin import credentials

from app import auth as app_auth
from app.agenda import servico
from app.config import settings
from app.ota import repositorio as repo_ota
from app.routes import dispositivos as rota_disp
from app.routes import firmware as rota_fw
from app.routes import ia as rota_ia
from app.vinculo import repositorio as repo_vinculo
from tests import falso_auth
from tests.falso_auth import bearer
from tests.falso_firestore import FIRESTORE_FALSO, DbFalso
from tests.falsos import leitura_ok
from tests.test_rota_audio import client as cliente_audio  # noqa: F401  (fixture reaproveitado)
from tests.test_rota_audio import post as post_audio
from tests.test_rota_regar import Montagem

CHAVE = "chave-antiga-do-app"


# ------------------------------------------------------- cabeçalho e token ----

@pytest.mark.parametrize("cabecalho,esperado", [
    ("Bearer abc", "abc"), ("bearer abc", "abc"), ("  Bearer   abc  ", "abc"),
    ("", None), ("Bearer", None), ("Bearer ", None), ("Basic abc", None), ("abc", None),
    ("Bearer abc def", None),
])
def test_token_do_cabecalho(cabecalho, esperado):
    assert app_auth.token_do_cabecalho(cabecalho) == esperado


@pytest.mark.anyio
async def test_token_valido_devolve_uid_e_email(monkeypatch):
    falso_auth.instalar(monkeypatch)
    u = await app_auth.verificar_token("Bearer token-ana")
    assert (u.uid, u.email) == ("ana", "ana@exemplo.com")


@pytest.mark.anyio
@pytest.mark.parametrize("cabecalho,status", [
    ("", 401), ("Basic x", 401), ("Bearer token-inventado", 401), ("Bearer token-expirado", 401),
    ("Bearer token-certificado", 503),
])
async def test_token_recusado(monkeypatch, cabecalho, status):
    falso_auth.instalar(monkeypatch)
    with pytest.raises(HTTPException) as e:
        await app_auth.verificar_token(cabecalho)
    assert e.value.status_code == status
    if status == 401:
        assert e.value.headers == {"WWW-Authenticate": "Bearer"}


@pytest.mark.anyio
@pytest.mark.parametrize("erro,status", [
    (ValueError("x"), 401), (firebase_auth.UserDisabledError("x"), 401), (RuntimeError("x"), 503),
])
async def test_outros_erros_da_conferencia(monkeypatch, erro, status):
    falso_auth.instalar(monkeypatch)

    def quebra(token):
        raise erro

    monkeypatch.setattr(app_auth.firebase_auth, "verify_id_token", quebra)
    with pytest.raises(HTTPException) as e:
        await app_auth.verificar_token("Bearer qualquer")
    assert e.value.status_code == status


@pytest.mark.anyio
async def test_firebase_que_nao_inicializa_e_503_e_nao_401(monkeypatch):
    falso_auth.instalar(monkeypatch)

    def sem_chave():
        raise ValueError("chave de serviço inválida")

    monkeypatch.setattr(app_auth, "init_firebase", sem_chave)
    with pytest.raises(HTTPException) as e:
        await app_auth.verificar_token("Bearer token-ana")
    assert e.value.status_code == 503


@pytest.mark.anyio
@pytest.mark.parametrize("dados", [{}, {"uid": ""}, {"uid": 5}])
async def test_token_sem_uid_e_recusado(monkeypatch, dados):
    falso_auth.instalar(monkeypatch)
    monkeypatch.setattr(app_auth.firebase_auth, "verify_id_token", lambda t: dados)
    with pytest.raises(HTTPException) as e:
        await app_auth.verificar_token("Bearer x")
    assert e.value.status_code == 401


@pytest.mark.anyio
async def test_a_conferencia_roda_fora_do_loop_de_eventos(monkeypatch):
    falso_auth.instalar(monkeypatch)
    onde = []

    def anota(token):
        onde.append(threading.get_ident())
        return {"uid": "ana"}

    monkeypatch.setattr(app_auth.firebase_auth, "verify_id_token", anota)
    await app_auth.verificar_token("Bearer x")
    assert onde and onde[0] != threading.get_ident()


@pytest.mark.anyio
async def test_token_nunca_aparece_no_log_nem_na_resposta(monkeypatch, caplog):
    falso_auth.instalar(monkeypatch)                      # as exceções falsas citam o token
    with caplog.at_level(logging.DEBUG):
        for t in ("SEGREDO-TOKEN", "token-expirado", "token-certificado"):
            with pytest.raises(HTTPException) as e:
                await app_auth.verificar_token(f"Bearer {t}")
            assert t not in str(e.value.detail)
    for t in ("SEGREDO-TOKEN", "token-expirado", "token-certificado"):
        assert t not in caplog.text


def test_a_biblioteca_real_recusa_token_torto_com_as_excecoes_que_tratamos():
    """Sem rede: um token mal formado é recusado antes de qualquer download de certificado."""
    class Anonima(credentials.Base):
        def get_credential(self):
            return google.auth.credentials.AnonymousCredentials()

    app = firebase_admin.initialize_app(Anonima(), {"projectId": "teste"}, name="teste-auth")
    try:
        for token in ("lixo", "a.b.c", ""):
            with pytest.raises((ValueError, firebase_auth.InvalidIdTokenError)):
                firebase_auth.verify_id_token(token, app=app)
        assert issubclass(firebase_auth.ExpiredIdTokenError, firebase_auth.InvalidIdTokenError)
        assert issubclass(firebase_auth.RevokedIdTokenError, firebase_auth.InvalidIdTokenError)
    finally:
        firebase_admin.delete_app(app)


# ------------------------------------------------------------------ rotas ----

@pytest.fixture
def m(monkeypatch):
    """regar, atualizar, perguntar, reverter e firmware, com Firestore, MQTT, login e Gemini falsos."""
    m = Montagem()
    m.db = DbFalso()
    m.db.store["devices"] = {
        "vaso-ana": {"ownerUid": "ana"}, "vaso-bia": {"ownerUid": "bia"},
        "vaso-livre": {"ownerUid": ""}, "vaso-novo": {"status": "online"},
    }
    m.chamadas = {}
    falso_auth.instalar(monkeypatch)
    monkeypatch.setattr(settings, "api_key", CHAVE)
    monkeypatch.setattr(settings, "admin_api_key", "admin-secreta")
    for modulo in (repo_vinculo, repo_ota):
        monkeypatch.setattr(modulo, "init_firebase", lambda: m.db)
        monkeypatch.setattr(modulo, "firestore", FIRESTORE_FALSO)
    monkeypatch.setattr(servico, "agendador", m.ag)

    async def leitura(device_id):
        return m.leitura

    async def limite(chave):
        m.chamadas["limite"] = chave
        return None

    async def responder(pergunta, dados, historico=None):
        m.chamadas["gemini"] = True
        return {"texto": "Oi.", "estado": {"estado": "ok", "problemas": []}, "modelo": "falso"}

    async def contexto(device_id):
        return []

    async def salvar(*a):
        pass

    async def sem_rega(*a, **kw):
        return None

    monkeypatch.setattr(rota_disp, "ler_leitura_segura", leitura)
    for nome, falso in (("ler_leitura_segura", leitura), ("verificar_limite", limite), ("responder", responder),
                        ("ler_contexto", contexto), ("salvar_turno", salvar), ("tratar_acao", sem_rega)):
        monkeypatch.setattr(rota_ia, nome, falso)

    app = FastAPI()
    for r in (rota_disp.router, rota_ia.router, rota_fw.router):
        app.include_router(r)
    m.client = TestClient(app)
    return m


def chamar(m, rota, vaso, cab):
    if rota == "perguntar":
        return m.client.post("/perguntar", headers=cab, json={"device_id": vaso, "pergunta": "Oi?"})
    corpo = {"alvo": "wroom"} if rota == "atualizar" else None
    return m.client.post(f"/dispositivos/{vaso}/{rota}", headers=cab, json=corpo)


def sem_efeito(m):
    return m.publicados == [] and m.repo.docs == {} and "gemini" not in m.chamadas and "limite" not in m.chamadas


ROTAS = ["regar", "atualizar", "perguntar"]


@pytest.mark.parametrize("rota", ROTAS)
def test_dono_do_vaso_recebe_200(m, rota):
    assert chamar(m, rota, "vaso-ana", bearer("token-ana")).status_code == 200


def test_dono_rega_e_o_comando_e_publicado(m):
    r = chamar(m, "regar", "vaso-ana", bearer("token-ana"))
    assert r.json()["resultado"] == "agendada"
    assert [d for d, _ in m.publicados] == ["vaso-ana"]


def test_as_regras_da_rega_continuam_valendo_para_o_dono(m):
    m.leitura = leitura_ok(status_vaso="offline")
    assert chamar(m, "regar", "vaso-ana", bearer()).json() == {"resultado": "recusada", "id": None, "motivo": "offline"}
    m.leitura = leitura_ok(umidade_solo=95)
    assert chamar(m, "regar", "vaso-ana", bearer()).json()["motivo"] == "solo_encharcado"
    assert m.publicados == []


def test_limite_de_perguntas_com_login_e_por_usuario(m):
    chamar(m, "perguntar", "vaso-ana", bearer("token-ana"))
    assert m.chamadas["limite"] == "uid:ana"


@pytest.mark.parametrize("rota", ROTAS)
@pytest.mark.parametrize("cab", [{}, {"Authorization": "Bearer "}, {"Authorization": "Basic abc"},
                                 bearer("token-inventado"), bearer("token-expirado")])
def test_sem_token_ou_com_token_ruim_da_401(m, rota, cab):
    r = chamar(m, rota, "vaso-ana", cab)
    assert r.status_code == 401 and r.headers["www-authenticate"] == "Bearer"
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
@pytest.mark.parametrize("vaso", ["vaso-bia", "vaso-livre", "vaso-novo"])
def test_vaso_de_outro_ou_sem_dono_da_403(m, rota, vaso):
    r = chamar(m, rota, vaso, bearer("token-ana"))
    assert r.status_code == 403
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
def test_vaso_inexistente_da_404(m, rota):
    assert chamar(m, rota, "vaso-fantasma", bearer("token-ana")).status_code == 404
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
def test_firestore_fora_na_checagem_do_dono_nao_deixa_passar(m, monkeypatch, rota):
    async def quebra(device_id):
        raise RuntimeError("firestore fora")

    monkeypatch.setattr(repo_vinculo, "ler_dono", quebra)
    r = chamar(m, rota, "vaso-ana", bearer("token-ana"))
    assert r.status_code == 502 and "firestore" not in r.text.lower()
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ["regar", "atualizar"])
def test_device_id_invalido_continua_422(m, rota):
    assert chamar(m, rota, "vaso.01", bearer()).status_code == 422


def test_corpo_invalido_de_quem_nao_e_dono_nao_chega_a_validar(m):
    r = m.client.post("/dispositivos/vaso-bia/atualizar", headers=bearer("token-ana"), json={"alvo": "lixo"})
    assert r.status_code == 403


# ------------------------------------------------------------ modo legado ----

def test_legado_desligado_por_padrao():
    assert settings.auth_legado_api_key is False


@pytest.mark.parametrize("rota", ROTAS)
def test_com_legado_desligado_a_chave_antiga_nao_vale(m, rota):
    assert chamar(m, rota, "vaso-ana", {"X-API-Key": CHAVE}).status_code == 401
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
def test_com_legado_desligado_chave_vazia_no_servidor_nao_abre_as_rotas_do_app(m, monkeypatch, rota):
    monkeypatch.setattr(settings, "api_key", "")
    assert chamar(m, rota, "vaso-ana", {}).status_code == 401


@pytest.mark.parametrize("rota", ROTAS)
@pytest.mark.parametrize("vaso", ["vaso-ana", "vaso-bia"])
def test_com_legado_ligado_a_chave_antiga_vale_sem_checar_dono(m, monkeypatch, rota, vaso):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    assert chamar(m, rota, vaso, {"X-API-Key": CHAVE}).status_code == 200


def test_com_legado_o_limite_de_perguntas_continua_por_chave(m, monkeypatch):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    chamar(m, "perguntar", "vaso-ana", {"X-API-Key": CHAVE})
    assert m.chamadas["limite"] == CHAVE


@pytest.mark.parametrize("rota", ROTAS)
@pytest.mark.parametrize("cab", [{}, {"X-API-Key": "errada"}])
def test_com_legado_chave_errada_ou_ausente_da_401(m, monkeypatch, rota, cab):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    assert chamar(m, rota, "vaso-ana", cab).status_code == 401
    assert sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
def test_com_legado_um_token_ruim_nao_cai_para_a_chave(m, monkeypatch, rota):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    r = chamar(m, rota, "vaso-ana", {**bearer("token-inventado"), "X-API-Key": CHAVE})
    assert r.status_code == 401 and sem_efeito(m)


@pytest.mark.parametrize("rota", ROTAS)
def test_com_legado_o_token_continua_checando_o_dono(m, monkeypatch, rota):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    r = chamar(m, rota, "vaso-bia", {**bearer("token-ana"), "X-API-Key": CHAVE})
    assert r.status_code == 403 and sem_efeito(m)
    assert chamar(m, rota, "vaso-ana", bearer("token-ana")).status_code == 200


# ------------------------------------------------------- o que não mudou ----

def test_reverter_continua_so_de_administrador(m):
    url, corpo = "/dispositivos/vaso-ana/reverter", {"alvo": "wroom"}
    assert m.client.post(url, headers=bearer("token-ana"), json=corpo).status_code == 401
    r = m.client.post("/dispositivos/vaso-bia/reverter", headers={"X-Admin-Key": "admin-secreta"}, json=corpo)
    assert r.status_code == 200                                      # admin não precisa ser dono


def test_firmware_continua_so_com_a_chave_de_administrador(m):
    corpo = {"versao": "1.0.0", "url": "https://github.com/o/r/f.bin", "sha256": "ab" * 32}
    assert m.client.put("/firmware/wroom", headers=bearer("token-ana"), json=corpo).status_code == 401
    r = m.client.put("/firmware/wroom", headers={"X-Admin-Key": "admin-secreta"}, json=corpo)
    assert r.status_code == 200


def test_audio_continua_com_x_api_key_mesmo_com_o_legado_desligado(cliente_audio):
    assert settings.auth_legado_api_key is False
    assert post_audio(cliente_audio).status_code == 200


@pytest.mark.parametrize("chave", [None, "errada"])
def test_audio_nao_aceita_token_no_lugar_da_chave(cliente_audio, monkeypatch, chave):
    falso_auth.instalar(monkeypatch)
    cab = {"Content-Type": "audio/wav", "X-Device-Id": "vaso-01", **bearer("token-ana")}
    if chave:
        cab["X-API-Key"] = chave
    from tests.test_rota_audio import wav
    r = cliente_audio.post("/audio", content=wav(), headers=cab)
    assert r.status_code == 401
    assert "audio" not in cliente_audio.chamadas


# ----------------------------------------------------------------- avisos ----

def avisos(monkeypatch, caplog, **valores):
    from app import main
    for nome, valor in valores.items():
        monkeypatch.setattr(settings, nome, valor)
    with caplog.at_level(logging.WARNING, logger="greensync"):
        main.avisar_login()
    return caplog.text


def test_avisa_quando_o_legado_esta_ligado(monkeypatch, caplog):
    texto = avisos(monkeypatch, caplog, auth_legado_api_key=True, codigo_pepper="p" * 32)
    assert "AUTH_LEGADO_API_KEY=true" in texto


def test_configuracao_certa_nao_avisa(monkeypatch, caplog):
    assert avisos(monkeypatch, caplog, auth_legado_api_key=False, codigo_pepper="p" * 32) == ""


@pytest.mark.parametrize("pepper,trecho", [("", "CODIGO_PEPPER vazio"), ("curtinho-123", "CODIGO_PEPPER curto")])
def test_avisa_do_pepper_sem_escrever_o_valor(monkeypatch, caplog, pepper, trecho):
    texto = avisos(monkeypatch, caplog, auth_legado_api_key=False, codigo_pepper=pepper)
    assert trecho in texto and (not pepper or pepper not in texto)
