import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/recipe.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/recipe_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Recipe _receta() => const Recipe(
      id: 'rec-prueba',
      titulo: 'Filete con patatas',
      resumen: 'Casero.',
      comensales: 2,
      tiempoMinutos: 30,
      dificultad: 'facil',
      origen: 'plato',
      createdAt: '2026-12-04T10:00:00.000Z',
      ingredientes: [
        RecipeIngredient(
          nombre: 'filete de ternera',
          nombreGenerico: 'filete de ternera',
          familia: 'carne_pescado',
          unidad: 'g',
          cantidad: 300,
        ),
        RecipeIngredient(
          nombre: 'sal',
          nombreGenerico: 'sal',
          familia: 'despensa_seca',
          unidad: 'al_gusto',
        ),
      ],
      pasos: [RecipeStep(texto: 'Fríe el filete.', minutos: 10)],
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  testWidgets('al terminar y elegir Guardar, la receta queda en Mis recetas', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late InventoryDb db;
    await tester.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
    );

    await tester.pumpWidget(MaterialApp(
      home: RecipeDetailScreen(services: services, receta: _receta()),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    await tester.scrollUntilVisible(find.text('Terminar'), 200);
    await tester.tap(find.text('Terminar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('¿Quieres guardar esta receta?'), findsOneWidget);
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    late List<Recipe> guardadas;
    await tester.runAsync(() async => guardadas = await db.listRecipes());
    expect(guardadas.length, 1);
    expect(guardadas.first.titulo, 'Filete con patatas');

    await tester.runAsync(() => db.close());
  });

  testWidgets('volver atrás sin terminar también pregunta y guarda', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late InventoryDb db;
    await tester.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'dispositivo-prueba'),
    );

    // Una pantalla de inicio con un botón que abre la receta, para poder volver atrás.
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => RecipeDetailScreen(services: services, receta: _receta()),
            )),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    // Simula la flecha/gesto de atrás.
    final NavigatorState nav = tester.state(find.byType(Navigator));
    nav.maybePop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('¿Quieres guardar esta receta?'), findsOneWidget);
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    late List<Recipe> guardadas;
    await tester.runAsync(() async => guardadas = await db.listRecipes());
    expect(guardadas.length, 1);
    expect(find.text('Abrir'), findsOneWidget); // ha vuelto atrás

    await tester.runAsync(() => db.close());
  });
}
