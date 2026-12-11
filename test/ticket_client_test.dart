import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/models/shopping_list_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:test/test.dart';

TicketClient _cliente(http.Response Function(http.Request) respuesta) => TicketClient(
      baseUrl: 'https://ejemplo.test/functions/v1',
      anonKey: 'clave-publica',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((req) async => respuesta(req)),
    );

const _lista = [
  ShoppingListItem(
    id: 'sl-1',
    key: 'leche',
    displayName: 'Leche',
    category: 'lacteos',
    reason: 'manual',
    createdAt: '2026-12-05T10:00:00.000Z',
  ),
];

Future<Ticket> _leer(TicketClient c) => c.read(fotos: const ['AAAA', 'BBBB'], lista: _lista);

void main() {
  test('envía las fotos, el dispositivo y solo id y nombre de la lista', () async {
    late http.Request enviada;
    final c = _cliente((req) {
      enviada = req;
      return http.Response(jsonEncode({'lineas': [], 'warnings': []}), 200);
    });

    await _leer(c);

    expect(enviada.url.toString(), 'https://ejemplo.test/functions/v1/leer-ticket');
    expect(enviada.headers['apikey'], 'clave-publica');
    final cuerpo = jsonDecode(enviada.body) as Map<String, dynamic>;
    expect(cuerpo['deviceId'], 'dispositivo-de-prueba');
    expect(cuerpo['imagesBase64'], ['AAAA', 'BBBB']);
    expect(cuerpo['lista'], [
      {'id': 'sl-1', 'nombre': 'Leche'},
    ]);
  });

  test('convierte la respuesta en un ticket con sus líneas', () async {
    final c = _cliente((_) => http.Response(
          jsonEncode({
            'comercio': 'MERCADONA',
            'fecha': '2026-12-05',
            'total': 7.5,
            'lineas': [
              {'texto': 'LECHE SEMI 6L', 'nombre': 'leche semidesnatada', 'categoria': 'lacteos', 'cantidad': 1, 'importe': 5.1, 'idLista': 'sl-1', 'confianza': 0.95},
              {'texto': '2 YOGUR NATURAL', 'nombre': 'yogur natural', 'categoria': 'lacteos', 'cantidad': 2, 'importe': 2.4, 'idLista': null, 'confianza': 0},
            ],
            'warnings': ['ticket_parcial'],
          }),
          200,
        ));

    final t = await _leer(c);

    expect(t.comercio, 'MERCADONA');
    expect(t.total, 7.5);
    expect(t.sumaLineas, closeTo(7.5, 0.001));
    expect(t.lineas.first.idLista, 'sl-1');
    expect(t.lineas.first.relacionDudosa, isFalse);
    expect(t.lineas[1].idLista, isNull);
    expect(t.lineas[1].precioUnidad, closeTo(1.2, 0.001));
    expect(t.warnings, ['ticket_parcial']);
  });

  test('no acepta una relación con un id que no se envió', () async {
    final c = _cliente((_) => http.Response(
          jsonEncode({
            'lineas': [
              {'texto': 'PAN', 'nombre': 'pan', 'categoria': 'panaderia', 'cantidad': 1, 'importe': 1, 'idLista': 'otro', 'confianza': 0.9},
            ],
          }),
          200,
        ));

    final t = await _leer(c);

    expect(t.lineas.single.idLista, isNull);
  });

  test('descarta líneas sin nombre o sin importe', () async {
    final c = _cliente((_) => http.Response(
          jsonEncode({
            'lineas': [
              {'texto': 'X', 'nombre': '', 'importe': 1},
              {'texto': 'Y', 'nombre': 'algo'},
              {'texto': 'HUEVOS L', 'nombre': 'huevo', 'importe': 2.3},
            ],
          }),
          200,
        ));

    final t = await _leer(c);

    expect(t.lineas.map((l) => l.nombre), ['huevo']);
    expect(t.lineas.single.cantidad, 1);
  });

  test('un error del servidor llega con su código', () async {
    final c = _cliente((_) => http.Response(jsonEncode({'error': 'limite'}), 429));

    expect(
      () => _leer(c),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'limite')),
    );
  });

  test('un fallo de red da el código red', () async {
    final c = _cliente((_) => throw http.ClientException('sin conexión'));

    expect(
      () => _leer(c),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'red')),
    );
  });
}
