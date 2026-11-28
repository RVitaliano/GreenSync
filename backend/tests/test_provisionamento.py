"""Código de vínculo e o script scripts/criar_provisionamento.py (Firestore falso)."""
import json
import logging
import re

import pytest

from app.config import settings
from app.vinculo import codigo, repositorio
from scripts import criar_provisionamento as script
from tests.falso_firestore import FIRESTORE_FALSO, DbFalso


@pytest.fixture
def db(monkeypatch):
    db = DbFalso()
    monkeypatch.setattr(settings, "codigo_pepper", "p" * 32)
    monkeypatch.setattr(repositorio, "init_firebase", lambda: db)
    monkeypatch.setattr(repositorio, "firestore", FIRESTORE_FALSO)
    return db


# ----------------------------------------------------------------- código ----

def test_codigo_gerado_e_legivel_e_aleatorio():
    codigos = [codigo.gerar_codigo() for _ in range(500)]
    assert all(len(c) == 8 and set(c) <= set(codigo.ALFABETO) for c in codigos)
    assert not set(codigo.ALFABETO) & set("0O1IL")
    assert len(set(codigos)) == 500


def test_formatar_e_normalizar():
    assert codigo.formatar_codigo("ABCD2345") == "ABCD-2345"
    assert codigo.normalizar_codigo(" ab cd-23\t45 ") == "ABCD2345"
    assert codigo.normalizar_codigo(None) == ""


def test_hash_depende_do_pepper_e_do_vaso(monkeypatch):
    monkeypatch.setattr(settings, "codigo_pepper", "um-pepper-qualquer-1")
    h = codigo.hash_codigo("vaso-01", "ABCD2345")
    assert re.fullmatch(r"[0-9a-f]{64}", h) and "ABCD2345" not in h
    assert codigo.hash_codigo("vaso-01", "abcd-2345") == h
    assert codigo.hash_codigo("vaso-02", "ABCD2345") != h
    monkeypatch.setattr(settings, "codigo_pepper", "outro-pepper-qualquer")
    assert codigo.hash_codigo("vaso-01", "ABCD2345") != h


def test_sem_pepper_nao_ha_hash(monkeypatch):
    monkeypatch.setattr(settings, "codigo_pepper", "")
    with pytest.raises(codigo.PepperAusente):
        codigo.hash_codigo("vaso-01", "ABCD2345")


@pytest.mark.parametrize("guardado", [None, "", 5, ["x"], codigo.HASH_FICTICIO])
def test_hash_ausente_ou_torto_nunca_confere(db, guardado):
    assert codigo.codigo_confere("vaso-01", "ABCD2345", guardado) is False


# ----------------------------------------------------------------- script ----

def rodar(capsys, *args):
    status = script.main(list(args))
    saida = capsys.readouterr()
    return status, saida.out, saida.err


def codigo_impresso(saida):
    return re.search(r"Código do vaso \S+: ([A-Z2-9]{4}-[A-Z2-9]{4})", saida).group(1)


def test_cadastra_imprime_uma_vez_e_guarda_so_o_hash(db, capsys, caplog):
    with caplog.at_level(logging.DEBUG):
        status, saida, _ = rodar(capsys, "vaso-01")
    assert status == 0
    c = codigo_impresso(saida)
    puro = c.replace("-", "")
    assert saida.count(c) == 1 and puro not in saida.replace(c, "")
    prov = db.doc("provisionamento", "vaso-01")
    assert prov["vinculado"] is False and codigo.codigo_confere("vaso-01", c, prov["codigo_hash"])
    gravado = json.dumps(db.store, default=str)
    assert puro not in gravado and c not in gravado
    assert puro not in caplog.text and c not in caplog.text
    assert "devices" not in db.store                         # não cria o vaso


def test_rodar_de_novo_num_vaso_sem_dono_troca_o_codigo(db, capsys):
    primeiro = codigo_impresso(rodar(capsys, "vaso-01")[1])
    segundo = codigo_impresso(rodar(capsys, "vaso-01")[1])
    h = db.doc("provisionamento", "vaso-01")["codigo_hash"]
    assert codigo.codigo_confere("vaso-01", segundo, h) and not codigo.codigo_confere("vaso-01", primeiro, h)


@pytest.mark.parametrize("estado", ["com_dono", "so_marcado", "dono_sem_provisionamento"])
def test_recusa_vaso_ja_vinculado_sem_alterar_nada(db, capsys, estado):
    if estado != "dono_sem_provisionamento":
        db.store["provisionamento"] = {"vaso-01": {"codigo_hash": "x" * 64, "vinculado": True}}
    if estado != "so_marcado":
        db.store["devices"] = {"vaso-01": {"ownerUid": "ana"}}
    antes = json.dumps(db.store, sort_keys=True)
    status, saida, erro = rodar(capsys, "vaso-01")
    assert status == 1 and "--redefinir" in erro and "Código do vaso" not in saida
    assert json.dumps(db.store, sort_keys=True) == antes


def test_redefinir_desvincula_e_gera_codigo_novo(db, capsys):
    db.store["provisionamento"] = {"vaso-01": {"codigo_hash": "x" * 64, "vinculado": True}}
    db.store["devices"] = {"vaso-01": {"ownerUid": "ana", "status": "online", "fw": "1.0.0"}}
    status, saida, _ = rodar(capsys, "vaso-01", "--redefinir")
    assert status == 0 and "desvinculado" in saida
    assert db.doc("devices", "vaso-01") == {"ownerUid": "", "status": "online", "fw": "1.0.0"}
    prov = db.doc("provisionamento", "vaso-01")
    assert prov["vinculado"] is False
    assert codigo.codigo_confere("vaso-01", codigo_impresso(saida), prov["codigo_hash"])


def test_redefinir_num_vaso_livre_so_gera_o_codigo(db, capsys):
    status, saida, _ = rodar(capsys, "vaso-01", "--redefinir")
    assert status == 0 and "desvinculado" not in saida and "devices" not in db.store


@pytest.mark.parametrize("device_id", ["vaso.01", "a/b", "", "a" * 65])
def test_device_id_invalido(db, capsys, device_id):
    status, _, erro = rodar(capsys, device_id)
    assert status == 2 and "device_id" in erro and db.store == {}


def test_sem_pepper_nao_grava(db, capsys, monkeypatch):
    monkeypatch.setattr(settings, "codigo_pepper", "")
    status, _, erro = rodar(capsys, "vaso-01")
    assert status == 2 and "CODIGO_PEPPER" in erro and db.store == {}


def test_erro_ao_gravar_nao_imprime_codigo(db, capsys, monkeypatch):
    def quebra(*a, **kw):
        raise RuntimeError("segredo-interno")

    monkeypatch.setattr(repositorio, "criar_provisionamento_sync", quebra)
    status, saida, erro = rodar(capsys, "vaso-01")
    assert status == 1 and saida == "" and "RuntimeError" in erro and "segredo-interno" not in erro


def test_do_script_ao_vinculo(db, capsys, monkeypatch):
    """O código impresso pelo script é aceito pela transação do vínculo."""
    c = codigo_impresso(rodar(capsys, "vaso-01")[1])
    h = codigo.hash_codigo("vaso-01", c)
    assert repositorio._vincular_sync("vaso-01", "ana", "a@x.com", h) is True
    assert db.doc("devices", "vaso-01")["ownerUid"] == "ana"
    assert rodar(capsys, "vaso-01")[0] == 1                  # agora está vinculado
