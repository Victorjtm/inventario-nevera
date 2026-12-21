import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/inventory_item.dart';
import '../models/recipe.dart';
import '../utils/normalize_key.dart';
import 'vision_client.dart' show VisionException;

/// Qué se pide a la IA.
class RecipeRequest {
  const RecipeRequest({
    required this.modo,
    required this.comensales,
    required this.soloLoQueTengo,
    required this.inventario,
    required this.basicos,
    this.plato,
    this.utensilio,
  });

  /// Aparato con el que se quiere cocinar (p. ej. la olla GM). null = cocina normal.
  final String? utensilio;

  /// «proponer» (recetas con lo que hay), «tipos» (dos ligeras, dos equilibradas y dos
  /// contundentes, con sus calorías) o «plato» (una receta de un plato concreto).
  final String modo;
  final String? plato;
  final int comensales;
  final bool soloLoQueTengo;
  final List<RecipeInventoryEntry> inventario;
  final List<String> basicos;
}

/// Un producto que se envía a la IA: solo nombre genérico y familia (sin marca, cantidad ni fechas).
class RecipeInventoryEntry {
  const RecipeInventoryEntry({required this.nombre, required this.familia});

  final String nombre;
  final String familia;

  Map<String, Object?> toJson() => {'nombre': nombre, 'familia': familia};
}

/// Convierte la nevera en la lista que se envía: sin agotados, sin duplicados, máximo 150.
List<RecipeInventoryEntry> inventarioParaIA(List<InventoryItem> nevera) {
  final vistos = <String>{};
  final salida = <RecipeInventoryEntry>[];
  for (final p in nevera) {
    if (p.stock == 'agotado') continue;
    final nombre = nameKeyOf(p.key);
    if (nombre.isEmpty || !vistos.add(nombre)) continue;
    salida.add(RecipeInventoryEntry(nombre: nombre, familia: p.category));
    if (salida.length >= 150) break;
  }
  return salida;
}

/// Llama a la Edge Function `recetas` y devuelve las recetas (sin marcar «lo tienes»; eso lo hace RecipeRanker).
class RecipeClient {
  RecipeClient({
    required this.baseUrl,
    required this.anonKey,
    required this.deviceId,
    http.Client? client,
    // El servidor puede tardar hasta 105 s si el primer modelo va lento y pasa al de reserva.
    this.timeout = const Duration(seconds: 120),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String anonKey;
  final String deviceId;
  final Duration timeout;
  final http.Client _client;

  Future<List<Recipe>> buscar(RecipeRequest peticion) async {
    final uri = Uri.parse('$baseUrl/recetas');
    final http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'apikey': anonKey,
              'Authorization': 'Bearer $anonKey',
            },
            body: jsonEncode({
              'modo': peticion.modo,
              'plato': peticion.plato,
              'comensales': peticion.comensales,
              'soloLoQueTengo': peticion.soloLoQueTengo,
              'inventario': peticion.inventario.map((p) => p.toJson()).toList(),
              'basicos': peticion.basicos,
              'utensilio': peticion.utensilio,
              'deviceId': deviceId,
            }),
          )
          .timeout(timeout);
    } catch (_) {
      throw const VisionException('red');
    }

    final cuerpo = _decodificar(res.body);
    if (res.statusCode != 200) {
      final codigo = cuerpo?['error'];
      throw VisionException(codigo is String ? codigo : 'http_${res.statusCode}');
    }
    if (cuerpo == null) throw const VisionException('respuesta_invalida');

    final lista = (cuerpo['recetas'] as List?) ?? const [];
    final ahora = DateTime.now().toUtc().toIso8601String();
    var secuencia = 0;
    return [
      for (final r in lista.whereType<Map>())
        _aReceta(r.cast<String, Object?>(), peticion.modo, ahora, secuencia++, peticion.utensilio),
    ];
  }

  void close() => _client.close();

  Map<String, Object?>? _decodificar(String texto) {
    try {
      final v = jsonDecode(texto);
      return v is Map ? v.cast<String, Object?>() : null;
    } catch (_) {
      return null;
    }
  }

  Recipe _aReceta(Map<String, Object?> r, String modo, String ahora, int n, String? utensilio) {
    final ingredientes = ((r['ingredientes'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => RecipeIngredient.fromJson(m.cast<String, Object?>()))
        .toList();
    final pasos = ((r['pasos'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => RecipeStep.fromJson(m.cast<String, Object?>()))
        .toList();
    return Recipe(
      id: 'rec-${DateTime.now().microsecondsSinceEpoch}-$n',
      titulo: r['titulo']! as String,
      resumen: r['resumen']! as String,
      comensales: r['comensales']! as int,
      tiempoMinutos: r['tiempoMinutos'] as int?,
      dificultad: r['dificultad']! as String,
      origen: modo == 'plato' ? 'plato' : 'propuesta',
      ingredientes: ingredientes,
      pasos: pasos,
      createdAt: ahora,
      utensilio: utensilio,
      adaptadaUtensilio: utensilio != null && r['adaptadaUtensilio'] == true,
      notaUtensilio: r['notaUtensilio'] as String?,
      kcalRacion: (r['kcalRacion'] as num?)?.round(),
    );
  }
}
