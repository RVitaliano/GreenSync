// Bluetooth falso para os testes: cada passo pode ser segurado, falhar ou responder.

import 'dart:async';
import 'dart:convert';

import 'package:greensync_app/ble_transporte.dart';

class TransporteFalso implements TransporteBle {
  PermissaoBle permissao = const PermissaoBle(bluetooth: true, localizacao: true);
  Object? erroDaPermissao;
  AdaptadorBle adaptador = AdaptadorBle.ligado;
  Object? erroDaBusca;
  Object? erroAoLigar;
  Object? erroDasConfiguracoes;

  /// O que a busca encontra; null = nada até o prazo.
  AparelhoFalso? aparelho = AparelhoFalso();

  /// Se preenchido, a busca só termina quando completar (ou no prazo / cancelamento).
  Completer<void>? segurarBusca;

  @override
  bool podeLigarBluetooth = true;

  int buscas = 0;
  int ligacoes = 0;
  int configuracoes = 0;
  bool buscaCancelada = false;
  String? nomeProcurado;
  Duration? limiteDaBusca;

  @override
  Future<PermissaoBle> pedirPermissoes() async {
    if (erroDaPermissao != null) throw erroDaPermissao!;
    return permissao;
  }

  @override
  Future<AdaptadorBle> estadoDoAdaptador() async => adaptador;

  @override
  Future<void> ligarBluetooth() async {
    ligacoes++;
    if (erroAoLigar != null) throw erroAoLigar!;
    adaptador = AdaptadorBle.ligado;
  }

  @override
  Future<void> abrirConfiguracoes() async {
    configuracoes++;
    if (erroDasConfiguracoes != null) throw erroDasConfiguracoes!;
  }

  @override
  Future<AparelhoBle?> procurar(String nome,
      {required Duration limite, required Future<void> cancelar}) async {
    buscas++;
    nomeProcurado = nome;
    limiteDaBusca = limite;
    if (erroDaBusca != null) throw erroDaBusca!;

    final fim = Completer<AparelhoBle?>();
    final prazo = Timer(limite, () {
      if (!fim.isCompleted) fim.complete(null);
    });
    unawaited(cancelar.then((_) {
      buscaCancelada = true;
      if (!fim.isCompleted) fim.complete(null);
    }));
    if (aparelho != null) {
      unawaited((segurarBusca?.future ?? Future<void>.value()).then((_) {
        if (!fim.isCompleted) fim.complete(aparelho);
      }));
    }
    try {
      return await fim.future;
    } finally {
      prazo.cancel();
    }
  }
}

class AparelhoFalso implements AparelhoBle {
  @override
  String nome = 'GreenSync_BLE';

  final CanalFalso canal = CanalFalso();
  bool semServico = false;
  Object? erroAoConectar;
  Object? erroNoServico;
  Completer<void>? segurarConexao;

  final StreamController<void> _quedas = StreamController<void>.broadcast(sync: true);
  int conexoes = 0;
  int desconexoes = 0;
  bool desconectouNaHora = false;
  bool escutavaQuedasAoDesconectar = false;

  void cair() => _quedas.add(null);

  @override
  Future<void> conectar() async {
    conexoes++;
    await segurarConexao?.future;
    if (erroAoConectar != null) throw erroAoConectar!;
  }

  @override
  Stream<void> get quedas => _quedas.stream;

  @override
  Future<CanalBle?> abrirCanal(String servicoUuid, String caracteristicaUuid) async {
    if (erroNoServico != null) throw erroNoServico!;
    return semServico ? null : canal;
  }

  @override
  Future<void> desconectar({bool imediato = false}) async {
    desconexoes++;
    if (imediato) desconectouNaHora = true;
    if (_quedas.hasListener) escutavaQuedasAoDesconectar = true;
  }
}

class CanalFalso implements CanalBle {
  @override
  bool notifica = true;

  Object? erroAoAtivar;
  Object? erroAoEscrever;
  Completer<void>? segurarEscrita;

  /// Chamado dentro da escrita, antes de ela terminar.
  void Function()? duranteAEscrita;

  final StreamController<List<int>> _respostas = StreamController<List<int>>.broadcast(sync: true);
  final List<String> escritas = [];
  bool notificacoesAtivas = false;
  bool assinadoAntesDeAtivar = false;

  void responder(String texto) => _respostas.add(utf8.encode(texto));
  void responderBytes(List<int> bytes) => _respostas.add(bytes);
  bool get temOuvinte => _respostas.hasListener;

  @override
  Stream<List<int>> get respostas => _respostas.stream;

  @override
  Future<void> ativarNotificacoes() async {
    assinadoAntesDeAtivar = _respostas.hasListener;
    if (erroAoAtivar != null) throw erroAoAtivar!;
    notificacoesAtivas = true;
  }

  @override
  Future<void> escrever(List<int> dados) async {
    escritas.add(utf8.decode(dados));
    duranteAEscrita?.call();
    await segurarEscrita?.future;
    if (erroAoEscrever != null) throw erroAoEscrever!;
  }
}
