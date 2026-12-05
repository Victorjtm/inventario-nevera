import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/models/detected_item.dart';
import 'package:inventario_nevera/src/services/reconcile_service.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:test/test.dart';

void main() {
  test('el cliente lee marca y detalle cuando vienen', () async {
    final c = VisionClient(
      baseUrl: 'https://ejemplo.test',
      anonKey: 'k',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((_) async => http.Response(
            jsonEncode({
              'items': [
                {
                  'name': 'bacon',
                  'brand': 'Campofrío',
                  'detail': 'tacos para guisar',
                  'category': 'carne_pescado',
                  'stock': 'medio',
                  'confidence': 0.9,
                },
              ],
              'warnings': [],
            }),
            200,
          )),
    );

    final r = await c.analyze(base64: 'AAAA', location: 'nevera', indice: 0, total: 1);

    expect(r.items.first.brand, 'Campofrío');
    expect(r.items.first.detail, 'tacos para guisar');
  });

  test('marca y detalle vacíos se leen como null', () async {
    final c = VisionClient(
      baseUrl: 'https://ejemplo.test',
      anonKey: 'k',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((_) async => http.Response(
            jsonEncode({
              'items': [
                {'name': 'queso', 'brand': '  ', 'detail': null, 'category': 'lacteos', 'stock': 'alto', 'confidence': 0.9},
              ],
              'warnings': [],
            }),
            200,
          )),
    );

    final r = await c.analyze(base64: 'AAAA', location: 'nevera', indice: 0, total: 1);

    expect(r.items.first.brand, isNull);
    expect(r.items.first.detail, isNull);
  });

  test('al unir fotos, la marca se conserva aunque la mejor detección no la tenga', () {
    const servicio = ReconcileService();
    final resultado = servicio.merge([
      [
        const DetectedItem(
          name: 'bacon',
          category: 'carne_pescado',
          stock: 'medio',
          confidence: 0.95,
          detail: 'tacos para guisar',
        ),
      ],
      [
        const DetectedItem(
          name: 'bacon',
          category: 'carne_pescado',
          stock: 'medio',
          confidence: 0.7,
          brand: 'Campofrío',
        ),
      ],
    ]);

    expect(resultado.length, 1);
    expect(resultado.first.brand, 'Campofrío');
    expect(resultado.first.detail, 'tacos para guisar');
  });
}
