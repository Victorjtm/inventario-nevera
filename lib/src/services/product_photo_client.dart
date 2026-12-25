import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/inventory_item.dart';
import '../models/product_reading.dart';
import 'vision_client.dart' show VisionException;

/// Llama a la Edge Function `leer-producto`: lee la foto de un producto comprado y dice a
/// cuál de los de Mi nevera corresponde.
class ProductPhotoClient {
  ProductPhotoClient({
    required this.baseUrl,
    required this.anonKey,
    required this.deviceId,
    http.Client? client,
    this.timeout = const Duration(seconds: 75),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String anonKey;
  final String deviceId;
  final Duration timeout;
  final http.Client _client;

  /// Productos de Mi nevera que admite el servidor.
  static const int maxProductos = 400;

  /// [foto]: JPEG reducido en base64. De [productos] solo se envían nombre y marca, con un id corto.
  Future<ProductReading> read({required String foto, List<InventoryItem> productos = const []}) async {
    final enviados = productos.take(maxProductos).toList();
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$baseUrl/leer-producto'),
            headers: {
              'Content-Type': 'application/json',
              'apikey': anonKey,
              'Authorization': 'Bearer $anonKey',
            },
            body: jsonEncode({
              'imageBase64': foto,
              'deviceId': deviceId,
              'productos': [
                for (final (i, p) in enviados.indexed)
                  {
                    'id': 'p$i',
                    'nombre': [p.displayName, ?p.detail].join(' '),
                    'marca': p.brand,
                  },
              ],
            }),
          )
          .timeout(timeout);
    } catch (_) {
      throw const VisionException('red');
    }

    Map<String, Object?>? cuerpo;
    try {
      cuerpo = (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, Object?>();
    } catch (_) {
      cuerpo = null;
    }
    if (res.statusCode != 200) {
      final codigo = cuerpo?['error'];
      throw VisionException(codigo is String ? codigo : 'http_${res.statusCode}');
    }
    if (cuerpo == null) throw const VisionException('respuesta_invalida');
    final claves = {for (final (i, p) in enviados.indexed) 'p$i': p.key};
    return ProductReading.fromJson({...cuerpo, 'claveProducto': claves[cuerpo['idProducto']]});
  }
}
