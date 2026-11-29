// Cliente do backend do GreenSync. É o ÚNICO ponto do app que chama o backend: manda o ID token
// do Firebase em `Authorization: Bearer`. O app não usa chave compartilhada nem de administrador.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart' as config;
import 'mensagens.dart';
import 'sessao.dart';

typedef ObterToken = Future<String?> Function({bool forcar});
typedef AoPerderSessao = Future<void> Function();

/// Resultado de uma chamada ao backend, já com a mensagem pronta para o usuário.
class RespostaApi {
  /// "agendada", "recusada", "falhou" (rega); "vinculado", "ja_vinculado" (vínculo);
  /// ou "erro" (sem login, falha de rede ou HTTP).
  final String resultado;
  final String? motivo;
  final String? id;
  final String mensagem;

  /// Código HTTP da resposta de erro, quando houve.
  final int? status;

  const RespostaApi({
    required this.resultado,
    required this.mensagem,
    this.motivo,
    this.id,
    this.status,
  });

  /// O backend aceitou o pedido (no vínculo, "o vaso já é seu" também é sucesso).
  bool get sucesso =>
      resultado == 'agendada' || resultado == 'vinculado' || resultado == 'ja_vinculado';

  /// 401 mesmo depois de renovar o token: o app volta ao login, e a tela atual não mostra [mensagem].
  bool get sessaoExpirada => status == 401;

  factory RespostaApi.erro(String mensagem, {int? status}) =>
      RespostaApi(resultado: 'erro', mensagem: mensagem, status: status);
}

class ApiGreenSync {
  final http.Client _client;
  final ObterToken _obterToken;
  final AoPerderSessao _aoPerderSessao;
  final String baseUrl;
  final Duration timeout;

  /// Sem argumentos usa `API_URL` do --dart-define e o login do Firebase. Nos testes, passe um
  /// `http.Client` falso (MockClient), [obterToken] e [aoPerderSessao].
  ApiGreenSync({
    http.Client? client,
    String? baseUrl,
    ObterToken? obterToken,
    AoPerderSessao? aoPerderSessao,
    this.timeout = const Duration(seconds: 15),
  })  : _client = client ?? http.Client(),
        _obterToken = obterToken ?? tokenDoFirebase,
        _aoPerderSessao = aoPerderSessao ?? encerrarSessaoExpirada,
        baseUrl = _semBarraFinal(baseUrl ?? config.apiUrl);

  static String _semBarraFinal(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  bool get configurado => baseUrl.isNotEmpty;

  /// POST /dispositivos/{id}/regar com {"duracao_s": N}.
  Future<RespostaApi> regar(String deviceId, {int duracaoS = 5}) async {
    final (resposta, erro) = await _post(
      '/dispositivos/${Uri.encodeComponent(deviceId)}/regar',
      {'duracao_s': duracaoS},
    );
    if (resposta == null) return erro!;
    if (resposta.statusCode != 200) {
      return RespostaApi.erro(_erroDaRega(resposta), status: resposta.statusCode);
    }

    final dados = _corpo(resposta);
    final resultado = dados?['resultado'];
    if (dados == null || resultado is! String) return RespostaApi.erro(msgSemServidor);
    final motivo = _texto(dados['motivo']);
    return RespostaApi(
      resultado: resultado,
      motivo: motivo,
      id: _texto(dados['id']),
      mensagem: switch (resultado) {
        'agendada' => mensagemRegaAgendada(duracaoS),
        'recusada' => mensagemRecusaRega(motivo),
        'falhou' => mensagemFalhaRega(motivo),
        _ => msgSemServidor,
      },
    );
  }

  /// POST /dispositivos/vincular com {"device_id", "codigo"}.
  Future<RespostaApi> vincular(String deviceId, String codigo) async {
    final (resposta, erro) = await _post(
      '/dispositivos/vincular',
      {'device_id': deviceId, 'codigo': codigo},
    );
    if (resposta == null) return erro!;

    final status = resposta.statusCode;
    if (status == 200 && _corpo(resposta)?['vinculado'] == true) {
      return const RespostaApi(resultado: 'vinculado', mensagem: msgVasoAdicionado, status: 200);
    }
    if (status == 409) {
      return const RespostaApi(resultado: 'ja_vinculado', mensagem: msgVasoJaSeu, status: 409);
    }
    final mensagem = switch (status) {
      404 => msgCodigoInvalido,
      422 => msgDadosVinculo,
      429 => mensagemMuitasTentativas(_retryAfter(resposta)),
      _ => msgVinculoIndisponivel, // 502, 503 e o que não era esperado
    };
    return RespostaApi.erro(mensagem, status: status);
  }

  /// Envia com o token. Devolve (resposta, null) ou (null, erro pronto para mostrar).
  Future<(http.Response?, RespostaApi?)> _post(String caminho, Map<String, Object> corpo) async {
    if (!configurado) return (null, RespostaApi.erro(msgBackendNaoConfigurado));
    final uri = Uri.parse('$baseUrl$caminho');
    try {
      var token = await _obterToken(forcar: false).timeout(timeout);
      // Sem login, nada é enviado ao backend.
      if (token == null || token.isEmpty) return (null, RespostaApi.erro(msgFacaLogin));

      var resposta = await _enviar(uri, token, corpo);
      if (resposta.statusCode != 401) return (resposta, null);

      // 401: renova o token UMA vez e repete (um 401 significa que nada foi executado).
      token = await _obterToken(forcar: true).timeout(timeout);
      if (token != null && token.isNotEmpty) {
        resposta = await _enviar(uri, token, corpo);
        if (resposta.statusCode != 401) return (resposta, null);
      }
      return await _sessaoPerdida();
    } on SessaoInvalida {
      return await _sessaoPerdida();
    } catch (_) {
      // Sem rede, tempo esgotado, DNS, conexão recusada etc.
      return (null, RespostaApi.erro(msgSemServidor));
    }
  }

  Future<http.Response> _enviar(Uri uri, String token, Map<String, Object> corpo) {
    return _client
        .post(
          uri,
          headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
          body: jsonEncode(corpo),
        )
        .timeout(timeout);
  }

  Future<(http.Response?, RespostaApi?)> _sessaoPerdida() async {
    try {
      await _aoPerderSessao();
    } catch (_) {
      // Mesmo sem conseguir sair, a resposta continua sendo "sessão expirada".
    }
    return (null, RespostaApi.erro(mensagemErroHttp(401), status: 401));
  }

  String _erroDaRega(http.Response resposta) {
    final espera = _retryAfter(resposta);
    return switch (resposta.statusCode) {
      403 => msgVasoNaoEhSeu,
      404 => msgVasoInexistente,
      429 when espera != null => mensagemMuitasTentativas(espera),
      _ => mensagemErroHttp(resposta.statusCode),
    };
  }

  static int? _retryAfter(http.Response resposta) =>
      int.tryParse(resposta.headers['retry-after'] ?? '');

  static Map<String, dynamic>? _corpo(http.Response resposta) {
    try {
      final dados = jsonDecode(utf8.decode(resposta.bodyBytes));
      return dados is Map<String, dynamic> ? dados : null;
    } catch (_) {
      return null;
    }
  }

  static String? _texto(Object? valor) => valor is String ? valor : null;
}
