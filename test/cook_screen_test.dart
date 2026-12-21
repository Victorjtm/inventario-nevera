import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/cook_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _atun = InventoryItem(
  id: 'inv-atun',
  key: 'atun en aceite',
  displayName: 'Atún en aceite',
  category: 'conservas',
  location: 'despensa',
  stock: 'medio',
  lastSeenAt: '2026-12-18T10:00:00.000Z',
  source: 'scan',
  updatedAt: '2026-12-18T10:00:00.000Z',
);

/// Respuesta de la IA: una receta que solo usa atún.
String _respuesta() => jsonEncode({
      'recetas': [
        {
          'titulo': 'Ensalada de atún',
          'resumen': 'Fresca.',
          'comensales': 2,
          'dificultad': 'facil',
          'kcalRacion': 300,
          'ingredientes': [
            {'nombre': 'atún', 'nombreGenerico': 'atún', 'familia': 'conservas', 'cantidad': 1, 'unidad': 'ud'},
          ],
          'pasos': [
            {'texto': 'Mezcla.'},
          ],
        },
      ],
    });

void main() {
  setUpAll(sqfliteFfiInit);

  Future<List<Map<String, dynamic>>> preparar(WidgetTester tester, {required bool soloTengo}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'cocina_solo_tengo': soloTengo});

    late InventoryDb db;
    await tester.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await db.insertInventoryItem(_atun);
    });
    addTearDown(() => tester.runAsync(db.close));
    final peticiones = <Map<String, dynamic>>[];
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(
        baseUrl: 'https://ejemplo.test',
        anonKey: 'k',
        deviceId: 'dispositivo-prueba',
        client: MockClient((req) async {
          peticiones.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(_respuesta(), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      ),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
    );
    await tester.pumpWidget(MaterialApp(home: CookScreen(services: services)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    return peticiones;
  }

  /// La base de datos y el cliente son asíncronos de verdad: se dejan correr varias veces.
  Future<void> esperar(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  /// Cierra la pantalla y deja pasar los avisos (SnackBar) antes de cerrar la base.
  Future<void> terminar(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('«Buscar receta» con el tick pide la receta solo con lo que tengo', (tester) async {
    final peticiones = await preparar(tester, soloTengo: true);

    await tester.enterText(find.byType(TextField), 'ensalada');
    await tester.tap(find.text('Buscar receta'));
    await esperar(tester);

    expect(peticiones.single['modo'], 'plato');
    expect(peticiones.single['plato'], 'ensalada');
    expect(peticiones.single['soloLoQueTengo'], isTrue);
    // «atún» de la receta es el «atun en aceite» de casa: se abre la receta.
    expect(find.text('Ensalada de atún'), findsOneWidget);
    expect(find.text('Lo tienes'), findsOneWidget);
    await terminar(tester);
  });

  testWidgets('sin el tick, la receta pedida es la normal', (tester) async {
    final peticiones = await preparar(tester, soloTengo: false);

    await tester.enterText(find.byType(TextField), 'ensalada');
    await tester.tap(find.text('Buscar receta'));
    await esperar(tester);

    expect(peticiones.single['soloLoQueTengo'], isFalse);
    await terminar(tester);
  });

  testWidgets('las ideas con lo que tengo: variadas y por calorías, con el tick', (tester) async {
    final peticiones = await preparar(tester, soloTengo: true);

    await tester.scrollUntilVisible(find.text('Recetas por calorías'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Recetas variadas'));
    await esperar(tester);
    expect(find.text('Ensalada de atún'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Recetas por calorías'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Recetas por calorías'));
    await esperar(tester);
    expect(find.text('Ligeras'), findsOneWidget);

    expect(peticiones.map((p) => p['modo']), ['proponer', 'tipos']);
    expect(peticiones.every((p) => p['soloLoQueTengo'] == true), isTrue);
    await terminar(tester);
  });
}
