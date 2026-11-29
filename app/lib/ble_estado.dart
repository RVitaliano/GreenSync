// Estado da configuração por BLE, sem Flutter nem Bluetooth (fácil de testar).
// O estado é guardado POR APARELHO: para incluir outro ESP no futuro, acrescente um PerfilBle.

import 'dart:convert';

/// Um aparelho que o app sabe configurar por BLE.
class PerfilBle {
  /// Chave do estado deste aparelho dentro do app.
  final String id;

  /// Nome que o ESP anuncia no Bluetooth.
  final String nomeAnunciado;
  final String servicoUuid;
  final String caracteristicaUuid;

  const PerfilBle({
    required this.id,
    required this.nomeAnunciado,
    required this.servicoUuid,
    required this.caracteristicaUuid,
  });
}

/// ESP32-WROOM (o vaso). Hoje é o único aparelho com BLE.
const PerfilBle perfilVaso = PerfilBle(
  id: 'vaso',
  nomeAnunciado: 'GreenSync_BLE',
  servicoUuid: '4fafc201-1fb5-459e-8fcc-c5c9c331914b',
  caracteristicaUuid: 'beb5483e-36e1-4688-b7f5-ea07361b26a8',
);

/// Passos do fluxo, na ordem em que acontecem (a ordem do enum é usada para comparar).
enum EtapaBle { ocioso, preparando, procurando, encontrado, conectando, conectado, enviando, aguardando }

/// Como o envio terminou.
enum ResultadoBle {
  sucesso,
  falhaDoVaso,
  enviadoSemConfirmacao,
  bluetoothDesligado,
  semBluetooth,
  permissaoNegada,
  naoEncontrado,
  falhaNaBusca,
  falhaAoConectar,
  servicoAusente,
  falhaAoEnviar,
  semResposta,
  conexaoPerdida,
}

class EstadoBle {
  /// Passo mais avançado a que o fluxo chegou.
  final EtapaBle etapa;

  /// null enquanto não há resultado.
  final ResultadoBle? resultado;

  /// Nome anunciado pelo aparelho encontrado.
  final String? nome;

  /// Motivo informado pelo vaso, já em português.
  final String? motivo;

  /// O vaso avisou "conectando" (ao Wi-Fi).
  final bool vasoConectandoAoWifi;

  /// A conexão BLE está aberta agora.
  final bool ligado;

  /// A conexão BLE chegou a abrir e já foi encerrada.
  final bool desconectado;

  /// Textos recebidos que não fazem parte do protocolo, como vieram.
  final List<String> respostasInesperadas;

  /// Dica extra para a falha (ex.: localização no Android antigo).
  final bool semLocalizacao;

  const EstadoBle({
    this.etapa = EtapaBle.ocioso,
    this.resultado,
    this.nome,
    this.motivo,
    this.vasoConectandoAoWifi = false,
    this.ligado = false,
    this.desconectado = false,
    this.respostasInesperadas = const [],
    this.semLocalizacao = false,
  });

  EstadoBle copiar({
    EtapaBle? etapa,
    ResultadoBle? resultado,
    String? nome,
    String? motivo,
    bool? vasoConectandoAoWifi,
    bool? ligado,
    bool? desconectado,
    List<String>? respostasInesperadas,
    bool? semLocalizacao,
  }) {
    return EstadoBle(
      etapa: etapa ?? this.etapa,
      resultado: resultado ?? this.resultado,
      nome: nome ?? this.nome,
      motivo: motivo ?? this.motivo,
      vasoConectandoAoWifi: vasoConectandoAoWifi ?? this.vasoConectandoAoWifi,
      ligado: ligado ?? this.ligado,
      desconectado: desconectado ?? this.desconectado,
      respostasInesperadas: respostasInesperadas ?? this.respostasInesperadas,
      semLocalizacao: semLocalizacao ?? this.semLocalizacao,
    );
  }
}

/// Respostas do protocolo (as mesmas de `interpretarNotificacaoWifi`).
const Set<String> respostasDoProtocolo = {'conectando', 'ok', 'erro:senha', 'erro:rede', 'erro:timeout'};

bool respostaDoProtocolo(String texto) => respostasDoProtocolo.contains(texto.trim().toLowerCase());

const int _maximoDoTextoCru = 120;

/// O que chegou do vaso, para mostrar na tela como veio: caracteres invisíveis aparecem como
/// \n, \r, \t ou \xNN, e bytes que não são texto aparecem também em hexadecimal.
String textoCru(List<int> bytes) {
  if (bytes.isEmpty) return '(vazio)';
  final texto = utf8.decode(bytes, allowMalformed: true);
  final saida = StringBuffer();
  for (final c in texto.runes) {
    if (c == 0x0A) {
      saida.write(r'\n');
    } else if (c == 0x0D) {
      saida.write(r'\r');
    } else if (c == 0x09) {
      saida.write(r'\t');
    } else if (c < 0x20 || (c >= 0x7F && c <= 0x9F)) {
      saida.write('\\x${c.toRadixString(16).padLeft(2, '0')}');
    } else {
      saida.writeCharCode(c);
    }
  }
  var visivel = saida.toString();
  if (visivel.length > _maximoDoTextoCru) visivel = '${visivel.substring(0, _maximoDoTextoCru)}…';
  if (texto.contains('�')) {
    final hex = bytes.take(40).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');
    visivel = '$visivel [bytes: $hex${bytes.length > 40 ? ' …' : ''}]';
  }
  return visivel;
}
