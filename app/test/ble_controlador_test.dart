import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:greensync_app/ble_controlador.dart';
import 'package:greensync_app/ble_estado.dart';
import 'package:greensync_app/ble_transporte.dart';
import 'package:greensync_app/mensagens.dart';

import 'ble_falso.dart';

const _curto = Duration(milliseconds: 30);

/// Deixa os passos assíncronos já liberados acontecerem.
Future<void> _passos() => Future<void>.delayed(const Duration(milliseconds: 5));

class _Cenario {
  final TransporteFalso transporte = TransporteFalso();
  late final BleControlador controlador = BleControlador(
    transporte,
    tempoDeBusca: _curto,
    tempoDeResposta: const Duration(milliseconds: 150),
    carencia: _curto,
    pausaSemConfirmacao: _curto,
  );
  final List<AvisoBle> avisos = [];
  final List<EstadoBle> estados = [];
  bool descartado = false;

  /// O envio iniciado por [enviarAteAguardar].
  late Future<void> envio;

  _Cenario() {
    controlador.avisos.listen(avisos.add);
    controlador.addListener(() => estados.add(controlador.estadoDe('vaso')));
    addTearDown(() {
      if (!descartado) controlador.dispose();
    });
  }

  AparelhoFalso get aparelho => transporte.aparelho!;
  CanalFalso get canal => aparelho.canal;
  EstadoBle get estado => controlador.estadoDe('vaso');
  List<String> get textosDosAvisos => [for (final a in avisos) a.texto];

  Future<void> enviar() => controlador.enviarWifi(perfilVaso, 'MinhaRede', 'senha,123');

  /// Envia e para esperando a resposta do vaso.
  Future<void> enviarAteAguardar() async {
    envio = enviar();
    await _passos();
    expect(estado.etapa, EtapaBle.aguardando);
    expect(estado.resultado, isNull);
  }

  void descartar() {
    descartado = true;
    controlador.dispose();
  }
}

