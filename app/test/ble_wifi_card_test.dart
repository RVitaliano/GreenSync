import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greensync_app/ble_controlador.dart';
import 'package:greensync_app/ble_transporte.dart';
import 'package:greensync_app/ble_wifi_card.dart';

import 'ble_falso.dart';

const _enviar = 'Enviar para o vaso';
const _conectado = 'Conectado ao GreenSync_BLE';

Future<void> _montar(WidgetTester tester, TransporteFalso transporte) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: BleWifiCard(criarControlador: () => BleControlador(transporte)),
      ),
    ),
  ));
}

/// Há um indicador girando, então pumpAndSettle não serve: avança alguns quadros.
Future<void> _quadros(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _preencherEEnviar(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, 'MinhaRede');
  await tester.enterText(find.byType(TextField).last, 'senha123');
  await tester.tap(find.text(_enviar));
  await _quadros(tester);
}

ButtonStyleButton _botao(WidgetTester tester, String texto) => tester.widget<ButtonStyleButton>(
    find.ancestor(of: find.text(texto), matching: find.bySubtype<ButtonStyleButton>()));

/// O destaque verde (ícone de Bluetooth conectado ao lado do nome).
final _destaque = find.byIcon(Icons.bluetooth_connected);

void main() {
  testWidgets('começa desconectado, com o botão ativo', (tester) async {
    await _montar(tester, TransporteFalso());
    expect(find.text('Desconectado'), findsOneWidget);
    expect(_botao(tester, _enviar).enabled, isTrue);
    expect(find.text('Tentar de novo'), findsNothing);
  });

  testWidgets('campos vazios: avisa e não procura', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await tester.tap(find.text(_enviar));
    await _quadros(tester);
    expect(find.text('Preencha o SSID e a Senha!'), findsOneWidget);
    expect(t.buscas, 0);
  });

  testWidgets('fluxo completo, passo a passo', (tester) async {
    final t = TransporteFalso();
    final aparelho = t.aparelho!;
    t.segurarBusca = Completer<void>();
    aparelho.segurarConexao = Completer<void>();
    await _montar(tester, t);
    await _preencherEEnviar(tester);

    expect(find.text('Procurando o vaso…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(_botao(tester, _enviar).enabled, isFalse);
    expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isFalse);

    t.segurarBusca!.complete();
    await _quadros(tester);
    expect(find.text('Encontrado: GreenSync_BLE'), findsOneWidget);
    expect(find.text('Conectando…'), findsOneWidget);
    expect(_destaque, findsNothing);

    aparelho.segurarConexao!.complete();
    await _quadros(tester);
    expect(_destaque, findsOneWidget);
    expect(find.text(_conectado), findsNWidgets(2)); // destaque e aviso imediato
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Wi-Fi enviado'), findsOneWidget);
    expect(find.text('Esperando a resposta do vaso…'), findsOneWidget);

    aparelho.canal.responder('conectando');
    await _quadros(tester);
    expect(find.text('Vaso conectando ao Wi-Fi…'), findsOneWidget);
    expect(_botao(tester, _enviar).enabled, isFalse);

    aparelho.canal.responder('ok');
    await _quadros(tester);
    expect(find.text('Conectado ao Wi-Fi!'), findsOneWidget);
    expect(find.text('Vaso respondeu'), findsOneWidget);
    expect(find.text('Desconectado'), findsOneWidget);
    expect(_destaque, findsNothing, reason: 'depois de desconectar não há destaque verde');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Tentar de novo'), findsNothing);
    expect(_botao(tester, _enviar).enabled, isTrue);
  });

  testWidgets('dois toques enviam uma vez só', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    await tester.tap(find.text(_enviar), warnIfMissed: false);
    await _quadros(tester);
    expect(t.buscas, 1);
    expect(t.aparelho!.canal.escritas, ['MinhaRede,senha123']);
    t.aparelho!.canal.responder('ok');
    await _quadros(tester);
  });

  testWidgets('senha incorreta mostra o motivo e permite tentar de novo', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    t.aparelho!.canal.responder('erro:senha');
    await _quadros(tester);
    expect(find.text('O vaso não conectou ao Wi-Fi'), findsOneWidget);
    expect(find.text('Senha incorreta'), findsOneWidget);
    expect(_botao(tester, 'Tentar de novo').enabled, isTrue);
  });

  testWidgets('resposta inesperada aparece como veio e o fluxo continua', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    t.aparelho!.canal.responder('WIFI_OK\n');
    await _quadros(tester);
    expect(find.text('Resposta inesperada do vaso'), findsOneWidget);
    expect(find.text(r'WIFI_OK\n'), findsOneWidget);
    expect(find.text('Esperando a resposta do vaso…'), findsOneWidget);
    t.aparelho!.canal.responder('ok');
    await _quadros(tester);
    expect(find.text('Conectado ao Wi-Fi!'), findsOneWidget);
    expect(find.text(r'WIFI_OK\n'), findsOneWidget);
  });

  testWidgets('conexão perdida', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    t.aparelho!.cair();
    await _quadros(tester);
    await _quadros(tester);
    expect(find.text('Conexão perdida'), findsWidgets);
    expect(find.textContaining('Não sei se o vaso salvou a rede'), findsOneWidget);
    expect(_destaque, findsNothing);
    expect(find.text('Tentar de novo'), findsOneWidget);
  });

  testWidgets('sem resposta em 45 s', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    await tester.pump(const Duration(seconds: 40));
    expect(find.text('Sem resposta do vaso'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await _quadros(tester);
    expect(find.text('Sem resposta do vaso'), findsOneWidget);
  });

  testWidgets('não encontrado só depois de 15 s, e tentar de novo procura outra vez', (tester) async {
    final t = TransporteFalso()..aparelho = null;
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    await tester.pump(const Duration(seconds: 13));
    expect(find.text('Procurando o vaso…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await _quadros(tester);
    expect(find.textContaining('Vaso não encontrado'), findsOneWidget);
    expect(find.text('Abrir configurações'), findsNothing);

    await tester.tap(find.text('Tentar de novo'));
    await _quadros(tester);
    expect(t.buscas, 2);
    await tester.pump(const Duration(seconds: 16));
    await _quadros(tester);
  });

  testWidgets('Bluetooth desligado: instrução e atalho para ligar', (tester) async {
    final t = TransporteFalso()..adaptador = AdaptadorBle.desligado;
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    expect(find.text('O Bluetooth está desligado'), findsOneWidget);
    expect(find.text('Ligue o Bluetooth para configurar o vaso.'), findsOneWidget);
    await tester.tap(find.text('Ligar Bluetooth'));
    await _quadros(tester);
    expect(t.ligacoes, 1);
    expect(find.text('O Bluetooth está desligado'), findsNothing);
    expect(find.text('Desconectado'), findsOneWidget);
  });

  testWidgets('sem como ligar pelo app, fica só a instrução', (tester) async {
    final t = TransporteFalso()
      ..adaptador = AdaptadorBle.desligado
      ..podeLigarBluetooth = false;
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    expect(find.text('Ligar Bluetooth'), findsNothing);
    expect(find.text('Tentar de novo'), findsOneWidget);
  });

  testWidgets('permissão negada: explicação e Abrir configurações', (tester) async {
    final t = TransporteFalso()..permissao = const PermissaoBle(bluetooth: false, localizacao: false);
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    expect(find.text('Permita o Bluetooth para configurar o vaso'), findsOneWidget);
    expect(find.textContaining('Dispositivos por perto'), findsOneWidget);
    expect(t.buscas, 0);
    await tester.tap(find.text('Abrir configurações'));
    await _quadros(tester);
    expect(t.configuracoes, 1);
  });

  testWidgets('sair da tela no meio do envio não quebra e desconecta', (tester) async {
    final t = TransporteFalso();
    await _montar(tester, t);
    await _preencherEEnviar(tester);
    await tester.pumpWidget(const SizedBox());
    await _quadros(tester);
    expect(t.aparelho!.desconectouNaHora, isTrue);
    expect(tester.takeException(), isNull);
  });
}
