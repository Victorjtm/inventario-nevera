import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/ticket_detail_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('tocar una línea corrige su importe y el total del ticket', (t) async {
    Future<void> hasta(Finder que) async {
      for (var i = 0; i < 1500 && que.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(que, findsWidgets);
    }

    const ticket = SavedTicket(
      id: 'tk-foto-1', date: '2026-12-23', store: 'Costco', total: 158.08, lineCount: 1, mode: 'fotos',
      createdAt: '2026-12-23T10:00:00.000Z',
    );
    late InventoryDb db;
    await t.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await db.saveTicket(ticket);
      await db.savePurchase(const Purchase(
        id: 'c1', productKey: 'solomillo', nameKey: 'solomillo', text: 'Solomillo Finura', store: 'Costco',
        date: '2026-12-23', quantity: 4, amount: 158.08, createdAt: '2026-12-23T10:00:00.000Z', ticketId: 'tk-foto-1',
      ));
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
    );
    await t.pumpWidget(MaterialApp(home: TicketDetailScreen(services: services, ticket: ticket)));
    await hasta(find.text('Solomillo Finura'));

    await t.tap(find.text('Solomillo Finura'));
    await hasta(find.text('Sale a 39,52 € la unidad.'));
    await t.enterText(find.byType(TextField), '');
    await t.pump();
    expect(t.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await t.enterText(find.byType(TextField), '39,52');
    await t.pump();
    expect(find.text('Sale a 9,88 € la unidad.'), findsOneWidget);
    await t.tap(find.text('Guardar'));
    await hasta(find.text('4 × 9,88 €'));
    expect(find.text('39,52 €'), findsNWidgets(2), reason: 'la línea y el total');
    await t.runAsync(db.close);
  });
}
