import 'package:flutter/material.dart';

import 'status_vaso.dart';

/// Verde: online. Laranja: dados desatualizados. Cinza: offline ou sem dados.
Color corDoStatus(StatusVaso status) {
  if (status.atual) return Colors.green;
  return status.estado == EstadoVaso.desatualizado ? Colors.orange : Colors.grey;
}
