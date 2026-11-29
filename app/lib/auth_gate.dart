import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'login_screen.dart';
import 'vasos_screen.dart';

/// Decide a primeira tela pelo login: sem usuário, o login; com usuário, a lista de vasos.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Stream<User?> _usuario = FirebaseAuth.instance.authStateChanges();
  StreamSubscription<User?>? _trocas;
  String? _uid;

  @override
  void initState() {
    super.initState();
    // Saiu ou trocou de conta: fecha as telas abertas por cima (painel, histórico...), que
    // são do usuário anterior e continuariam ouvindo o Firestore.
    _trocas = FirebaseAuth.instance.authStateChanges().listen((usuario) {
      if (!mounted) return;
      if (_uid != null && usuario?.uid != _uid) {
        Navigator.of(context).popUntil((rota) => rota.isFirst);
      }
      _uid = usuario?.uid;
    });
  }

  @override
  void dispose() {
    _trocas?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: _usuario,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final usuario = snapshot.data;
        if (usuario == null) return const LoginScreen();
        // A chave pelo uid recria a lista (e o listener) quando a conta muda.
        return VasosScreen(key: ValueKey(usuario.uid), uid: usuario.uid);
      },
    );
  }
}
