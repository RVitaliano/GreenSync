import 'package:flutter_test/flutter_test.dart';
import 'package:greensync_app/mensagens.dart';

void main() {
  test('erros comuns do Firebase em português', () {
    expect(mensagemErroAuth('email-already-in-use'), contains('já tem uma conta'));
    expect(mensagemErroAuth('weak-password'), contains('Senha fraca'));
    expect(mensagemErroAuth('wrong-password'), 'E-mail ou senha incorretos.');
    expect(mensagemErroAuth('invalid-credential'), 'E-mail ou senha incorretos.');
    expect(mensagemErroAuth('user-not-found'), contains('Não encontrei uma conta'));
    expect(mensagemErroAuth('network-request-failed'), contains('Sem conexão'));
    expect(mensagemErroAuth('codigo-novo'), 'Não consegui entrar agora. Tente de novo.');
  });

  test('validação de e-mail e senha', () {
    expect(validarEmail(' a@b.com '), isNull);
    expect(validarEmail(''), isNotNull);
    expect(validarEmail('sem-arroba'), isNotNull);
    expect(validarEmail('a@semponto'), isNotNull);
    expect(validarSenha('', cadastro: false), isNotNull);
    expect(validarSenha('123', cadastro: false), isNull); // no login, quem confere é o Firebase
    expect(validarSenha('123', cadastro: true), isNotNull);
    expect(validarSenha('123456', cadastro: true), isNull);
  });

  test('código do vaso aceita minúsculas, espaços e hífen', () {
    for (final digitado in ['abcd2345', 'ABCD-2345', ' abcd 2345 ', 'AbCd-23 45']) {
      expect(normalizarCodigoVinculo(digitado), 'ABCD2345');
      expect(validarCodigoVinculo(digitado), isNull);
    }
    expect(validarCodigoVinculo(' - '), isNotNull);
    expect(validarCodigoVinculo('A' * 33), isNotNull);
  });

  test('id do vaso segue a regra do backend', () {
    expect(validarIdVaso(' vaso-01 '), isNull);
    expect(validarIdVaso('Vaso_2'), isNull);
    for (final ruim in ['', 'vaso 01', 'vaso.01', 'a/b', 'a' * 65]) {
      expect(validarIdVaso(ruim), isNotNull, reason: ruim);
    }
  });

  test('tempo de espera', () {
    expect(descreverEspera(1), '1 segundo');
    expect(descreverEspera(45), '45 segundos');
    expect(descreverEspera(60), '1 minuto');
    expect(descreverEspera(61), '2 minutos');
    expect(descreverEspera(300), '5 minutos');
    expect(mensagemMuitasTentativas(null), contains('Aguarde alguns minutos'));
    expect(mensagemMuitasTentativas(0), contains('Aguarde alguns minutos'));
  });
}