void main() {
  test('perfil do vaso: mesmo nome e UUIDs do protocolo', () {
    expect(perfilVaso.nomeAnunciado, 'GreenSync_BLE');
    expect(perfilVaso.servicoUuid, '4fafc201-1fb5-459e-8fcc-c5c9c331914b');
    expect(perfilVaso.caracteristicaUuid, 'beb5483e-36e1-4688-b7f5-ea07361b26a8');
  });

  test('tempos padrão: 15 s de busca e 45 s de resposta', () {
    final c = BleControlador(TransporteFalso());
    addTearDown(c.dispose);
    expect(c.tempoDeBusca, const Duration(seconds: 15));
    expect(c.tempoDeResposta, const Duration(seconds: 45));
  });

  group('caminho feliz', () {
    test('passa por todas as etapas em ordem e termina desconectado', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      expect(s.estado.ligado, isTrue);
      expect(s.estado.nome, 'GreenSync_BLE');
      expect(s.controlador.ocupado, isTrue);

      s.canal.responder('conectando');
      expect(s.estado.vasoConectandoAoWifi, isTrue);
      expect(s.estado.resultado, isNull);

      s.canal.responder('ok');
      await s.envio;

      final etapas = <EtapaBle>[];
      for (final e in s.estados) {
        if (etapas.isEmpty || etapas.last != e.etapa) etapas.add(e.etapa);
      }
      expect(etapas, [
        EtapaBle.preparando,
        EtapaBle.procurando,
        EtapaBle.encontrado,
        EtapaBle.conectando,
        EtapaBle.conectado,
        EtapaBle.enviando,
        EtapaBle.aguardando,
      ]);
      expect(s.estado.resultado, ResultadoBle.sucesso);
      expect(s.estado.ligado, isFalse);
      expect(s.estado.desconectado, isTrue);
      expect(s.estado.respostasInesperadas, isEmpty);
      expect(s.controlador.ocupado, isFalse);
      expect(s.textosDosAvisos, ['Conectado ao GreenSync_BLE']);
      expect(s.avisos.single.sucesso, isTrue);
    });

    test('envia "ssid,senha", assina antes de ativar e limpa as escutas', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      expect(s.transporte.nomeProcurado, 'GreenSync_BLE');
      expect(s.canal.escritas, ['MinhaRede,senha,123']);
      expect(s.canal.assinadoAntesDeAtivar, isTrue);
      expect(s.canal.notificacoesAtivas, isTrue);
      s.canal.responder('ok');
      await s.envio;
      expect(s.canal.temOuvinte, isFalse);
      expect(s.aparelho.desconexoes, 1);
      expect(s.aparelho.escutavaQuedasAoDesconectar, isFalse, reason: 'desligar de propósito não é queda');
    });

    test('resposta que chega antes de a escrita terminar não faz o estado voltar', () async {
      final s = _Cenario();
      s.canal.segurarEscrita = Completer<void>();
      s.envio = s.enviar();
      await _passos();
      expect(s.estado.etapa, EtapaBle.enviando);
      s.canal.responder('conectando');
      expect(s.estado.etapa, EtapaBle.aguardando);
      s.canal.responder('ok');
      expect(s.estado.resultado, ResultadoBle.sucesso);
      s.canal.segurarEscrita!.complete();
      await s.envio;
      expect(s.estado.etapa, EtapaBle.aguardando);
      expect(s.estado.resultado, ResultadoBle.sucesso);
    });

    test('ok seguido de erro na escrita continua sendo sucesso', () async {
      final s = _Cenario();
      s.canal.duranteAEscrita = () {
        s.canal.responder('ok');
        s.aparelho.cair();
      };
      s.canal.erroAoEscrever = StateError('desconectou');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.sucesso);
      expect(s.textosDosAvisos, isNot(contains(msgConexaoPerdida)));
    });

    test('firmware sem notificação: avisa que não há confirmação', () async {
      final s = _Cenario();
      s.canal.notifica = false;
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.enviadoSemConfirmacao);
      expect(s.canal.escritas, hasLength(1));
      expect(s.canal.notificacoesAtivas, isFalse);
      expect(s.aparelho.desconexoes, 1);
    });
  });

  group('respostas do vaso', () {
    const motivos = {
      'erro:senha': 'Senha incorreta',
      'erro:rede': 'Rede não encontrada',
      'erro:timeout': 'Não consegui conectar a tempo',
    };
    motivos.forEach((texto, motivo) {
      test(texto, () async {
        final s = _Cenario();
        await s.enviarAteAguardar();
        s.canal.responder(texto);
        await s.envio;
        expect(s.estado.resultado, ResultadoBle.falhaDoVaso);
        expect(s.estado.motivo, motivo);
        expect(s.estado.respostasInesperadas, isEmpty);
      });
    });

    test('texto desconhecido aparece como veio e não interrompe a espera', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.canal.responder('WIFI_OK\r\n');
      expect(s.estado.respostasInesperadas, [r'WIFI_OK\r\n']);
      expect(s.estado.resultado, isNull);
      s.canal.responder('ok');
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.sucesso);
      expect(s.estado.respostasInesperadas, [r'WIFI_OK\r\n']);
    });

    test('erro:* fora do protocolo encerra como falha e mostra o texto cru', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.canal.responder('erro:dhcp');
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.falhaDoVaso);
      expect(s.estado.motivo, 'Não foi possível conectar');
      expect(s.estado.respostasInesperadas, ['erro:dhcp']);
    });

    test('só respostas desconhecidas: termina sem resposta e guarda as 5 últimas', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      for (var i = 1; i <= 7; i++) {
        s.canal.responder('x$i');
      }
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.semResposta);
      expect(s.estado.respostasInesperadas, ['x3', 'x4', 'x5', 'x6', 'x7']);
    });

    test('silêncio: sem resposta, e desconecta', () async {
      final s = _Cenario();
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.semResposta);
      expect(s.estado.desconectado, isTrue);
      expect(s.aparelho.desconexoes, 1);
    });
  });

  group('textoCru', () {
    test('texto, vazio e caracteres invisíveis', () {
      expect(textoCru([111, 108, 195, 161]), 'olá');
      expect(textoCru([]), '(vazio)');
      expect(textoCru([111, 107, 0]), r'ok\x00');
      expect(textoCru([9, 10, 13, 127]), r'\t\n\r\x7f');
    });

    test('bytes que não são texto aparecem em hexadecimal', () {
      expect(textoCru([0xff, 0x41]), '�A [bytes: ff 41]');
    });

    test('texto longo é cortado', () {
      expect(textoCru(List.filled(500, 65)), '${'A' * 120}…');
    });
  });

  group('antes de conectar', () {
    test('permissão negada: para na hora', () async {
      final s = _Cenario();
      s.transporte.permissao = const PermissaoBle(bluetooth: false, localizacao: true);
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.permissaoNegada);
      expect(s.transporte.buscas, 0);
      expect(s.controlador.ocupado, isFalse);
    });

    test('só a localização negada não impede (Android 12 ou mais novo)', () async {
      final s = _Cenario();
      s.transporte.permissao = const PermissaoBle(bluetooth: true, localizacao: false);
      await s.enviarAteAguardar();
      s.canal.responder('ok');
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.sucesso);
    });

    test('se o próprio pedido de permissão falhar, segue para a busca', () async {
      final s = _Cenario();
      s.transporte.erroDaPermissao = StateError('pedido em andamento');
      s.transporte.aparelho = null;
      await s.enviar();
      expect(s.transporte.buscas, 1);
      expect(s.estado.resultado, ResultadoBle.naoEncontrado);
    });

    const impedimentos = {
      AdaptadorBle.desligado: ResultadoBle.bluetoothDesligado,
      AdaptadorBle.semPermissao: ResultadoBle.permissaoNegada,
      AdaptadorBle.indisponivel: ResultadoBle.semBluetooth,
    };
    impedimentos.forEach((adaptador, resultado) {
      test('adaptador ${adaptador.name}', () async {
        final s = _Cenario();
        s.transporte.adaptador = adaptador;
        await s.enviar();
        expect(s.estado.resultado, resultado);
        expect(s.transporte.buscas, 0);
      });
    });

    test('não encontrado depois do prazo', () async {
      final s = _Cenario();
      s.transporte.aparelho = null;
      await s.enviar();
      expect(s.transporte.limiteDaBusca, _curto);
      expect(s.estado.resultado, ResultadoBle.naoEncontrado);
      expect(s.estado.semLocalizacao, isFalse);
      expect(s.estado.desconectado, isFalse);
    });

    test('não encontrado sem localização: marca a dica', () async {
      final s = _Cenario();
      s.transporte.permissao = const PermissaoBle(bluetooth: true, localizacao: false);
      s.transporte.aparelho = null;
      await s.enviar();
      expect(s.estado.semLocalizacao, isTrue);
    });

    test('erro na busca', () async {
      final s = _Cenario();
      s.transporte.erroDaBusca = StateError('scan');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.falhaNaBusca);
    });
  });

  group('falhas depois de encontrar', () {
    test('falha ao conectar: sem aviso de conectado', () async {
      final s = _Cenario();
      s.aparelho.erroAoConectar = StateError('133');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.falhaAoConectar);
      expect(s.estado.etapa, EtapaBle.conectando);
      expect(s.estado.desconectado, isFalse);
      expect(s.avisos, isEmpty);
      expect(s.aparelho.desconexoes, 1);
    });

    test('erro ao listar os serviços', () async {
      final s = _Cenario();
      s.aparelho.erroNoServico = StateError('discover');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.falhaAoConectar);
      expect(s.estado.desconectado, isTrue);
    });

    test('aparelho sem o serviço de Wi-Fi', () async {
      final s = _Cenario();
      s.aparelho.semServico = true;
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.servicoAusente);
    });

    test('falha ao ativar as notificações', () async {
      final s = _Cenario();
      s.canal.erroAoAtivar = StateError('notify');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.falhaAoEnviar);
      expect(s.canal.escritas, isEmpty);
    });

    test('falha ao escrever', () async {
      final s = _Cenario();
      s.canal.erroAoEscrever = StateError('write');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.falhaAoEnviar);
      expect(s.aparelho.desconexoes, 1);
    });

    test('escrita falha porque a conexão caiu', () async {
      final s = _Cenario();
      s.canal.duranteAEscrita = () => s.aparelho.cair();
      s.canal.erroAoEscrever = StateError('write');
      await s.enviar();
      expect(s.estado.resultado, ResultadoBle.conexaoPerdida);
      expect(s.textosDosAvisos, contains('Conexão perdida'));
    });

    test('queda esperando a resposta', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.aparelho.cair();
      expect(s.estado.ligado, isFalse);
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.conexaoPerdida);
      expect(s.estado.desconectado, isTrue);
      expect(s.textosDosAvisos, ['Conectado ao GreenSync_BLE', 'Conexão perdida']);
      expect(s.avisos.last.sucesso, isFalse);
    });

    test('resposta que chega logo depois da queda vale', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.aparelho.cair();
      await _passos();
      s.canal.responder('ok');
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.sucesso);
      expect(s.textosDosAvisos, isNot(contains('Conexão perdida')));
    });
  });

  group('uma operação por vez', () {
    test('segundo toque durante o envio é ignorado', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      await s.enviar();
      expect(s.transporte.buscas, 1);
      expect(s.canal.escritas, hasLength(1));
      s.canal.responder('ok');
      await s.envio;
    });

    test('tentar de novo começa do zero', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.canal.responder('???');
      s.canal.responder('erro:senha');
      await s.envio;

      await s.enviarAteAguardar();
      expect(s.estado.motivo, isNull);
      expect(s.estado.respostasInesperadas, isEmpty);
      expect(s.estado.desconectado, isFalse);
      s.canal.responder('ok');
      await s.envio;
      expect(s.estado.resultado, ResultadoBle.sucesso);
    });

    test('o estado é separado por aparelho', () async {
      const voz = PerfilBle(id: 'voz', nomeAnunciado: 'Outro', servicoUuid: 's', caracteristicaUuid: 'c');
      final s = _Cenario();
      s.transporte.aparelho = null;
      await s.controlador.enviarWifi(voz, 'r', 's');
      expect(s.controlador.estadoDe('voz').resultado, ResultadoBle.naoEncontrado);
      expect(s.transporte.nomeProcurado, 'Outro');
      expect(s.estado.etapa, EtapaBle.ocioso);
    });
  });

  group('sair da tela', () {
    test('durante a busca: cancela', () async {
      final s = _Cenario();
      s.transporte.segurarBusca = Completer<void>();
      s.envio = s.enviar();
      await _passos();
      s.descartar();
      await s.envio;
      expect(s.transporte.buscaCancelada, isTrue);
      expect(s.aparelho.conexoes, 0);
    });

    test('durante a conexão: desconecta na hora e não envia', () async {
      final s = _Cenario();
      s.aparelho.segurarConexao = Completer<void>();
      s.envio = s.enviar();
      await _passos();
      s.descartar();
      expect(s.aparelho.desconectouNaHora, isTrue);
      s.aparelho.segurarConexao!.complete();
      await s.envio;
      expect(s.canal.escritas, isEmpty);
    });

    test('esperando a resposta: desconecta na hora', () async {
      final s = _Cenario();
      await s.enviarAteAguardar();
      s.descartar();
      await s.envio;
      expect(s.aparelho.desconectouNaHora, isTrue);
      expect(s.canal.temOuvinte, isFalse);
    });
  });

  group('atalhos', () {
    test('ligar o Bluetooth limpa a falha e avisa', () async {
      final s = _Cenario();
      s.transporte.adaptador = AdaptadorBle.desligado;
      await s.enviar();
      await s.controlador.ligarBluetooth(perfilVaso);
      await _passos();
      expect(s.transporte.ligacoes, 1);
      expect(s.estado.etapa, EtapaBle.ocioso);
      expect(s.textosDosAvisos, [msgBluetoothLigado]);
      expect(s.controlador.ocupado, isFalse);
    });

    test('recusar ligar mantém a falha e orienta', () async {
      final s = _Cenario();
      s.transporte.adaptador = AdaptadorBle.desligado;
      s.transporte.erroAoLigar = StateError('recusado');
      await s.enviar();
      await s.controlador.ligarBluetooth(perfilVaso);
      await _passos();
      expect(s.estado.resultado, ResultadoBle.bluetoothDesligado);
      expect(s.textosDosAvisos, [msgNaoLigouBluetooth]);
      expect(s.controlador.ocupado, isFalse);
    });

    test('abrir configurações, e o aviso se não abrir', () async {
      final s = _Cenario();
      await s.controlador.abrirConfiguracoes();
      expect(s.transporte.configuracoes, 1);
      s.transporte.erroDasConfiguracoes = StateError('x');
      await s.controlador.abrirConfiguracoes();
      await _passos();
      expect(s.textosDosAvisos, [msgNaoAbriuConfiguracoes]);
    });
  });
}
