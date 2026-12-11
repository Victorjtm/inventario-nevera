import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import 'vision_client.dart' show VisionException;

/// Llama a la Edge Function `leer-ticket`: extrae los artículos y precios de la foto
/// de un ticket y los relaciona con la lista de la compra y con los productos de Mi nevera.
class TicketClient {
  TicketClient({
    required this.baseUrl,
    required this.anonKey,
    required this.deviceId,
    http.Client? client,
    // El servidor reintenta con otros modelos si Gemini está saturado: hasta ~135 s.
    this.timeout = const Duration(seconds: 150),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final String anonKey;
  final String deviceId;
  final Duration timeout;
  final http.Client _client;

  /// Fotos que admite el servidor para un mismo ticket.
  static const int maxFotos = 6;

  /// Productos de Mi nevera que admite el servidor.
  static const int maxProductos = 400;

  /// [fotos]: las fotos del ticket ya preparadas (JPEG en base64), de arriba abajo.
  /// [lista]: productos de la lista de la compra con los que comparar; solo se envían
  /// su id y su nombre.
  /// [productos]: lo que hay en Mi nevera, para asignar cada línea a su producto aunque
  /// el ticket no traiga la marca. Solo se envían nombre y marca, con un id corto.
  Future<Ticket> read({
    required List<String> fotos,
    required List<ShoppingListItem> lista,
    List<InventoryItem> productos = const [],
  }) async {
    final uri = Uri.parse('$baseUrl/leer-ticket');
    // Id corto → clave del producto: las claves llevan espacios y barras, y no hace falta enviarlas.
    final enviados = productos.take(maxProductos).toList();
    final clavePorId = {for (var i = 0; i < enviados.length; i++) 'p$i': enviados[i].key};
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
              'imagesBase64': fotos,
              'deviceId': deviceId,
              'lista': [
                for (final p in lista.take(150)) {'id': p.id, 'nombre': p.displayName},
              ],
              'productos': [
                for (var i = 0; i < enviados.length; i++)
                  {
                    'id': 'p$i',
                    'nombre': [enviados[i].displayName, if (enviados[i].detail != null) enviados[i].detail].join(' '),
                    'marca': enviados[i].brand,
                  },
              ],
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

    final ids = lista.map((p) => p.id).toSet();
    final lineas = ((cuerpo['lineas'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => _aLinea(m.cast<String, Object?>(), ids, clavePorId))
        .whereType<TicketLine>()
        .toList();
    final comercio = cuerpo['comercio'];
    final fecha = cuerpo['fecha'];
    final total = cuerpo['total'];
    return Ticket(
      comercio: comercio is String && comercio.trim().isNotEmpty ? comercio.trim() : null,
      fecha: fecha is String ? fecha : null,
      total: total is num ? total.toDouble() : null,
      lineas: lineas,
      warnings: ((cuerpo['warnings'] as List?) ?? const []).whereType<String>().toList(),
    );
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

  TicketLine? _aLinea(Map<String, Object?> m, Set<String> ids, Map<String, String> clavePorId) {
    final nombre = m['nombre'];
    final importe = m['importe'];
    if (nombre is! String || nombre.trim().isEmpty || importe is! num) return null;
    final texto = m['texto'];
    final cantidad = m['cantidad'];
    final idLista = m['idLista'];
    final confianza = m['confianza'];
    // Un id que no es de la lista enviada no se acepta como relación.
    final relacionado = idLista is String && ids.contains(idLista) ? idLista : null;
    final idProducto = m['idProducto'];
    final claveProducto = idProducto is String ? clavePorId[idProducto] : null;
    final confianzaProducto = m['confianzaProducto'];
    final marca = m['marca'];
    final peso = m['pesoKg'];
    return TicketLine(
      texto: texto is String && texto.trim().isNotEmpty ? texto.trim() : nombre.trim(),
      nombre: nombre.trim(),
      categoria: (m['categoria'] as String?) ?? 'otros',
      cantidad: cantidad is int && cantidad >= 1 ? cantidad : 1,
      importe: importe.toDouble(),
      idLista: relacionado,
      confianza: relacionado != null && confianza is num ? confianza.toDouble().clamp(0.0, 1.0) : 0,
      marca: marca is String && marca.trim().isNotEmpty ? marca.trim() : null,
      pesoKg: peso is num && peso > 0 ? peso.toDouble() : null,
      claveProducto: claveProducto,
      confianzaProducto: claveProducto != null && confianzaProducto is num
          ? confianzaProducto.toDouble().clamp(0.0, 1.0)
          : 0,
    );
  }
}
