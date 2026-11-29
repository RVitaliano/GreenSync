import 'package:flutter/material.dart';

import 'api.dart';
import 'mensagens.dart';
import 'snack.dart';

/// Vincula um vaso à conta pelo id e pelo código (POST /dispositivos/vincular).
class AdicionarVasoScreen extends StatefulWidget {
  /// Só para testes; sem ele usa o backend configurado por --dart-define.
  final ApiGreenSync? api;

  const AdicionarVasoScreen({super.key, this.api});

  @override
  State<AdicionarVasoScreen> createState() => _AdicionarVasoScreenState();
}

class _AdicionarVasoScreenState extends State<AdicionarVasoScreen> {
  late final ApiGreenSync _api = widget.api ?? ApiGreenSync();
  final _formulario = GlobalKey<FormState>();
  final _id = TextEditingController();
  final _codigo = TextEditingController();
  bool _enviando = false;
  String? _erro;

  @override
  void dispose() {
    _id.dispose();
    _codigo.dispose();
    super.dispose();
  }

  Future<void> _adicionar() async {
    if (_enviando || !_formulario.currentState!.validate()) return;
    setState(() {
      _enviando = true;
      _erro = null;
    });
    final r = await _api.vincular(_id.text.trim(), normalizarCodigoVinculo(_codigo.text));
    if (!mounted) return;
    setState(() => _enviando = false);
    if (r.sessaoExpirada) return; // o AuthGate já está levando ao login
    if (r.sucesso) {
      mostrarSnack(context, r.mensagem, sucesso: true);
      Navigator.pop(context); // a lista se atualiza sozinha
      return;
    }
    setState(() => _erro = r.mensagem);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Adicionar vaso', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.green[700],
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: SingleChildScrollView(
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
                  const Text('Digite o id do vaso e o código que veio com ele.'),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _id,
                    enabled: !_enviando,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                        labelText: 'Id do vaso', hintText: 'vaso-01', prefixIcon: Icon(Icons.local_florist)),
                    validator: (v) => validarIdVaso(v ?? ''),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _codigo,
                    enabled: !_enviando,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                        labelText: 'Código do vaso', hintText: 'ABCD-2345', prefixIcon: Icon(Icons.key)),
                    validator: (v) => validarCodigoVinculo(v ?? ''),
                    onFieldSubmitted: (_) => _adicionar(),
                  ),
                  if (_erro != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_erro!, style: TextStyle(color: Colors.orange[900])),
                    ),
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    onPressed: _enviando ? null : _adicionar,
                    icon: _enviando
                        ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.add),
                    label: const Text('Adicionar'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green[600],
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 45),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
