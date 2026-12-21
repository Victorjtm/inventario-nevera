import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/recipes/recipe_import.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/saved_recipes_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('Mis recetas: pegar el JSON de otra IA la guarda y la abre', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    // El portapapeles tiene el ejemplo del propio prompt, con texto alrededor como lo daría una IA.
    final inicio = kPromptRecetaJson.indexOf('{');
    final fin = kPromptRecetaJson.indexOf('\n}\n') + 2;
    final copiado = 'Aquí la tienes:\n```json\n${kPromptRecetaJson.substring(inicio, fin)}\n```';
    String? copiadoPorLaApp;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': copiado};
      if (call.method == 'Clipboard.setData') copiadoPorLaApp = (call.arguments as Map)['text'] as String;
      return null;
    });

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

    Future<void> esperar() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(MaterialApp(home: SavedRecipesScreen(services: services)));
    await esperar();

    // Copiar las instrucciones.
    await tester.tap(find.text('Importar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copiar instrucciones para la IA'));
    await esperar();
    expect(copiadoPorLaApp, kPromptRecetaJson);

    // Pegar el JSON.
    await tester.tap(find.text('Importar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pegar el texto'));
    await esperar();
    expect(find.text('¿Guardar esta receta?'), findsOneWidget);
    expect(find.text('4 personas · 6 ingredientes · 4 pasos · 50 min · 560 kcal/ración'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Guardar'));
    await esperar();
    // Se abre la receta, ya guardada en el móvil.
    expect(find.text('Ingredientes'), findsOneWidget);
    expect((await tester.runAsync(db.listRecipes))!.single.titulo, 'Lentejas estofadas con chorizo');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
  });
}
