"""POST /dispositivos/vincular e o Firestore do vínculo (tudo falso: login, banco e Redis)."""
import json
import logging

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app import limite, redis_client
from app.config import settings
from app.routes import vinculo as rota
from app.vinculo import codigo, repositorio
from tests import falso_auth
from tests.falso_auth import bearer
from tests.falso_firestore import FIRESTORE_FALSO, DbFalso
from tests.test_limite import FakeRedis

CODIGO = "ABCD2345"
INVALIDO = {"detail": "código ou vaso inválido"}


class Montagem:
    def __init__(self):
        self.db = DbFalso()
        self.redis = FakeRedis()
        self.agora = 300.0          # início de uma janela de 300 s

    def provisionar(self, device_id="vaso-01", cod=CODIGO, vinculado=False):
        self.db.store.setdefault("provisionamento", {})[device_id] = {
            "codigo_hash": codigo.hash_codigo(device_id, cod), "vinculado": vinculado}

    def pedir(self, cod=CODIGO, device_id="vaso-01", token="token-ana", cab=None, ip=None):
        cab = bearer(token) if cab is None else cab
        if ip:
            cab = {**cab, "X-Forwarded-For": ip}
        return self.client.post("/dispositivos/vincular", headers=cab,
                                json={"device_id": device_id, "codigo": cod})

    def foto(self):
        return json.dumps(self.db.store, default=str, sort_keys=True)


@pytest.fixture
def m(monkeypatch):
    m = Montagem()
    falso_auth.instalar(monkeypatch)
    monkeypatch.setattr(settings, "codigo_pepper", "p" * 32)
    monkeypatch.setattr(repositorio, "init_firebase", lambda: m.db)
    monkeypatch.setattr(repositorio, "firestore", FIRESTORE_FALSO)
    monkeypatch.setattr(redis_client, "get_redis", lambda: m.redis)
    monkeypatch.setattr(limite, "_agora", lambda: m.agora)
    app = FastAPI()
    app.include_router(rota.router)
    m.client = TestClient(app)
    return m


# ---------------------------------------------------------------- sucesso ----

def test_padroes_de_configuracao():
    assert (settings.vinculo_janela_s, settings.vinculo_max_tentativas, settings.vinculo_max_tentativas_ip) == (300, 5, 20)
    assert settings.proxies_confiaveis == 0 and settings.codigo_pepper == ""


def test_codigo_certo_vincula_cria_o_vaso_e_o_usuario(m):
    m.provisionar()
    r = m.pedir()
    assert r.status_code == 200 and r.json() == {"device_id": "vaso-01", "vinculado": True}
    assert m.db.doc("devices", "vaso-01") == {"ownerUid": "ana"}
    assert m.db.doc("provisionamento", "vaso-01")["vinculado"] is True
    usuario = m.db.doc("users", "ana")
    assert usuario["email"] == "ana@exemplo.com" and usuario["criado_em"]


def test_vincular_preserva_os_dados_que_o_vaso_ja_tinha(m):
    m.provisionar()
    m.db.store["devices"] = {"vaso-01": {"status": "online", "fw": "1.0.0", "leitura_atual": {"ph": 6.4}}}
    assert m.pedir().status_code == 200
    assert m.db.doc("devices", "vaso-01") == {"status": "online", "fw": "1.0.0",
                                              "leitura_atual": {"ph": 6.4}, "ownerUid": "ana"}


def test_usuario_existente_nao_e_sobrescrito_e_pode_ter_varios_vasos(m):
    m.db.store["users"] = {"ana": {"email": "antigo@x.com", "criado_em": "antes"}}
    m.provisionar("vaso-01")
    m.provisionar("vaso-02", "WXYZ6789")
    assert m.pedir().status_code == 200
    assert m.pedir("WXYZ6789", "vaso-02").status_code == 200
    assert m.db.doc("users", "ana") == {"email": "antigo@x.com", "criado_em": "antes"}
    assert [m.db.doc("devices", v)["ownerUid"] for v in ("vaso-01", "vaso-02")] == ["ana", "ana"]


