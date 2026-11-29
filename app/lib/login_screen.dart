import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'mensagens.dart';
import 'sessao.dart';

/// Entrar ou criar conta com e-mail e senha. Quem troca de tela depois é o AuthGate.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formulario = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _senha = TextEditingController();
  bool _cadastro = false;
  bool _carregando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _erro = avisoDeLogin; // ex.: sessão expirada
    avisoDeLogin = null;
  }

  @override
  void dispose() {
    _email.dispose();
    _senha.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    if (_carregando || !_formulario.currentState!.validate()) return;
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final auth = FirebaseAuth.instance;
      final email = _email.text.trim();
      if (_cadastro) {
        await auth.createUserWithEmailAndPassword(email: email, password: _senha.text);
      } else {
        await auth.signInWithEmailAndPassword(email: email, password: _senha.text);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) setState(() => _erro = mensagemErroAuth(e.code));
    } catch (_) {
      if (mounted) setState(() => _erro = mensagemErroAuth(''));
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  void _alternar() {
    setState(() {
      _cadastro = !_cadastro;
      _erro = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('GreenSync', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.green[700],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16.0),
          child: Card(
            elevation: 3,
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Form(
                key: _formulario,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_cadastro ? 'Criar conta' : 'Entrar',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _email,
                      enabled: !_carregando,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: 'E-mail', prefixIcon: Icon(Icons.email)),
                      validator: (v) => validarEmail(v ?? ''),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _senha,
                      enabled: !_carregando,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Senha', prefixIcon: Icon(Icons.lock)),
                      validator: (v) => validarSenha(v ?? '', cadastro: _cadastro),
                      onFieldSubmitted: (_) => _enviar(),
                    ),
                    if (_erro != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_erro!, style: TextStyle(color: Colors.orange[900])),
                      ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: _carregando ? null : _enviar,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green[600],
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 45),
                      ),
                      child: _carregando
                          ? const SizedBox(
                              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_cadastro ? 'Criar conta' : 'Entrar'),
                    ),
                    TextButton(
                      onPressed: _carregando ? null : _alternar,
                      child: Text(_cadastro ? 'Já tenho conta: entrar' : 'Não tenho conta: criar'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
