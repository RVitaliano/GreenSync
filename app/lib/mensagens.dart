// Frases mostradas ao usuário. Funções puras (sem Flutter nem rede), fáceis de testar.

const String msgBackendNaoConfigurado = 'Backend não configurado';
const String msgSemServidor = 'Não consegui falar com o servidor, tente de novo';

String _minusculas(String? s) => (s ?? '').toLowerCase();

bool _incerto(String? motivo) => _minusculas(motivo).contains('não tenho certeza');

// ------------------------------------------------------------------ rega ----

String mensagemRegaAgendada(int segundos) =>
    'Regando por $segundos ${segundos == 1 ? 'segundo' : 'segundos'}…';

/// Frase para o `motivo` de uma rega recusada (código curto do backend).
String mensagemRecusaRega(String? motivo) {
  switch (motivo) {
    case 'sem_dados':
      return 'Não consegui confirmar o estado do vaso agora';
    case 'offline':
      return 'O vaso está offline';
    case 'solo_encharcado':
      return 'O solo já está úmido';
    case 'bomba_ligada':
      return 'A bomba já está ligada';
    case 'intervalo':
      return 'Aguarde alguns minutos para regar de novo';
    case 'duracao_grande':
    case 'duracao_invalida':
      return 'Duração inválida';
    default:
      return 'Não foi possível regar agora';
  }
}

/// Frase para uma rega que falhou na hora de executar (`motivo` é texto livre).
String mensagemFalhaRega(String? motivo) {
  if (_incerto(motivo)) {
    return 'A rega pode ter acontecido: aguarde alguns minutos antes de tentar de novo';
  }
  return 'Não foi possível regar agora';
}

// -------------------------------------------------------------------- http ----

/// Frase para respostas HTTP que não são 200.
String mensagemErroHttp(int status) {
  switch (status) {
    case 401:
      return 'Chave de acesso inválida';
    case 422:
      return 'Pedido inválido';
    case 429:
      return 'Muitas tentativas';
    default: // 502, 503 e qualquer outro erro do servidor
      return msgSemServidor;
  }
}

// --------------------------------------------- estado do OTA (só informativo) ----

/// Texto do estado da atualização automática (`devices/{id}.ota.estado`), só para mostrar.
/// O app não pede nem controla atualização: o backend atualiza os vasos sozinho.
/// [emAndamento] = a atualização ainda está andando (não ficou parada além do prazo);
/// [versao] = versão instalada, usada no "ok". Vazio se não houver nada a mostrar.
String textoEstadoOta(String? estado, {bool emAndamento = true, String? versao}) {
  switch (estado) {
    case 'solicitada':
    case 'baixando':
    case 'aplicando':
      return emAndamento ? 'Atualizando o vaso...' : '';
    case 'ok':
      return (versao == null || versao.isEmpty)
          ? 'Vaso atualizado'
          : 'Vaso atualizado (versão $versao)';
    case 'falhou':
      return 'A atualização falhou, o vaso continua na versão anterior';
    case 'revertido':
      return 'Vaso voltou para a versão anterior';
    default:
      return '';
  }
}

// ------------------------------------------------- Wi-Fi pelo BLE (resposta) ----

const String msgVasoNaoEncontrado =
    'Vaso não encontrado. Ele está ligado e longe do Wi-Fi conhecido?';
const String msgSemRespostaDoVaso = 'Sem resposta do vaso';
const String msgEnviadoSemConfirmacao = 'Enviado (o vaso não confirma)';
const String msgPermissaoBluetooth = 'Permita o Bluetooth para configurar o vaso';
const String msgComoPermitir =
    'Nas configurações do app, libere "Dispositivos por perto" (no Android 11 ou anterior, "Localização").';
const String msgBluetoothDesligado = 'O Bluetooth está desligado';
const String msgComoLigarBluetooth = 'Ligue o Bluetooth para configurar o vaso.';
const String msgBluetoothLigado = 'Bluetooth ligado. Toque em "Enviar para o vaso".';
const String msgNaoLigouBluetooth = 'Não consegui ligar. Ligue o Bluetooth nas configurações do celular.';
const String msgNaoAbriuConfiguracoes = 'Não consegui abrir as configurações. Abra pelo menu do celular.';
const String msgSemBluetooth = 'Este celular não tem Bluetooth disponível';
const String msgModoBle =
    'O vaso só aparece quando não tem rede salva ou depois de 4 falhas seguidas de Wi-Fi.';
const String msgDicaLocalizacao =
    'No Android 11 ou anterior, a busca também precisa da permissão de localização.';
const String msgFalhaNaBusca = 'Não consegui procurar o vaso';
const String msgComoBuscar = 'Confira se o Bluetooth e a localização do celular estão ligados.';
const String msgFalhaAoConectar = 'Não consegui conectar ao vaso';
const String msgChegueMaisPerto = 'Chegue mais perto do vaso e tente de novo.';
const String msgServicoAusente = 'O aparelho não tem o serviço de Wi-Fi esperado';
const String msgFalhaAoEnviar = 'Não consegui enviar o Wi-Fi ao vaso';
const String msgConexaoPerdida = 'Conexão perdida';
const String msgNaoSeiSeSalvou =
    'Não sei se o vaso salvou a rede. Confira se ele aparece online no painel.';
const String msgRespostaInesperada = 'Resposta inesperada do vaso';
const String msgWifiConectado = 'Conectado ao Wi-Fi!';
const String msgDesconectado = 'Desconectado';

String mensagemConectadoAo(String nome) => 'Conectado ao $nome';