@pytest.mark.parametrize("digitado", ["abcd2345", "ABCD-2345", " abcd 2345 ", "AbCd-23 45"])
def test_codigo_aceita_minusculas_espacos_e_hifen(m, digitado):
    m.provisionar()
    assert m.pedir(digitado).status_code == 200


# ----------------------------------------------------------------- recusas ----

@pytest.mark.parametrize("cenario", ["codigo_errado", "sem_provisionamento", "ja_vinculado",
                                     "vaso_de_outro", "hash_de_outro_vaso"])
def test_todas_as_recusas_sao_o_mesmo_404_e_nada_muda(m, cenario):
    if cenario != "sem_provisionamento":
        m.provisionar()
    if cenario == "ja_vinculado":
        m.provisionar(vinculado=True)
        m.db.store["devices"] = {"vaso-01": {"ownerUid": "bia"}}
    if cenario == "vaso_de_outro":
        m.db.store["devices"] = {"vaso-01": {"ownerUid": "bia"}}
    if cenario == "hash_de_outro_vaso":
        m.db.store["provisionamento"]["vaso-01"]["codigo_hash"] = codigo.hash_codigo("vaso-99", CODIGO)
    antes = m.foto()
    r = m.pedir("ZZZZ9999" if cenario == "codigo_errado" else CODIGO)
    assert r.status_code == 404 and r.json() == INVALIDO
    assert m.foto() == antes


def test_provisionamento_marcado_como_vinculado_recusa_mesmo_com_o_codigo_certo(m):
    m.provisionar(vinculado=True)
    assert m.pedir().status_code == 404 and "devices" not in m.db.store


@pytest.mark.parametrize("cod", [CODIGO, "ERRADO22"])
def test_409_so_quando_o_vaso_ja_e_do_proprio_usuario(m, cod):
    m.provisionar(vinculado=True)
    m.db.store["devices"] = {"vaso-01": {"ownerUid": "ana"}}
    assert m.pedir(cod).status_code == 409
    assert m.pedir(cod, token="token-bia").status_code == 404


def test_comparacao_em_tempo_constante_ate_sem_provisionamento(m, monkeypatch):
    chamadas = []
    original = codigo.hmac.compare_digest

    def espia(a, b):
        chamadas.append((a, b))
        return original(a, b)

    monkeypatch.setattr(codigo.hmac, "compare_digest", espia)
    m.provisionar()
    m.pedir("ERRADO22")
    m.pedir(CODIGO, "vaso-sem-cadastro")
    assert len(chamadas) == 2
    assert chamadas[0][1] == codigo.hash_codigo("vaso-01", CODIGO).encode()
    assert chamadas[1][1] == codigo.HASH_FICTICIO.encode()           # mesmo caminho, hash fictício


# ------------------------------------------------------- limite de tentativas ----

def test_sexta_tentativa_do_usuario_da_429_com_retry_after(m):
    m.provisionar()
    assert [m.pedir("ERRADO22").status_code for _ in range(5)] == [404] * 5
    antes = m.foto()
    r = m.pedir()                                  # agora com o código certo: mesmo assim bloqueado
    assert r.status_code == 429 and r.headers["retry-after"] == "300"
    assert m.foto() == antes
    assert m.pedir(token="token-bia").status_code == 200          # outro usuário não é afetado


def test_a_janela_nova_libera(m):
    m.provisionar()
    for _ in range(6):
        m.pedir("ERRADO22")
    m.agora = 599.0
    r = m.pedir()
    assert r.status_code == 429 and r.headers["retry-after"] == "1"
    m.agora = 600.0
    assert m.pedir().status_code == 200


def test_limite_por_ip_com_usuarios_diferentes(m):
    m.provisionar()
    codigos = [m.pedir("ERRADO22", token=f"token-u{i // 4}").status_code for i in range(20)]   # 4 por usuário
    assert codigos == [404] * 20
    r = m.pedir(token="token-u10")                                     # 21ª do mesmo IP, usuário novo
    assert r.status_code == 429 and "retry-after" in r.headers


