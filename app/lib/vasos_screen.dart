import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'adicionar_vaso_screen.dart';
import 'painel_screen.dart';
import 'status_cor.dart';
import 'status_vaso.dart';
import 'util_firestore.dart';

/// Lista em tempo real dos vasos do usuário (devices com ownerUid igual ao uid).
class VasosScreen extends StatefulWidget {
  final String uid;
  const VasosScreen({super.key, required this.uid});

  @override
  State<VasosScreen> createState() => _VasosScreenState();
}

class _VasosScreenState extends State<VasosScreen> {
  // Sem o filtro por ownerUid as regras do Firestore negam a consulta inteira.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _vasos = FirebaseFirestore.instance
      .collection('devices')
      .where('ownerUid', isEqualTo: widget.uid)
      .snapshots();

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

  void _adicionar() {
    Navigator.push(context, MaterialPageRoute(builder: (context) => const AdicionarVasoScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Meus vasos', style: TextStyle(color: Colors.white)),
        backgroundColor: Colors.green[700],
        actions: [
          IconButton(
            tooltip: 'Sair',
            icon: const Icon(Icons.logout, color: Colors.white),
            onPressed: () => FirebaseAuth.instance.signOut(),
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _vasos,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Não consegui carregar seus vasos.'));
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());

          final vasos = snapshot.data!.docs.toList()..sort((a, b) => a.id.compareTo(b.id));
          if (vasos.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.local_florist, size: 48, color: Colors.grey),
                    const SizedBox(height: 12),
                    const Text('Você ainda não tem vasos.'),
                    const SizedBox(height: 20),
                    _botaoAdicionar(),
                  ],
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.all(16.0),
            children: [
              for (final vaso in vasos) _cartao(vaso.id, vaso.data()),
              const SizedBox(height: 12),
              _botaoAdicionar(),
            ],
          );
        },
      ),
    );
  }

  Widget _botaoAdicionar() {
    return ElevatedButton.icon(
      onPressed: _adicionar,
      icon: const Icon(Icons.add),
      label: const Text('Adicionar vaso'),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.green[600],
        foregroundColor: Colors.white,
        minimumSize: const Size(double.infinity, 45),
      ),
    );
  }

  Widget _cartao(String id, Map<String, dynamic> dados) {
    final leitura = dados['leitura_atual'];
    final status = calcularStatusVaso(
      status: dados['status'] is String ? dados['status'] as String : null,
      atualizadoEm: paraData(leitura is Map ? leitura['updated_at'] : null),
      agora: DateTime.now(),
    );
    final nome = dados['nome'] is String && (dados['nome'] as String).trim().isNotEmpty
        ? (dados['nome'] as String).trim()
        : id;
    final cor = corDoStatus(status);
    return Card(
      elevation: 2,
      child: ListTile(
        leading: Icon(Icons.local_florist, color: cor),
        title: Text(nome, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(nome == id ? status.rotulo : '$id · ${status.rotulo}',
            style: TextStyle(color: cor)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => PainelScreen(deviceId: id)),
        ),
      ),
    );
  }
}
