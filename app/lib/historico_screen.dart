import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

// --- NOVA TELA DE HISTÓRICO (ATUALIZADA COM OS 4 GRÁFICOS) ---
class HistoricoScreen extends StatelessWidget {
  final String deviceId;
  const HistoricoScreen({super.key, required this.deviceId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Histórico: $deviceId', style: const TextStyle(color: Colors.white)),
        backgroundColor: Colors.green[700],
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: StreamBuilder<QuerySnapshot>(
        // Lê os últimos 20 registos da subcoleção "historico"
        stream: FirebaseFirestore.instance
            .collection('devices')
            .doc(deviceId)
            .collection('historico')
            .orderBy('timestamp', descending: true)
            .limit(20) 
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(child: Text("Não consegui carregar o histórico"));
          }
          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return const Center(child: Text("Nenhum dado histórico encontrado."));
          }

          List<FlSpot> pontosTemperatura = [];
          List<FlSpot> pontosUmidadeAr = [];
          List<FlSpot> pontosUmidadeSolo = [];
          List<FlSpot> pontosPh = [];
          
          // A consulta vem do mais novo para o mais antigo; o gráfico vai do mais antigo ao mais novo.
          var docs = snapshot.data!.docs.reversed.toList();

          // Extrai os 4 parâmetros de cada documento
          for (int i = 0; i < docs.length; i++) {
            var dados = docs[i].data() as Map<String, dynamic>;
            
            double temp = (dados['temperatura_ar'] ?? 0).toDouble();
            double umidAr = (dados['umidade_ar'] ?? 0).toDouble();
            double umidSolo = (dados['umidade_solo'] ?? 0).toDouble();
            double ph = (dados['ph'] ?? 0).toDouble();
            
            pontosTemperatura.add(FlSpot(i.toDouble(), temp));
            pontosUmidadeAr.add(FlSpot(i.toDouble(), umidAr));
            pontosUmidadeSolo.add(FlSpot(i.toDouble(), umidSolo));
            pontosPh.add(FlSpot(i.toDouble(), ph));
          }

          return SingleChildScrollView( // Permite rolar a tela para ver todos os gráficos
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildGrafico("Temperatura do Ar (°C)", pontosTemperatura, Colors.orange),
                const SizedBox(height: 30),
                _buildGrafico("Umidade do Ar (%)", pontosUmidadeAr, Colors.blue),
                const SizedBox(height: 30),
                _buildGrafico("Umidade do Solo (%)", pontosUmidadeSolo, Colors.brown),
                const SizedBox(height: 30),
                _buildGrafico("Nível de pH", pontosPh, Colors.purple),
                const SizedBox(height: 20),
              ],
            ),
          );
        },
      ),
    );
  }

  // Função auxiliar para desenhar qualquer gráfico sem repetir código
  Widget _buildGrafico(String titulo, List<FlSpot> pontos, Color cor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(titulo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        SizedBox(
          height: 200, // Altura fixa para cada gráfico não ficar espremido
          child: LineChart(
            LineChartData(
              gridData: FlGridData(show: true),
              titlesData: FlTitlesData(
                rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
              borderData: FlBorderData(show: true, border: Border.all(color: Colors.grey.shade300)),
              lineBarsData: [
                LineChartBarData(
                  spots: pontos,
                  isCurved: true,
                  color: cor,
                  barWidth: 3,
                  dotData: FlDotData(show: true), // Mostra a bolinha do ponto exato
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}