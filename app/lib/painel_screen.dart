import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'ble_wifi_card.dart';
import 'historico_screen.dart';
import 'mensagens.dart';
import 'ota_screen.dart';
import 'snack.dart';
import 'status_cor.dart';
import 'status_vaso.dart';
import 'util_firestore.dart';

/// Painel de um vaso: leitura atual em tempo real, rega, histórico, firmware e Wi-Fi por BLE.
class PainelScreen extends StatefulWidget {
  final String deviceId;
  const PainelScreen({super.key, required this.deviceId});

  @override
  State<PainelScreen> createState() => _PainelScreenState();
}

class _PainelScreenState extends State<PainelScreen> {
  // O listener é do vaso escolhido e é criado uma vez só (não a cada setState).
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _vaso =
      FirebaseFirestore.instance.collection('devices').doc(widget.deviceId).snapshots();

  Timer? _relogio; // refaz o cálculo de "dados desatualizados" mesmo sem leitura nova

  @override
  void initState() {
    super.initState();
    _relogio = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _relogio?.cancel();
    super.dispose();
  }

  // ------------------------------------------------------------------ rega ----

  final ApiGreenSync _api = ApiGreenSync();
  bool _regando = false; // chamada em andamento, e mais 5 s depois (evita toque duplo)

  Future<void> _regarAgora() async {
    if (_regando) return;
    setState(() => _regando = true);
    final r = await _api.regar(widget.deviceId, duracaoS: 5);
    if (!mounted) return;
    // Sessão expirada: o app volta ao login, que mostra o aviso.
    if (!r.sessaoExpirada) mostrarSnack(context, r.mensagem, sucesso: r.sucesso);
    await Future.delayed(const Duration(seconds: 5));
    if (mounted) setState(() => _regando = false);
  }

  Widget _buildBotaoRegar(StatusVaso status) {
    final botao = ElevatedButton.icon(
      onPressed: (_regando || status.offline) ? null : _regarAgora,
      icon: _regando
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.water_drop),
      label: const Text("Regar agora"),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(double.infinity, 40),
      ),
    );
    // Dica "Vaso offline" quando o botão está desabilitado por isso.
    return status.offline ? Tooltip(message: "Vaso offline", child: botao) : botao;
  }

  /// Linha informativa do OTA (o backend atualiza sozinho; aqui só se mostra o estado):
  /// "Atualizando o vaso...", "Vaso atualizado (versão X)", etc. Some se não houver o que dizer.
  Widget _buildEstadoOta(Map<String, dynamic> dados) {
    final ota = otaDoDispositivo(dados);
    if (ota == null) return const SizedBox.shrink();
    final alvo = ota['alvo'] is String ? ota['alvo'] as String : '';
    final instalada = alvo == 's3' ? dados['fw_s3'] : dados['fw'];
    final texto = textoOtaDoAlvo(ota, alvo, instalada is String ? instalada : null, DateTime.now());
    if (texto.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(texto,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: Colors.black54)),
    );
  }

  Widget _buildStatusVaso(StatusVaso status, DateTime? atualizadoEm) {
    final cor = corDoStatus(status);
    return Row(
      children: [
        Icon(Icons.circle, size: 12, color: cor),
        const SizedBox(width: 6),
        Text(status.rotulo, style: TextStyle(fontWeight: FontWeight.bold, color: cor)),
        const Spacer(),
        if (atualizadoEm != null)
          Text(
            "Última leitura: ${formatarUltimaLeitura(atualizadoEm, DateTime.now())}",
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Vaso: ${widget.deviceId}', style: const TextStyle(color: Colors.white)),
        backgroundColor: Colors.green[700],
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Leitura Atual", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            StreamBuilder<DocumentSnapshot>(
              stream: _vaso,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
                // Erro aqui é, em geral, permissão negada: o vaso não é (mais) deste usuário.
                if (snapshot.hasError) return const Card(child: Padding(padding: EdgeInsets.all(16.0), child: Text(msgSemAcessoAoVaso)));
                if (!snapshot.hasData || !snapshot.data!.exists) return const Card(child: Padding(padding: EdgeInsets.all(16.0), child: Text("Aguardando dados...")));

                var dados = snapshot.data!.data() as Map<String, dynamic>;
                var leituraAtual = dados['leitura_atual'] as Map<String, dynamic>? ?? {};
                final atualizadoEm = paraData(leituraAtual['updated_at']);
                final statusVaso = calcularStatusVaso(
                  status: dados['status'] as String?,
                  atualizadoEm: atualizadoEm,
                  agora: DateTime.now(),
                );
                final bombaLigada = leituraAtual['bomba_ligada'] == true;

                return Card(
                  elevation: 3,
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      children: [
                        _buildStatusVaso(statusVaso, atualizadoEm),
                        if (!statusVaso.atual)
                          const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Text(
                              "Valores da última leitura recebida (podem estar desatualizados)",
                              style: TextStyle(fontSize: 12, color: Colors.grey, fontStyle: FontStyle.italic),
                            ),
                          ),
                        const SizedBox(height: 12),
                        // Valores que não são de agora ficam esmaecidos, para não parecerem atuais.
                        Opacity(
                          opacity: statusVaso.atual ? 1.0 : 0.45,
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  _buildInfoSensor(Icons.thermostat, "Temp. Ar", "${leituraAtual['temperatura_ar'] ?? '--'}°C", Colors.orange),
                                  _buildInfoSensor(Icons.water_drop, "Umid. Ar", "${leituraAtual['umidade_ar'] ?? '--'}%", Colors.blue),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  _buildInfoSensor(Icons.grass, "Umid. Solo", "${leituraAtual['umidade_solo'] ?? '--'}%", Colors.brown),
                                  _buildInfoSensor(Icons.science, "pH", "${leituraAtual['ph'] ?? '--'}", Colors.purple),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 20),

                        // REGAR AGORA (5 s). O backend valida; aqui só pedimos e mostramos o resultado.
                        _buildBotaoRegar(statusVaso),
                        if (statusVaso.offline)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text("Vaso offline", style: TextStyle(fontSize: 12, color: Colors.grey)),
                          ),
                        if (bombaLigada)
                          const Padding(
                            padding: EdgeInsets.only(top: 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                                SizedBox(width: 8),
                                Text("Regando…", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.blue)),
                              ],
                            ),
                          ),
                        _buildEstadoOta(dados),
                        const SizedBox(height: 8),

                        // NOVO BOTÃO PARA VER O HISTÓRICO
                        ElevatedButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (context) => HistoricoScreen(deviceId: widget.deviceId)),
                            );
                          },
                          icon: const Icon(Icons.show_chart),
                          label: const Text("Ver Gráficos do Histórico"),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green[600],
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 40),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ElevatedButton.icon(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (context) => OtaScreen(deviceId: widget.deviceId)),
                            );
                          },
                          icon: const Icon(Icons.memory),
                          label: const Text("Versão do Firmware"),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green[600],
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 40),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

            const SizedBox(height: 30),
            const Text("Configurar Wi-Fi (BLE)", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            const BleWifiCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoSensor(IconData icon, String label, String value, Color color) {
    return Column(
      children: [
        Icon(icon, color: color, size: 30),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ],
    );
  }
}
