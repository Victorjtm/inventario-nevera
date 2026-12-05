import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:test/test.dart';

VisionClient _cliente(http.Response Function(http.Request) respuesta) => VisionClient(
      baseUrl: 'https://ejemplo.test/functions/v1',
      anonKey: 'clave-publica',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((req) async => respuesta(req)),
    );

Future<VisionResult> _analizar(VisionClient c) => c.analyze(
      base64: 'AAAA',
      location: 'nevera',
      indice: 1,
      total: 3,
    );

void main() {
  test('envía la foto con la clave pública y el dispositivo', () async {
    late http.Request enviada;
    final c = _cliente((req) {
      enviada = req;
      return http.Response(jsonEncode({'items': [], 'warnings': []}), 200);
    });

    await _analizar(c);

    expect(enviada.url.toString(), 'https://ejemplo.test/functions/v1/analizar-nevera');
    expect(enviada.headers['apikey'], 'clave-publica');
    expect(enviada.headers['Authorization'], 'Bearer clave-publica');
    final cuerpo = jsonDecode(enviada.body) as Map<String, dynamic>;
    expect(cuerpo['deviceId'], 'dispositivo-de-prueba');
    expect(cuerpo['photoIndex'], 1);
    expect(cuerpo['photoTotal'], 3);
    expect(cuerpo['location'], 'nevera');
  });

  test('convierte los items en DetectedItem con la foto de origen', () async {
    final c = _cliente((_) => http.Response(
          jsonEncode({
            'items': [
              {'name': 'Leche', 'category': 'lacteos', 'quantity': 2, 'unit': 'botella', 'stock': 'bajo', 'confidence': 0.9},
            ],
            'warnings': ['envases_opacos'],
          }),
          200,
        ));

    final r = await _analizar(c);

    expect(r.items.length, 1);
    expect(r.items.first.name, 'Leche');
    expect(r.items.first.quantity, 2);
    expect(r.items.first.photoIndexes, [1]);
    expect(r.warnings, ['envases_opacos']);
  });

  test('un error del servidor llega con su código', () async {
    final c = _cliente((_) => http.Response(jsonEncode({'error': 'limite'}), 429));

    expect(
      () => _analizar(c),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'limite')),
    );
  });

  test('una respuesta que no es JSON da respuesta_invalida', () async {
    final c = _cliente((_) => http.Response('<html>error</html>', 200));

    expect(
      () => _analizar(c),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'respuesta_invalida')),
    );
  });

  test('un fallo de red da el código red', () async {
    final c = _cliente((_) => throw http.ClientException('sin conexión'));

    expect(
      () => _analizar(c),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'red')),
    );
  });

  test('descarta items sin nombre o sin confianza', () async {
    final c = _cliente((_) => http.Response(
          jsonEncode({
            'items': [
              {'name': '', 'category': 'otros', 'stock': 'medio', 'confidence': 0.5},
              {'name': 'Pan', 'category': 'panaderia', 'stock': 'alto'},
              {'name': 'Huevos', 'category': 'huevos', 'stock': 'alto', 'confidence': 0.8},
            ],
            'warnings': [],
          }),
          200,
        ));

    final r = await _analizar(c);

    expect(r.items.map((i) => i.name), ['Huevos']);
  });
}
