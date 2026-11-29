// Sessão do usuário no Firebase Authentication. Nada aqui registra senha nem token.
import 'package:firebase_auth/firebase_auth.dart';

import 'mensagens.dart';

/// Aviso mostrado uma vez na tela de login (ex.: sessão expirada).
String? avisoDeLogin;

/// Códigos do Firebase que significam que a sessão acabou de vez.
const Set<String> codigosDeSessaoPerdida = {
  'user-token-expired',
  'invalid-user-token',
  'user-disabled',
  'user-not-found',
};

class SessaoInvalida implements Exception {
  const SessaoInvalida();
}

/// ID token do usuário logado (o Firebase renova sozinho quando preciso; [forcar] renova já).
/// null se ninguém estiver logado.
Future<String?> tokenDoFirebase({bool forcar = false}) async {
  final usuario = FirebaseAuth.instance.currentUser;
  if (usuario == null) return null;
  try {
    return await usuario.getIdToken(forcar);
  } on FirebaseAuthException catch (e) {
    if (codigosDeSessaoPerdida.contains(e.code)) throw const SessaoInvalida();
    rethrow;
  }
}

/// Sai da conta (o AuthGate leva à tela de login) e deixa o aviso do motivo.
Future<void> encerrarSessaoExpirada() async {
  avisoDeLogin = msgSessaoExpirada;
  await FirebaseAuth.instance.signOut();
}