/// Confere o SSID e a senha antes de enviar ao vaso. Devolve null se estiver ok, ou a mensagem.
/// O vaso recebe "ssid,senha", então o SSID não pode ter vírgula; a senha pode.
String? validarCredenciaisWifi(String ssid, String senha) {
  if (ssid.isEmpty || senha.isEmpty) return 'Preencha o SSID e a Senha!';
  if (ssid.contains(',')) return 'O nome da rede não pode ter vírgula';
  return null;
}

/// O que uma notificação do vaso (texto UTF-8) significa para a tela.
class NotificacaoWifi {
  final String status;

  /// true = é o resultado final (a espera termina).
  final bool terminal;

  /// true = conectou ao Wi-Fi.
  final bool sucesso;

  const NotificacaoWifi(this.status, {required this.terminal, required this.sucesso});
}

/// Interpreta "conectando", "ok" e "erro:*". Devolve null para texto desconhecido, que não encerra
/// a espera. O que não é do protocolo também aparece na tela como veio (ver `textoCru`).
NotificacaoWifi? interpretarNotificacaoWifi(String texto) {
  final t = texto.trim().toLowerCase();
  if (t == 'conectando') {
    return const NotificacaoWifi('Vaso conectando ao Wi-Fi…', terminal: false, sucesso: false);
  }
  if (t == 'ok') {
    return const NotificacaoWifi(msgWifiConectado, terminal: true, sucesso: true);
  }
  if (t.startsWith('erro:')) {
    switch (t) {
      case 'erro:senha':
        return const NotificacaoWifi('Senha incorreta', terminal: true, sucesso: false);
      case 'erro:rede':
        return const NotificacaoWifi('Rede não encontrada', terminal: true, sucesso: false);
      case 'erro:timeout':
        return const NotificacaoWifi('Não consegui conectar a tempo', terminal: true, sucesso: false);
      default:
        return const NotificacaoWifi('Não foi possível conectar', terminal: true, sucesso: false);
    }
  }
  return null;
}

// ------------------------------------------------------------------ login ----

const String msgFacaLogin = 'Entre na sua conta para continuar';
const String msgSessaoExpirada = 'Sua sessão expirou. Entre de novo.';

/// Frase para o código de erro do Firebase Authentication.
String mensagemErroAuth(String codigo) {
  switch (codigo) {
    case 'email-already-in-use':
      return 'Este e-mail já tem uma conta. Use "Entrar".';
    case 'weak-password':
      return 'Senha fraca: use pelo menos 6 caracteres.';
    case 'wrong-password':
    case 'invalid-credential':
    case 'INVALID_LOGIN_CREDENTIALS':
      return 'E-mail ou senha incorretos.';
    case 'user-not-found':
      return 'Não encontrei uma conta com este e-mail.';
    case 'invalid-email':
      return 'E-mail inválido.';
    case 'user-disabled':
      return 'Esta conta foi desativada.';
    case 'too-many-requests':
      return 'Muitas tentativas. Aguarde um pouco e tente de novo.';
    case 'network-request-failed':
      return 'Sem conexão com a internet. Verifique a rede.';
    case 'operation-not-allowed':
      return 'O login por e-mail e senha não está ativado.';
    default:
      return 'Não consegui entrar agora. Tente de novo.';
  }
}

String? validarEmail(String email) {
  final e = email.trim();
  if (e.isEmpty) return 'Informe o e-mail';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return 'E-mail inválido';
  return null;
}

/// No cadastro, o Firebase exige pelo menos 6 caracteres.
String? validarSenha(String senha, {required bool cadastro}) {
  if (senha.isEmpty) return 'Informe a senha';
  if (cadastro && senha.length < 6) return 'A senha precisa de pelo menos 6 caracteres';
  return null;
}

// ------------------------------------------------------- vasos e vínculo ----

const String msgVasoNaoEhSeu = 'Este vaso não é seu';
const String msgVasoInexistente = 'Vaso não encontrado';
const String msgSemAcessoAoVaso = 'Você não tem acesso a este vaso';
const String msgVasoAdicionado = 'Vaso adicionado!';
const String msgVasoJaSeu = 'Este vaso já está na sua lista';
const String msgCodigoInvalido = 'Código ou vaso inválido. Confira e tente de novo.';
const String msgDadosVinculo = 'Confira o id do vaso e o código.';
const String msgVinculoIndisponivel =
    'Não consegui adicionar o vaso agora. Tente de novo em instantes.';

/// Aceita minúsculas, espaços e hífen: "abcd-2345" vira "ABCD2345".
String normalizarCodigoVinculo(String digitado) =>
    digitado.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();

/// Mesma regra do backend: letras, números, "-" e "_", até 64 caracteres.
String? validarIdVaso(String id) {
  final v = id.trim();
  if (v.isEmpty) return 'Informe o id do vaso';
  if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v)) {
    return 'Use só letras, números, "-" e "_"';
  }
  return null;
}

String? validarCodigoVinculo(String digitado) {
  final c = normalizarCodigoVinculo(digitado);
  if (c.isEmpty) return 'Informe o código do vaso';
  if (c.length > 32) return 'Código longo demais';
  return null;
}

/// "45 segundos", "1 minuto", "5 minutos" (minutos arredondados para cima).
String descreverEspera(int segundos) {
  if (segundos < 60) return '$segundos ${segundos == 1 ? 'segundo' : 'segundos'}';
  final minutos = (segundos / 60).ceil();
  return '$minutos ${minutos == 1 ? 'minuto' : 'minutos'}';
}

/// [esperaS] vem do cabeçalho Retry-After (null se não veio).
String mensagemMuitasTentativas(int? esperaS) {
  if (esperaS == null || esperaS <= 0) {
    return 'Muitas tentativas. Aguarde alguns minutos e tente de novo.';
  }
  return 'Muitas tentativas. Tente de novo em ${descreverEspera(esperaS)}.';
}
