"""Cadastra o código de vínculo de um vaso.

    python -m scripts.criar_provisionamento <device_id> [--redefinir]

Gera um código aleatório, grava SÓ o hash em provisionamento/{device_id} e imprime o código UMA
vez no terminal (ele não pode ser recuperado depois: se perder, rode de novo). Usa o mesmo
CODIGO_PEPPER do servidor e a chave de serviço do Firebase. Nunca escreve o código em log.

--redefinir: desvincula um vaso que já tem dono (venda, troca ou engano) e gera um código novo.
"""
import argparse
import re
import sys

from app.config import settings
from app.seguranca import DEVICE_ID_PADRAO
from app.vinculo import codigo, repositorio


def _erro(mensagem: str, status: int) -> int:
    print(mensagem, file=sys.stderr)
    return status


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m scripts.criar_provisionamento",
                                     description="Cadastra o código de vínculo de um vaso.")
    parser.add_argument("device_id", help="id do vaso (o mesmo dos tópicos MQTT), ex.: vaso-01")
    parser.add_argument("--redefinir", action="store_true",
                        help="desvincula um vaso que já tem dono e gera um código novo")
    args = parser.parse_args(argv)

    if not re.fullmatch(DEVICE_ID_PADRAO, args.device_id):
        return _erro("device_id inválido (letras, números, '-' e '_', até 64 caracteres).", 2)
    if not settings.codigo_pepper:
        return _erro("CODIGO_PEPPER está vazio. Defina o mesmo valor usado pelo servidor.", 2)

    novo = codigo.gerar_codigo()
    try:
        desvinculou = repositorio.criar_provisionamento_sync(
            args.device_id, codigo.hash_codigo(args.device_id, novo), redefinir=args.redefinir)
    except repositorio.VasoJaVinculado:
        return _erro(f"O vaso {args.device_id} já está vinculado a um usuário. Nada foi alterado.\n"
                     "Para desvinculá-lo e gerar um código novo, rode de novo com --redefinir.", 1)
    except Exception as e:
        return _erro(f"Não consegui gravar no Firestore ({type(e).__name__}). Nada foi impresso; "
                     "confira a chave de serviço e a conexão.", 1)

    if desvinculou:
        print(f"O vaso {args.device_id} foi desvinculado do dono anterior.")
    print(f"Código do vaso {args.device_id}: {codigo.formatar_codigo(novo)}")
    print("Anote agora: ele não será mostrado de novo.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