def test_ips_diferentes_tem_contadores_diferentes_atras_do_proxy(m, monkeypatch):
    monkeypatch.setattr(settings, "proxies_confiaveis", 1)
    monkeypatch.setattr(settings, "vinculo_max_tentativas_ip", 2)
    m.provisionar()
    for i in range(2):
        assert m.pedir("ERRADO22", token=f"token-u{i}", ip="10.0.0.1").status_code == 404
    assert m.pedir(token="token-u2", ip="10.0.0.1").status_code == 429
    assert m.pedir(token="token-u3", ip="10.0.0.2").status_code == 200


def test_inventar_x_forwarded_for_nao_escapa_do_limite_por_ip(m, monkeypatch):
    monkeypatch.setattr(settings, "proxies_confiaveis", 1)
    monkeypatch.setattr(settings, "vinculo_max_tentativas_ip", 2)
    m.provisionar()
    codigos = [m.pedir("ERRADO22", token=f"token-u{i}", ip=f"1.2.3.{i}, 10.0.0.1").status_code for i in range(3)]
    assert codigos == [404, 404, 429]              # só vale o último, que o proxy acrescentou


def test_contadores_nao_guardam_uid_nem_ip_em_texto_e_expiram(m):
    m.provisionar()
    m.pedir()
    chaves = list(m.redis.contadores)
    assert len(chaves) == 2 and all(k.startswith("vk:") for k in chaves)
    assert not any("ana" in k or "testclient" in k for k in chaves)
    assert all(t == 600 for t in m.redis.expiracoes.values())


@pytest.mark.parametrize("quebra", ["fora_do_ar", "sem_url"])
def test_sem_redis_o_vinculo_e_negado(m, monkeypatch, quebra):
    m.provisionar()
    if quebra == "fora_do_ar":
        m.redis.caido = True
    else:
        monkeypatch.setattr(redis_client, "get_redis", lambda: None)
    antes = m.foto()
    r = m.pedir()
    assert r.status_code == 503 and m.foto() == antes


def test_sem_pepper_o_vinculo_fica_desligado(m, monkeypatch):
    m.provisionar()
    monkeypatch.setattr(settings, "codigo_pepper", "")
    antes = m.foto()
    assert m.pedir().status_code == 503 and m.foto() == antes


# -------------------------------------------------------- login e entrada ----

@pytest.mark.parametrize("cab", [{}, {"Authorization": "Bearer inventado"}, bearer("token-expirado")])
def test_sem_token_valido_da_401_sem_gastar_tentativa(m, cab):
    m.provisionar()
    assert m.pedir(cab=cab).status_code == 401
    assert m.redis.contadores == {}


def test_a_chave_antiga_nao_vincula_nem_no_modo_legado(m, monkeypatch):
    monkeypatch.setattr(settings, "auth_legado_api_key", True)
    monkeypatch.setattr(settings, "api_key", "chave-antiga-do-app")
    m.provisionar()
    assert m.pedir(cab={"X-API-Key": "chave-antiga-do-app"}).status_code == 401


@pytest.mark.parametrize("corpo", [
    {}, {"device_id": "vaso-01"}, {"codigo": CODIGO}, {"device_id": "vaso.01", "codigo": CODIGO},
    {"device_id": "vaso-01", "codigo": ""}, {"device_id": "vaso-01", "codigo": "A" * 33},
])
def test_corpo_invalido_da_422(m, corpo):
    assert m.client.post("/dispositivos/vincular", headers=bearer(), json=corpo).status_code == 422
    assert m.redis.contadores == {}


# ------------------------------------------------------------- transação ----

