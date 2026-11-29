import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:greensync_app/api.dart';
import 'package:greensync_app/mensagens.dart';
import 'package:greensync_app/sessao.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response json(int status, Object corpo, {Map<String, String> cabecalhos = const {}}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(corpo)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8', ...cabecalhos},
    );

/// Registra o que foi enviado e como o token foi pedido.
class Cena {
  final List<http.Request> pedidos = [];
  final List<bool> tokensPedidos = []; // cada item = foi forçada a renovação?
  int sessoesPerdidas = 0;

  /// Respostas devolvidas na ordem; a última se repete.
  List<http.Response> respostas = [json(200, {'resultado': 'agendada'})];

  String? token = 'velho';
  String? tokenRenovado = 'novo';
  Object? erroAoRenovar;
  String url = 'http://backend:8000';

  ApiGreenSync get api => ApiGreenSync(
        client: MockClient((req) async {
          pedidos.add(req);
          return respostas[pedidos.length <= respostas.length ? pedidos.length - 1 : respostas.length - 1];
        }),
        baseUrl: url,
        obterToken: ({bool forcar = false}) async {
          tokensPedidos.add(forcar);
          if (forcar && erroAoRenovar != null) throw erroAoRenovar!;
          return forcar ? tokenRenovado : token;
        },
        aoPerderSessao: () async => sessoesPerdidas++,
      );
}

void main() {
  group('token', () {
    test('manda Bearer e não manda mais X-API-Key', () async {
      final c = Cena();
      await c.api.regar('vaso-01');
      expect(c.pedidos.single.headers['Authorization'], 'Bearer velho');
      expect(c.pedidos.single.headers.keys.map((k) => k.toLowerCase()), isNot(contains('x-api-key')));
      expect(c.tokensPedidos, [false]);
    });

    test('sem login nada é enviado ao backend', () async {
      for (final token in [null, '']) {
        final c = Cena()..token = token;
        for (final r in [await c.api.regar('vaso-01'), await c.api.vincular('vaso-01', 'ABCD2345')]) {
          expect(r.sucesso, isFalse);
          expect(r.mensagem, msgFacaLogin);
        }
        expect(c.pedidos, isEmpty);
        expect(c.sessoesPerdidas, 0);
      }
    });

    test('401: renova o token uma vez, repete e segue', () async {
      final c = Cena()..respostas = [json(401, {}), json(200, {'resultado': 'agendada'})];
      final r = await c.api.regar('vaso-01');
      expect(r.sucesso, isTrue);
      expect(r.sessaoExpirada, isFalse);
      expect(c.pedidos.map((p) => p.headers['Authorization']), ['Bearer velho', 'Bearer novo']);
      expect(c.tokensPedidos, [false, true]);
      expect(c.sessoesPerdidas, 0);
    });

    test('401 que persiste: só duas tentativas e volta ao login', () async {
      final c = Cena()..respostas = [json(401, {})];
      final r = await c.api.regar('vaso-01');
      expect(r.sessaoExpirada, isTrue);
      expect(r.sucesso, isFalse);
      expect(c.pedidos.length, 2);
      expect(c.sessoesPerdidas, 1);
    });

    test('401 e não há mais token: volta ao login sem repetir', () async {
      final c = Cena()
        ..respostas = [json(401, {})]
        ..tokenRenovado = null;
      final r = await c.api.regar('vaso-01');
      expect(r.sessaoExpirada, isTrue);
      expect(c.pedidos.length, 1);
      expect(c.sessoesPerdidas, 1);
    });

    test('Firebase diz que a sessão acabou: volta ao login', () async {
      final c = Cena()
        ..respostas = [json(401, {})]
        ..erroAoRenovar = const SessaoInvalida();
      final r = await c.api.regar('vaso-01');
      expect(r.sessaoExpirada, isTrue);
      expect(c.sessoesPerdidas, 1);
    });

    test('sem rede na renovação não desloga', () async {
      final c = Cena()
        ..respostas = [json(401, {})]
        ..erroAoRenovar = Exception('sem rede');
      final r = await c.api.regar('vaso-01');
      expect(r.mensagem, msgSemServidor);
      expect(r.sessaoExpirada, isFalse);
      expect(c.sessoesPerdidas, 0);
    });

    test('503 é temporário: não repete nem desloga', () async {
      final c = Cena()..respostas = [json(503, {})];
      final r = await c.api.regar('vaso-01');
      expect(r.mensagem, msgSemServidor);
      expect(c.pedidos.length, 1);
      expect(c.sessoesPerdidas, 0);
    });
  });

  group('regar: erros de dono', () {
    test('403, 404 e 429 com tempo de espera', () async {
      Future<String> frase(http.Response resposta) async =>
          (await (Cena()..respostas = [resposta]).api.regar('vaso-01')).mensagem;

      expect(await frase(json(403, {})), 'Este vaso não é seu');
      expect(await frase(json(404, {})), 'Vaso não encontrado');
      expect(await frase(json(429, {}, cabecalhos: {'retry-after': '120'})),
          'Muitas tentativas. Tente de novo em 2 minutos.');
    });
  });

  group('vincular', () {
    test('URL, método e corpo', () async {
      final c = Cena()..respostas = [json(200, {'device_id': 'vaso-01', 'vinculado': true})];
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      final p = c.pedidos.single;
      expect(p.method, 'POST');
      expect(p.url.toString(), 'http://backend:8000/dispositivos/vincular');
      expect(p.headers['Authorization'], 'Bearer velho');
      expect(jsonDecode(p.body), {'device_id': 'vaso-01', 'codigo': 'ABCD2345'});
      expect(r.sucesso, isTrue);
      expect(r.mensagem, msgVasoAdicionado);
    });

    test('409 (já é seu) é tratado como sucesso', () async {
      final c = Cena()..respostas = [json(409, {})];
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      expect(r.sucesso, isTrue);
      expect(r.mensagem, msgVasoJaSeu);
    });

    final casos = {
      404: msgCodigoInvalido,
      422: msgDadosVinculo,
      502: msgVinculoIndisponivel,
      503: msgVinculoIndisponivel,
      500: msgVinculoIndisponivel,
    };
    casos.forEach((status, frase) {
      test('HTTP $status', () async {
        final c = Cena()..respostas = [json(status, {'detail': 'x'})];
        final r = await c.api.vincular('vaso-01', 'ABCD2345');
        expect(r.sucesso, isFalse);
        expect(r.mensagem, frase);
      });
    });

    test('429 mostra o tempo de espera', () async {
      final c = Cena()..respostas = [json(429, {}, cabecalhos: {'retry-after': '300'})];
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      expect(r.mensagem, 'Muitas tentativas. Tente de novo em 5 minutos.');
    });

    test('429 sem Retry-After', () async {
      final c = Cena()..respostas = [json(429, {})];
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      expect(r.mensagem, 'Muitas tentativas. Aguarde alguns minutos e tente de novo.');
    });

    test('200 sem "vinculado" não vira sucesso', () async {
      final c = Cena()..respostas = [json(200, {'outra': 'coisa'})];
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      expect(r.sucesso, isFalse);
    });

    test('sem API_URL não pede token nem chama', () async {
      final c = Cena()..url = '';
      final r = await c.api.vincular('vaso-01', 'ABCD2345');
      expect(r.mensagem, msgBackendNaoConfigurado);
      expect(c.pedidos, isEmpty);
      expect(c.tokensPedidos, isEmpty);
    });
  });
}
