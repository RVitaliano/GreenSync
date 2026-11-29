import 'dart:async';

import 'package:flutter/material.dart';

import 'ble_controlador.dart';
import 'ble_estado.dart';
import 'ble_transporte.dart';
import 'mensagens.dart';
import 'snack.dart';

/// Cartão "Configurar Wi-Fi (BLE)": campos, botão de envio e o andamento passo a passo.
class BleWifiCard extends StatefulWidget {
  final PerfilBle perfil;

  /// Para os testes trocarem o Bluetooth de verdade. O cartão descarta o controlador que criar.
  final BleControlador Function()? criarControlador;

  const BleWifiCard({super.key, this.perfil = perfilVaso, this.criarControlador});

  @override
  State<BleWifiCard> createState() => _BleWifiCardState();
}

class _BleWifiCardState extends State<BleWifiCard> {
  late final BleControlador _controlador;
  late final StreamSubscription<AvisoBle> _avisos;
  final TextEditingController _ssid = TextEditingController();
  final TextEditingController _senha = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controlador = widget.criarControlador?.call() ?? BleControlador(TransporteFlutterBlue());
    _avisos = _controlador.avisos.listen((aviso) {
      if (mounted) mostrarSnack(context, aviso.texto, sucesso: aviso.sucesso);
    });
  }

  @override
  void dispose() {
    _avisos.cancel();
    _controlador.dispose();
    _ssid.dispose();
    _senha.dispose();
    super.dispose();
  }

  void _enviar() {
    if (_controlador.ocupado) return;
    final erro = validarCredenciaisWifi(_ssid.text, _senha.text);
    if (erro != null) {
      mostrarSnack(context, erro, sucesso: false);
      return;
    }
    FocusScope.of(context).unfocus(); // fecha o teclado para o andamento aparecer
    _controlador.enviarWifi(widget.perfil, _ssid.text, _senha.text);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: ListenableBuilder(
          listenable: _controlador,
          builder: (context, _) {
            final estado = _controlador.estadoDe(widget.perfil.id);
            final ocupado = _controlador.ocupado;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _ssid,
                  enabled: !ocupado,
                  decoration: const InputDecoration(labelText: 'Nome da Rede (SSID)', prefixIcon: Icon(Icons.wifi)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _senha,
                  enabled: !ocupado,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Senha do Wi-Fi', prefixIcon: Icon(Icons.lock)),
                ),
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  onPressed: ocupado ? null : _enviar,
                  icon: ocupado ? const _Girando() : const Icon(Icons.bluetooth),
                  label: const Text('Enviar para o vaso'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 45),
                  ),
                ),
                const SizedBox(height: 12),
                AndamentoBle(estado: estado),
                ..._botoesDaFalha(estado, ocupado),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _botoesDaFalha(EstadoBle estado, bool ocupado) {
    final resultado = estado.resultado;
    if (resultado == null ||
        resultado == ResultadoBle.sucesso ||
        resultado == ResultadoBle.enviadoSemConfirmacao ||
        resultado == ResultadoBle.semBluetooth) {
      return const [];
    }
    final ligar = resultado == ResultadoBle.bluetoothDesligado && _controlador.podeLigarBluetooth;
    final configuracoes = resultado == ResultadoBle.permissaoNegada || estado.semLocalizacao;
    return [
      const SizedBox(height: 8),
      if (ligar)
        FilledButton.icon(
          onPressed: ocupado ? null : () => _controlador.ligarBluetooth(widget.perfil),
          icon: const Icon(Icons.bluetooth),
          label: const Text('Ligar Bluetooth'),
        ),
      if (configuracoes)
        FilledButton.icon(
          onPressed: _controlador.abrirConfiguracoes,
          icon: const Icon(Icons.settings),
          label: const Text('Abrir configurações'),
        ),
      OutlinedButton.icon(
        onPressed: ocupado ? null : _enviar,
        icon: const Icon(Icons.refresh),
        label: const Text('Tentar de novo'),
      ),
    ];
  }
}

/// O andamento de UM aparelho. Uma tela com mais de um ESP mostra um destes para cada um.
class AndamentoBle extends StatelessWidget {
  final EstadoBle estado;
  const AndamentoBle({super.key, required this.estado});

