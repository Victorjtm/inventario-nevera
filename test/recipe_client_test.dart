import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:test/test.dart';

RecipeClient _cliente(http.Response Function(http.Request) r) => RecipeClient(
      baseUrl: 'https://ejemplo.test/functions/v1',
      anonKey: 'clave',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((req) async => r(req)),
    );

const _peticion = RecipeRequest(
  modo: 'proponer',
  comensales: 4,
  soloLoQueTengo: true,
  inventario: [RecipeInventoryEntry(nombre: 'tomate', familia: 'verdura')],
  basicos: ['sal'],
);

final _respuestaOk = jsonEncode({
  'recetas': [
    {
      'titulo': 'Sopa de verduras',
      'resumen': 'Sopa casera.',
      'comensales': 4,
      'tiempoMinutos': 40,
      'dificultad': 'facil',
      'ingredientes': [
        {'nombre': 'zanahoria', 'nombreGenerico': 'zanahoria', 'familia': 'verdura', 'cantidad': 200, 'unidad': 'g'},
      ],
      'pasos': [
        {'texto': 'Pela y corta.', 'minutos': 10},
      ],
    },
  ],
});

void main() {
  test('envía cabeceras, cuerpo y dispositivo correctos', () async {
    late http.Request enviada;
    final c = _cliente((req) {
      enviada = req;
      return http.Response(_respuestaOk, 200);
    });

    await c.buscar(_peticion);

    expect(enviada.url.toString(), 'https://ejemplo.test/functions/v1/recetas');
    expect(enviada.headers['apikey'], 'clave');
    final cuerpo = jsonDecode(enviada.body) as Map<String, dynamic>;
    expect(cuerpo['deviceId'], 'dispositivo-de-prueba');
    expect(cuerpo['comensales'], 4);
    expect(cuerpo['soloLoQueTengo'], isTrue);
  });

  test('convierte la respuesta en recetas', () async {
    final c = _cliente((_) => http.Response(_respuestaOk, 200));
    final recetas = await c.buscar(_peticion);

    expect(recetas.length, 1);
    expect(recetas.first.titulo, 'Sopa de verduras');
    expect(recetas.first.origen, 'propuesta');
    expect(recetas.first.ingredientes.first.cantidad, 200);
    expect(recetas.first.pasos.first.minutos, 10);
  });

  test('el origen es plato cuando se pide un plato concreto', () async {
    final c = _cliente((_) => http.Response(_respuestaOk, 200));
    final recetas = await c.buscar(const RecipeRequest(
      modo: 'plato',
      plato: 'sopa casera',
      comensales: 2,
      soloLoQueTengo: false,
      inventario: [],
      basicos: [],
    ));
    expect(recetas.first.origen, 'plato');
  });

  test('un 429 llega con el código limite', () async {
    final c = _cliente((_) => http.Response(jsonEncode({'error': 'limite'}), 429));
    expect(
      () => c.buscar(_peticion),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'limite')),
    );
  });

  test('una respuesta que no es JSON da respuesta_invalida', () async {
    final c = _cliente((_) => http.Response('<html>', 200));
    expect(
      () => c.buscar(_peticion),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'respuesta_invalida')),
    );
  });

  test('un fallo de red da el código red', () async {
    final c = _cliente((_) => throw http.ClientException('sin conexión'));
    expect(
      () => c.buscar(_peticion),
      throwsA(isA<VisionException>().having((e) => e.codigo, 'codigo', 'red')),
    );
  });

  group('inventarioParaIA', () {
    InventoryItem prod(String key, String stock, {String brand = 'X'}) => InventoryItem(
          id: key,
          key: key,
          displayName: key,
          category: 'verdura',
          location: 'nevera',
          stock: stock,
          brand: brand,
          quantity: 5,
          lastSeenAt: 'x',
          source: 'scan',
          updatedAt: 'x',
        );

    test('quita agotados, marcas y duplicados', () {
      final lista = inventarioParaIA([
        prod('tomate|hacendado', 'medio'),
        prod('tomate|pascual', 'alto'),
        prod('cebolla', 'agotado'),
      ]);
      expect(lista.map((e) => e.nombre), ['tomate']);
      expect(lista.first.familia, 'verdura');
    });

    test('la petición no contiene marcas ni cantidades', () async {
      late String cuerpo;
      final c = _cliente((req) {
        cuerpo = req.body;
        return http.Response(_respuestaOk, 200);
      });
      await c.buscar(RecipeRequest(
        modo: 'proponer',
        comensales: 2,
        soloLoQueTengo: true,
        inventario: inventarioParaIA([prod('tomate|hacendado', 'medio')]),
        basicos: const [],
      ));
      expect(cuerpo.contains('hacendado'), isFalse);
      expect(cuerpo.contains('"quantity"'), isFalse);
    });
  });
}
