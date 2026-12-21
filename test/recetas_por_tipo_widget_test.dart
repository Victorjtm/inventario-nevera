import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/recipe.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/recipe_list_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Recipe _receta(String titulo, int? kcal, {List<String> faltan = const []}) => Recipe(
      id: titulo,
      titulo: titulo,
      resumen: 'Receta casera de toda la vida con lo que tienes en la nevera.',
      comensales: 2,
      tiempoMinutos: 35,
      dificultad: 'media',
      origen: 'propuesta',
      createdAt: '2026-12-17T10:00:00.000Z',
      kcalRacion: kcal,
      ingredientes: [
        for (final f in faltan) RecipeIngredient(nombre: f, nombreGenerico: f, familia: 'otros', unidad: 'ud'),
        const RecipeIngredient(nombre: 'cebolla', nombreGenerico: 'cebolla', familia: 'verdura', unidad: 'ud', loTienes: true),
      ],
      pasos: const [RecipeStep(texto: 'Cocina.')],
    );

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('agrupa por tipo, muestra las calorías y lo que falta', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late InventoryDb db;
    await tester.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
    );

    await tester.pumpWidget(MaterialApp(
      home: RecipeListScreen(
        services: services,
        soloLoQueTengo: false,
        porTipo: true,
        recetas: [
          _receta('Crema de calabacín con un nombre bastante largo para probar', 280),
          _receta('Lentejas estofadas con chorizo y morcilla', 720, faltan: ['chorizo', 'morcilla de burgos']),
          _receta('Pollo al horno con patatas', 520, faltan: ['limón']),
        ],
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ligeras'), findsOneWidget);
    expect(find.text('Equilibradas'), findsOneWidget);
    expect(find.text('Contundentes'), findsOneWidget);
    expect(find.text('280'), findsOneWidget);
    expect(find.text('Te falta: limón'), findsOneWidget);
    expect(find.text('Tienes todo'), findsOneWidget);

    await tester.runAsync(db.close);
  });
}
