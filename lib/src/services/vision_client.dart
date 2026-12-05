import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/detected_item.dart';

/// Error de la función de análisis. [codigo] es el valor que devuelve el servidor
/// (imagen_grande, limite, ia_no_disponible, respuesta_invalida, entrada_invalida, red).
class VisionException implements Exception {
  const VisionException(this.codigo);
  final String codigo;

  @override
  String toString() => 'VisionException($codigo)';
}

/// Resultado de analizar una foto.
class VisionResult {
  const VisionResult({required this.items, required this.warnings});
  final List<DetectedItem> items;
  final List<String> warnings;
}

/// Llama a la Edge Function `analizar-nevera` de Supabase.
class VisionClient {
  VisionClient({
    required this.baseUrl,
    required this.anonKey,
    required this.deviceId,
    http.Client? client,
    this.timeout = const Duration(seconds: 40),
  }) : _client = client ?? http.Client();

  /// Ej: https://xxxx.supabase.co/functions/v1
  final String baseUrl;
  final String anonKey;
  final String deviceId;
  final Duration timeout;
  final http.Client _client;

  /// [base64]: foto ya preparada (JPEG ≤ 400 KB). [indice] es 0-based.
  Future<VisionResult> analyze({
    required String base64,
    required String location,
    required int indice,
    required int total,
  }) async {
    final uri = Uri.parse('$baseUrl/analizar-nevera');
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
              'imageBase64': base64,
              'location': location,
              'photoIndex': indice,
              'photoTotal': total,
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

    final items = ((cuerpo['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => _aDetectado(m.cast<String, Object?>(), indice))
        .whereType<DetectedItem>()
        .toList();
    final avisos = ((cuerpo['warnings'] as List?) ?? const []).whereType<String>().toList();
    return VisionResult(items: items, warnings: avisos);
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

  static String? _textoOpcional(Object? valor) {
    if (valor is! String) return null;
    final limpio = valor.trim();
    return limpio.isEmpty ? null : limpio;
  }

  DetectedItem? _aDetectado(Map<String, Object?> m, int indice) {
    final nombre = m['name'];
    final confianza = m['confidence'];
    if (nombre is! String || nombre.trim().isEmpty || confianza is! num) return null;
    return DetectedItem(
      name: nombre.trim(),
      category: (m['category'] as String?) ?? 'otros',
      stock: (m['stock'] as String?) ?? 'medio',
      confidence: confianza.toDouble().clamp(0.0, 1.0),
      quantity: m['quantity'] is int ? m['quantity'] as int : null,
      unit: m['unit'] as String?,
      brand: _textoOpcional(m['brand']),
      detail: _textoOpcional(m['detail']),
      photoIndexes: [indice],
    );
  }
}
