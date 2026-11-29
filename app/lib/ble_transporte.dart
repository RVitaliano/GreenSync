// Camada fina sobre o flutter_blue_plus e o permission_handler. É o único lugar que fala com o
// Bluetooth de verdade; nos testes ela é trocada por uma falsa.

import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

class PermissaoBle {
  /// Bluetooth (procurar e conectar) concedido.
  final bool bluetooth;

  /// Localização concedida (só é necessária para procurar no Android 11 ou anterior).
  final bool localizacao;

  const PermissaoBle({required this.bluetooth, required this.localizacao});
}

enum AdaptadorBle { ligado, desligado, semPermissao, indisponivel, desconhecido }

abstract class TransporteBle {
  Future<PermissaoBle> pedirPermissoes();
  Future<AdaptadorBle> estadoDoAdaptador();
  bool get podeLigarBluetooth;
  Future<void> ligarBluetooth();
  Future<void> abrirConfiguracoes();

  /// Procura o aparelho pelo nome anunciado e para assim que achar. Devolve null se o [limite]
  /// passar ou se [cancelar] completar.
  Future<AparelhoBle?> procurar(String nome, {required Duration limite, required Future<void> cancelar});
}

abstract class AparelhoBle {
  String get nome;
  Future<void> conectar();

  /// Emite quando a conexão cai. Assine depois de [conectar].
  Stream<void> get quedas;

  /// null se o aparelho não tem o serviço ou a característica.
  Future<CanalBle?> abrirCanal(String servicoUuid, String caracteristicaUuid);

  /// [imediato] cancela o que estiver em andamento (usado ao sair da tela).
  Future<void> desconectar({bool imediato = false});
}

abstract class CanalBle {
  /// false = firmware antigo, que não responde.
  bool get notifica;

  /// Assine antes de [ativarNotificacoes].
  Stream<List<int>> get respostas;
  Future<void> ativarNotificacoes();
  Future<void> escrever(List<int> dados);
}

// ------------------------------------------------------------------ real ----

class TransporteFlutterBlue implements TransporteBle {
  @override
  Future<PermissaoBle> pedirPermissoes() async {
    final r = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.location,
    ].request();
    return PermissaoBle(
      bluetooth: (r[Permission.bluetoothScan]?.isGranted ?? false) &&
          (r[Permission.bluetoothConnect]?.isGranted ?? false),
      localizacao: r[Permission.location]?.isGranted ?? false,
    );
  }

  @override
  Future<AdaptadorBle> estadoDoAdaptador() async {
    final estado = await FlutterBluePlus.adapterState
        .where((s) => s != BluetoothAdapterState.unknown && s != BluetoothAdapterState.turningOn)
        .first
        .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
    return switch (estado) {
      BluetoothAdapterState.on => AdaptadorBle.ligado,
      BluetoothAdapterState.off || BluetoothAdapterState.turningOff => AdaptadorBle.desligado,
      BluetoothAdapterState.unauthorized => AdaptadorBle.semPermissao,
      BluetoothAdapterState.unavailable => AdaptadorBle.indisponivel,
      _ => AdaptadorBle.desconhecido,
    };
  }

  @override
  bool get podeLigarBluetooth => Platform.isAndroid;

  @override
  Future<void> ligarBluetooth() => FlutterBluePlus.turnOn();

  @override
  Future<void> abrirConfiguracoes() async {
    if (!await openAppSettings()) throw StateError('as configurações não abriram');
  }

  @override
  Future<AparelhoBle?> procurar(String nome,
      {required Duration limite, required Future<void> cancelar}) async {
    final achou = Completer<AparelhoBle?>();
    void concluir(AparelhoBle? aparelho) {
      if (!achou.isCompleted) achou.complete(aparelho);
    }

    final escuta = FlutterBluePlus.onScanResults.listen((resultados) {
      for (final r in resultados) {
        if (r.device.platformName == nome || r.advertisementData.advName == nome) {
          concluir(_AparelhoFlutterBlue(r.device, nome));
          break;
        }
      }
    });
    final prazo = Timer(limite, () => concluir(null));
    unawaited(cancelar.then((_) => concluir(null)));
    try {
      unawaited(FlutterBluePlus.startScan(timeout: limite).catchError((Object e) {
        if (!achou.isCompleted) achou.completeError(e);
      }));
      return await achou.future;
    } finally {
      prazo.cancel();
      await escuta.cancel();
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
  }
}

class _AparelhoFlutterBlue implements AparelhoBle {
  final BluetoothDevice _dispositivo;

  @override
  final String nome;

  _AparelhoFlutterBlue(this._dispositivo, this.nome);

  @override
  Future<void> conectar() => _dispositivo.connect(license: License.nonprofit);

  @override
  Stream<void> get quedas =>
      _dispositivo.connectionState.where((s) => s == BluetoothConnectionState.disconnected);

  @override
  Future<CanalBle?> abrirCanal(String servicoUuid, String caracteristicaUuid) async {
    final servicos = await _dispositivo.discoverServices();
    for (final servico in servicos) {
      if (servico.uuid.toString() != servicoUuid) continue;
      for (final c in servico.characteristics) {
        if (c.uuid.toString() == caracteristicaUuid) return _CanalFlutterBlue(c);
      }
    }
    return null;
  }

  @override
  Future<void> desconectar({bool imediato = false}) => _dispositivo.disconnect(queue: !imediato);
}

class _CanalFlutterBlue implements CanalBle {
  final BluetoothCharacteristic _caracteristica;
  _CanalFlutterBlue(this._caracteristica);

  @override
  bool get notifica => _caracteristica.properties.notify;

  @override
  Stream<List<int>> get respostas => _caracteristica.onValueReceived;

  @override
  Future<void> ativarNotificacoes() async {
    await _caracteristica.setNotifyValue(true);
  }

  @override
  Future<void> escrever(List<int> dados) => _caracteristica.write(dados);
}