  @override
  Widget build(BuildContext context) {
    final etapa = estado.etapa;
    final resultado = estado.resultado;
    if (etapa == EtapaBle.ocioso) {
      return const _Passo(_Marca.desligado, msgDesconectado);
    }

    /// Um passo visível a partir de [inicio]: em andamento, concluído ou onde o fluxo parou.
    Widget passo(EtapaBle inicio,
        {required bool concluido, required String fazendo, required String feito, required String parou}) {
      if (concluido) return _Passo(_Marca.feito, feito);
      if (resultado == null) return _Passo(_Marca.andando, fazendo);
      return _Passo(_Marca.parou, parou);
    }

    final respondeu = resultado == ResultadoBle.sucesso || resultado == ResultadoBle.falhaDoVaso;
    final enviou = etapa.index >= EtapaBle.aguardando.index ||
        resultado == ResultadoBle.enviadoSemConfirmacao;
    final nome = estado.nome ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        passo(EtapaBle.preparando,
            concluido: etapa.index > EtapaBle.preparando.index,
            fazendo: 'Verificando o Bluetooth…',
            feito: 'Bluetooth pronto',
            parou: 'Bluetooth'),
        if (etapa.index >= EtapaBle.procurando.index)
          passo(EtapaBle.procurando,
              concluido: etapa.index >= EtapaBle.encontrado.index,
              fazendo: 'Procurando o vaso…',
              feito: 'Encontrado: $nome',
              parou: 'Busca pelo vaso'),
        if (etapa.index >= EtapaBle.conectando.index)
          if (estado.ligado)
            _Conectado(nome)
          else
            passo(EtapaBle.conectando,
                concluido: etapa.index >= EtapaBle.conectado.index,
                fazendo: 'Conectando…',
                feito: mensagemConectadoAo(nome),
                parou: 'Conexão'),
        if (etapa.index >= EtapaBle.conectado.index)
          passo(EtapaBle.enviando,
              concluido: enviou,
              fazendo: etapa == EtapaBle.conectado ? 'Preparando o envio…' : 'Enviando o Wi-Fi…',
              feito: 'Wi-Fi enviado',
              parou: 'Envio do Wi-Fi'),
        if (etapa.index >= EtapaBle.aguardando.index)
          passo(EtapaBle.aguardando,
              concluido: respondeu,
              fazendo: estado.vasoConectandoAoWifi
                  ? 'Vaso conectando ao Wi-Fi…'
                  : 'Esperando a resposta do vaso…',
              feito: 'Vaso respondeu',
              parou: 'Resposta do vaso'),
        if (estado.respostasInesperadas.isNotEmpty) _RespostasInesperadas(estado.respostasInesperadas),
        if (resultado != null) _Resultado(estado),
        if (estado.desconectado) const _Passo(_Marca.desligado, msgDesconectado),
      ],
    );
  }
}

class _Girando extends StatelessWidget {
  const _Girando();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}

enum _Marca { andando, feito, parou, desligado }

class _Passo extends StatelessWidget {
  final _Marca marca;
  final String texto;
  const _Passo(this.marca, this.texto);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Center(
              child: switch (marca) {
                _Marca.andando => const _Girando(),
                _Marca.feito => const Icon(Icons.check, size: 20, color: Colors.green),
                _Marca.parou => Icon(Icons.close, size: 20, color: Colors.red[700]),
                _Marca.desligado => const Icon(Icons.bluetooth_disabled, size: 20, color: Colors.grey),
              },
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(texto)),
        ],
      ),
    );
  }
}

/// Destaque enquanto a conexão BLE está aberta.
class _Conectado extends StatelessWidget {
  final String nome;
  const _Conectado(this.nome);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.green[50],
        border: Border.all(color: Colors.green[700]!, width: 1.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.bluetooth_connected, color: Colors.green[700]),
          const SizedBox(width: 10),
          Expanded(
            child: Text(mensagemConectadoAo(nome),
                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green[900])),
          ),
        ],
      ),
    );
  }
}

class _RespostasInesperadas extends StatelessWidget {
  final List<String> respostas;
  const _RespostasInesperadas(this.respostas);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.amber[50], borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(msgRespostaInesperada, style: TextStyle(fontWeight: FontWeight.bold)),
          for (final r in respostas)
            SelectableText(r, style: const TextStyle(fontFamily: 'monospace')),
        ],
      ),
    );
  }
}

class _Resultado extends StatelessWidget {
  final EstadoBle estado;
  const _Resultado(this.estado);

  (String, String?) _textos() {
    String comDica(String texto) => estado.semLocalizacao ? '$texto\n$msgDicaLocalizacao' : texto;
    final depoisDoEnvio = estado.etapa.index >= EtapaBle.enviando.index;
    return switch (estado.resultado!) {
      ResultadoBle.sucesso => (msgWifiConectado, null),
      ResultadoBle.falhaDoVaso => ('O vaso não conectou ao Wi-Fi', estado.motivo),
      ResultadoBle.enviadoSemConfirmacao => (msgEnviadoSemConfirmacao, null),
      ResultadoBle.bluetoothDesligado => (msgBluetoothDesligado, msgComoLigarBluetooth),
      ResultadoBle.semBluetooth => (msgSemBluetooth, null),
      ResultadoBle.permissaoNegada => (msgPermissaoBluetooth, msgComoPermitir),
      ResultadoBle.naoEncontrado => (msgVasoNaoEncontrado, comDica(msgModoBle)),
      ResultadoBle.falhaNaBusca => (msgFalhaNaBusca, comDica(msgComoBuscar)),
      ResultadoBle.falhaAoConectar => (msgFalhaAoConectar, msgChegueMaisPerto),
      ResultadoBle.servicoAusente => (msgServicoAusente, null),
      ResultadoBle.falhaAoEnviar => (msgFalhaAoEnviar, msgChegueMaisPerto),
      ResultadoBle.semResposta => (msgSemRespostaDoVaso, msgNaoSeiSeSalvou),
      ResultadoBle.conexaoPerdida => (msgConexaoPerdida, depoisDoEnvio ? msgNaoSeiSeSalvou : msgChegueMaisPerto),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (titulo, detalhe) = _textos();
    final (cor, icone) = switch (estado.resultado!) {
      ResultadoBle.sucesso => (Colors.green, Icons.check_circle),
      ResultadoBle.enviadoSemConfirmacao => (Colors.blueGrey, Icons.info),
      _ => (Colors.red, Icons.error),
    };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cor[50], borderRadius: BorderRadius.circular(8)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icone, color: cor[700]),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titulo, style: TextStyle(fontWeight: FontWeight.bold, color: cor[900])),
                if (detalhe != null) Text(detalhe),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
