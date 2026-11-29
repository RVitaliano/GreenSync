import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'ble_estado.dart';
import 'ble_transporte.dart';
import 'mensagens.dart';

/// Mensagem imediata para o usuário (a tela mostra num SnackBar).
class AvisoBle {
  final String texto;
  final bool sucesso;
  const AvisoBle(this.texto, {required this.sucesso});
}

/// Executa o fluxo do Wi-Fi por BLE e guarda o estado de cada aparelho. Só uma operação por vez
/// (a busca do Bluetooth é uma só para o celular todo).
class BleControlador extends ChangeNotifier {
  BleControlador(
    this.transporte, {
    this.tempoDeBusca = const Duration(seconds: 15),
    this.tempoDeResposta = const Duration(seconds: 45),
    this.carencia = const Duration(milliseconds: 500),
    this.pausaSemConfirmacao = const Duration(seconds: 2),
  });

  final TransporteBle transporte;
  final Duration tempoDeBusca;
  final Duration tempoDeResposta;

  /// Quanto esperar, quando algo falha, pela resposta final ou pelo aviso de queda: os dois chegam
  /// por caminhos separados e podem vir fora de ordem.
  final Duration carencia;
  final Duration pausaSemConfirmacao;

  final Map<String, EstadoBle> _estados = {};
  final StreamController<AvisoBle> _avisos = StreamController<AvisoBle>.broadcast();
  final Completer<void> _cancelamento = Completer<void>();
  AparelhoBle? _aparelhoAtual;
  bool _ocupado = false;
  bool _descartado = false;

  EstadoBle estadoDe(String id) => _estados[id] ?? const EstadoBle();

  /// true do toque em enviar até a conexão ser encerrada.
  bool get ocupado => _ocupado;

  bool get podeLigarBluetooth => transporte.podeLigarBluetooth;

  Stream<AvisoBle> get avisos => _avisos.stream;

  void _mudar(String id, EstadoBle estado) {
    if (_descartado) return;
    _estados[id] = estado;
    notifyListeners();
  }

  void _avisar(String texto, {required bool sucesso}) {
    if (!_descartado) _avisos.add(AvisoBle(texto, sucesso: sucesso));
  }

  /// Só avança (uma resposta pode chegar antes de a escrita terminar) e para depois do resultado.
  void _avancar(String id, EtapaBle etapa) {
    final e = estadoDe(id);
    if (e.resultado != null || etapa.index <= e.etapa.index) return;
    _mudar(id, e.copiar(etapa: etapa));
  }

  /// O primeiro resultado vale.
  void _terminar(String id, ResultadoBle resultado, {String? motivo, bool semLocalizacao = false}) {
    final e = estadoDe(id);
    if (e.resultado != null) return;
    _mudar(id, e.copiar(resultado: resultado, motivo: motivo, semLocalizacao: semLocalizacao));
    if (resultado == ResultadoBle.conexaoPerdida) _avisar(msgConexaoPerdida, sucesso: false);
  }

  void _receber(String id, List<int> bytes, Completer<void> respostaFinal) {
    final texto = utf8.decode(bytes, allowMalformed: true);
    if (!respostaDoProtocolo(texto)) {
      final e = estadoDe(id);
      final lista = [...e.respostasInesperadas, textoCru(bytes)];
      // Guarda só as últimas, para um firmware tagarela não encher a tela.
      _mudar(id, e.copiar(respostasInesperadas: lista.length > 5 ? lista.sublist(lista.length - 5) : lista));
    }

    final n = interpretarNotificacaoWifi(texto);
    if (n == null) return; // desconhecido: continua esperando
    if (!n.terminal) {
      _avancar(id, EtapaBle.aguardando);
      _mudar(id, estadoDe(id).copiar(vasoConectandoAoWifi: true));
      return;
    }
    _avancar(id, EtapaBle.aguardando);
    _terminar(id, n.sucesso ? ResultadoBle.sucesso : ResultadoBle.falhaDoVaso,
        motivo: n.sucesso ? null : n.status);
    if (!respostaFinal.isCompleted) respostaFinal.complete();
  }

  /// Espera [futuro] por no máximo [carencia] (o temporizador é cancelado se ele completar antes).
  Future<void> _darUmTempo(Future<void> futuro) => futuro.timeout(carencia, onTimeout: () {});