@pytest.mark.parametrize("mudanca", ["ja_vinculado", "codigo_trocado", "dono_novo", "sem_provisionamento"])
def test_a_transacao_confere_de_novo_antes_de_gravar(m, mudanca):
    m.provisionar()
    lido = m.db.doc("provisionamento", "vaso-01")["codigo_hash"]        # o que a rota conferiu
    if mudanca == "ja_vinculado":
        m.db.store["provisionamento"]["vaso-01"]["vinculado"] = True
    if mudanca == "codigo_trocado":
        m.provisionar(cod="NOVO2345")
    if mudanca == "dono_novo":
        m.db.store["devices"] = {"vaso-01": {"ownerUid": "bia"}}
    if mudanca == "sem_provisionamento":
        del m.db.store["provisionamento"]["vaso-01"]
    antes = m.foto()
    assert repositorio._vincular_sync("vaso-01", "ana", "a@x.com", lido) is False
    assert m.foto() == antes


def test_o_mesmo_codigo_so_vale_uma_vez(m):
    m.provisionar()
    assert m.pedir(token="token-ana").status_code == 200
    assert m.pedir(token="token-bia").status_code == 404
    assert m.db.doc("devices", "vaso-01")["ownerUid"] == "ana"


def test_erro_do_firestore_da_502_sem_detalhes(m, monkeypatch):
    m.provisionar()

    async def quebra(*a):
        raise RuntimeError("segredo-interno")

    monkeypatch.setattr(repositorio, "vincular", quebra)
    r = m.pedir()
    assert r.status_code == 502 and "segredo-interno" not in r.text


# ------------------------------------------------------------ logs e IP ----

def test_codigo_token_e_pepper_nunca_vao_para_o_log(m, monkeypatch, caplog):
    monkeypatch.setattr(settings, "codigo_pepper", "PEPPER-SECRETO-1234567890")
    m.provisionar()
    with caplog.at_level(logging.DEBUG):
        m.pedir("ERRADO22")
        m.pedir(CODIGO)
        m.pedir(CODIGO)
    for segredo in ("ERRADO22", CODIGO, "ABCD-2345", "token-ana", "PEPPER-SECRETO"):
        assert segredo not in caplog.text


def test_o_log_traz_a_marca_do_ip_e_nao_o_ip(m, monkeypatch, caplog):
    import hashlib
    monkeypatch.setattr(settings, "proxies_confiaveis", 1)
    m.provisionar()
    with caplog.at_level(logging.INFO, logger="greensync.vinculo"):
        m.pedir(ip="8.8.8.8, 203.0.113.7")
    marca = hashlib.sha256(b"203.0.113.7").hexdigest()[:16]
    assert f"ip#{marca}" in caplog.text and "2 entrada(s)" in caplog.text
    assert "203.0.113.7" not in caplog.text and "8.8.8.8" not in caplog.text


class Pedido:
    def __init__(self, xff=(), host="172.16.0.1"):
        from starlette.datastructures import Headers
        self.headers = Headers(raw=[(b"x-forwarded-for", v.encode()) for v in xff])
        self.client = type("C", (), {"host": host})() if host else None


@pytest.mark.parametrize("proxies,xff,esperado", [
    (0, ["1.1.1.1, 2.2.2.2"], "172.16.0.1"),                  # local: o cabeçalho é ignorado
    (1, ["2.2.2.2"], "2.2.2.2"),
    (1, ["9.9.9.9, 2.2.2.2"], "2.2.2.2"),                     # o primeiro pode ser inventado
    (2, ["9.9.9.9, 2.2.2.2, 10.0.0.1"], "2.2.2.2"),
    (1, ["9.9.9.9", "2.2.2.2"], "2.2.2.2"),                   # cabeçalho repetido
    (1, [], "172.16.0.1"),
    (3, ["2.2.2.2"], "172.16.0.1"),                           # menos entradas que proxies
    (1, [" , "], "172.16.0.1"),
])
def test_ip_do_cliente(monkeypatch, proxies, xff, esperado):
    monkeypatch.setattr(settings, "proxies_confiaveis", proxies)
    assert rota.ip_do_cliente(Pedido(xff)) == esperado


def test_ip_sem_cliente_nao_quebra():
    assert rota.ip_do_cliente(Pedido(host=None)) == "desconhecido"


def test_a_rota_esta_registrada_no_app():
    from app import main
    assert "/dispositivos/vincular" in {r.path for r in main.app.routes}
