import 'dart:convert';

import 'package:http/http.dart' as http;

/// Error al hablar con la casa. [codigo]: el del servidor, o 'red' sin conexión.
class CasaException implements Exception {
  const CasaException(this.codigo);

  final String codigo;

  /// Este móvil ya no está en la casa (se ha quitado o la casa se ha borrado).
  bool get fuera => codigo == 'fuera';

  String get mensaje => switch (codigo) {
        'red' => 'Sin conexión. Revisa internet y reintenta.',
        'codigo_invalido' => 'Ese código no vale. Revisa que esté bien escrito o pide uno nuevo.',
        'limite' => 'Demasiados intentos hoy. Prueba mañana.',
        'sin_permiso' => 'Solo puede hacerlo quien creó la casa.',
        'fuera' => 'Este móvil ya no está en la casa.',
        'lleno' => 'No caben más fotos en la casa.',
        _ => 'No se ha podido hacer. Reintenta.',
      };

  @override
  String toString() => 'CasaException($codigo)';
}

/// Llama a la Edge Function `hogar`: la casa compartida entre varios móviles.
class CasaClient {
  CasaClient({
    required this.baseUrl,
    required this.anonKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String anonKey;
  final Duration timeout;
  final http.Client _client;

  Future<Map<String, Object?>> llamar(String accion, [Map<String, Object?> datos = const {}]) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$baseUrl/hogar'),
            headers: {
              'Content-Type': 'application/json',
              'apikey': anonKey,
              'Authorization': 'Bearer $anonKey',
            },
            body: jsonEncode({...datos, 'accion': accion}),
          )
          // Una foto tarda más con mala cobertura.
          .timeout(accion.startsWith('foto') ? timeout * 3 : timeout);
    } catch (_) {
      throw const CasaException('red');
    }
    Map<String, Object?>? cuerpo;
    try {
      cuerpo = (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, Object?>();
    } catch (_) {
      cuerpo = null;
    }
    // Un 401 sin nuestro código viene de la puerta de Supabase, no de la casa: no es estar fuera.
    if (res.statusCode != 200) {
      final codigo = cuerpo?['error'];
      throw CasaException(codigo is String ? codigo : 'http_${res.statusCode}');
    }
    return cuerpo ?? (throw const CasaException('respuesta_invalida'));
  }
}