  /// Procura o aparelho, conecta, envia "ssid,senha" e espera a resposta. Quem chama já conferiu
  /// as credenciais com `validarCredenciaisWifi`.
  Future<void> enviarWifi(PerfilBle perfil, String ssid, String senha) async {
    if (_ocupado || _descartado) return;
    _ocupado = true;
    final id = perfil.id;

    AparelhoBle? aparelho;
    StreamSubscription<void>? quedas;
    StreamSubscription<List<int>>? respostas;
    final respostaFinal = Completer<void>();
    final queda = Completer<void>();
    var conectou = false;
    var falhaDaEtapa = ResultadoBle.falhaNaBusca; // o que dizer se a etapa atual der erro
    PermissaoBle? permissao;

    _mudar(id, const EstadoBle(etapa: EtapaBle.preparando));
    try {
      try {
        permissao = await transporte.pedirPermissoes();
      } catch (_) {
        // O próprio pedido falhou: não dá para afirmar que foi negado; a busca dirá.
      }
      if (_descartado) return;
      if (permissao != null && !permissao.bluetooth) {
        _terminar(id, ResultadoBle.permissaoNegada);
        return;
      }

      var adaptador = AdaptadorBle.desconhecido;
      try {
        adaptador = await transporte.estadoDoAdaptador();
      } catch (_) {}
      if (_descartado) return;
      final impedimento = switch (adaptador) {
        AdaptadorBle.desligado => ResultadoBle.bluetoothDesligado,
        AdaptadorBle.semPermissao => ResultadoBle.permissaoNegada,
        AdaptadorBle.indisponivel => ResultadoBle.semBluetooth,
        AdaptadorBle.ligado || AdaptadorBle.desconhecido => null,
      };
      if (impedimento != null) {
        _terminar(id, impedimento);
        return;
      }

      _avancar(id, EtapaBle.procurando);
      aparelho = await transporte.procurar(perfil.nomeAnunciado,
          limite: tempoDeBusca, cancelar: _cancelamento.future);
      if (_descartado) return;
      if (aparelho == null) {
        _terminar(id, ResultadoBle.naoEncontrado, semLocalizacao: permissao?.localizacao == false);
        return;
      }
      _aparelhoAtual = aparelho;
      _mudar(id, estadoDe(id).copiar(etapa: EtapaBle.encontrado, nome: aparelho.nome));

      _avancar(id, EtapaBle.conectando);
      falhaDaEtapa = ResultadoBle.falhaAoConectar;
      await aparelho.conectar();
      if (_descartado) return;
      conectou = true;
      quedas = aparelho.quedas.listen((_) {
        if (queda.isCompleted) return;
        queda.complete();
        _mudar(id, estadoDe(id).copiar(ligado: false));
      });
      _mudar(id, estadoDe(id).copiar(etapa: EtapaBle.conectado, ligado: true));
      _avisar(mensagemConectadoAo(aparelho.nome), sucesso: true);

      final canal = await aparelho.abrirCanal(perfil.servicoUuid, perfil.caracteristicaUuid);
      if (_descartado) return;
      if (canal == null) {
        _terminar(id, ResultadoBle.servicoAusente);
        return;
      }

      _avancar(id, EtapaBle.enviando);
      falhaDaEtapa = ResultadoBle.falhaAoEnviar;
      final dados = utf8.encode('$ssid,$senha');

      if (!canal.notifica) {
        // Firmware antigo: não responde. Só dá para dizer que foi enviado.
        await canal.escrever(dados);
        _terminar(id, ResultadoBle.enviadoSemConfirmacao);
        await _cancelamento.future.timeout(pausaSemConfirmacao, onTimeout: () {});
        return;
      }

      // Ativa as notificações ANTES de escrever e espera o resultado final.
      respostas = canal.respostas.listen((valor) => _receber(id, valor, respostaFinal));
      await canal.ativarNotificacoes();
      await canal.escrever(dados);
      _avancar(id, EtapaBle.aguardando);

      await Future.any([respostaFinal.future, queda.future, _cancelamento.future])
          .timeout(tempoDeResposta, onTimeout: () {});
      if (_descartado || respostaFinal.isCompleted) return;
      if (queda.isCompleted) {
        await _darUmTempo(respostaFinal.future); // a resposta pode estar a caminho
        _terminar(id, ResultadoBle.conexaoPerdida);
      } else {
        _terminar(id, ResultadoBle.semResposta);
      }
    } catch (_) {
      if (_descartado) return;
      if (conectou && !respostaFinal.isCompleted) {
        await _darUmTempo(Future.any([respostaFinal.future, queda.future]));
      }
      // Se a resposta final já chegou, ela vale (_terminar ignora o segundo resultado).
      _terminar(id, queda.isCompleted ? ResultadoBle.conexaoPerdida : falhaDaEtapa,
          semLocalizacao: !conectou && permissao?.localizacao == false);
    } finally {
      // Para de escutar antes de desconectar: encerrar de propósito não é "conexão perdida".
      // O cancelamento vale na hora; não é preciso esperar por ele.
      unawaited(quedas?.cancel());
      unawaited(respostas?.cancel());
      if (aparelho != null) {
        try {
          await aparelho.desconectar(imediato: _descartado);
        } catch (_) {}
      }
      _aparelhoAtual = null;
      _ocupado = false;
      if (conectou) {
        _mudar(id, estadoDe(id).copiar(ligado: false, desconectado: true));
      } else if (!_descartado) {
        notifyListeners();
      }
    }
  }

  /// Pede para ligar o Bluetooth (Android).
  Future<void> ligarBluetooth(PerfilBle perfil) async {
    if (_ocupado || _descartado) return;
    _ocupado = true;
    notifyListeners();
    var ligou = false;
    try {
      await transporte.ligarBluetooth();
      ligou = true;
    } catch (_) {}
    _ocupado = false;
    if (ligou) {
      _mudar(perfil.id, const EstadoBle());
      _avisar(msgBluetoothLigado, sucesso: true);
    } else if (!_descartado) {
      notifyListeners();
      _avisar(msgNaoLigouBluetooth, sucesso: false);
    }
  }

  Future<void> abrirConfiguracoes() async {
    try {
      await transporte.abrirConfiguracoes();
    } catch (_) {
      _avisar(msgNaoAbriuConfiguracoes, sucesso: false);
    }
  }

  /// Sair da tela encerra a busca e a conexão.
  @override
  void dispose() {
    _descartado = true;
    if (!_cancelamento.isCompleted) _cancelamento.complete();
    final aparelho = _aparelhoAtual;
    if (aparelho != null) {
      unawaited(aparelho.desconectar(imediato: true).catchError((Object _) {}));
    }
    unawaited(_avisos.close());
    super.dispose();
  }
}
