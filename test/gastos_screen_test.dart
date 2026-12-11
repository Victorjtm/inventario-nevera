import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/gastos_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Purchase _compra(String id, String date, String producto, double amount, {String store = 'Mercadona', String ticket = 't1'}) =>
    Purchase(
      id: id,
      productKey: producto,
      nameKey: producto,
      text: producto.toUpperCase(),
      store: store,
      date: date,
      quantity: 1,
      amount: amount,
      createdAt: '${date}T10:00:00.000Z',
      ticketId: ticket,
    );

void main() {
  setUpAll(sqfliteFfiInit);

  testWidgets('muestra el total del mes y cambia entre productos, tickets y tabla', (tester) async {
    // Pantalla de móvil normal: así salen los desbordamientos.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late InventoryDb db;
    await tester.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await db.savePurchase(_compra('a', '2026-12-02', 'leche semidesnatada sin lactosa con calcio', 5.4));
      await db.savePurchase(_compra('b', '2026-12-02', 'pan', 1.2));
      await db.savePurchase(_compra('c', '2026-12-09', 'pan', 1.5, store: 'Supermercados con un nombre muy largo', ticket: 't2'));
      await db.savePurchase(_compra('d', '2026-11-15', 'pan', 3.0, ticket: 't0'));
      await db.saveTicket(const SavedTicket(
        id: 't1',
        date: '2026-12-02',
        store: 'Mercadona',
        total: 6.6,
        lineCount: 2,
        createdAt: '2026-12-02T10:00:00.000Z',
      ));
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
    );

    await tester.pumpWidget(MaterialApp(home: GastosScreen(services: services, hoy: DateTime(2026, 12, 11))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    expect(find.text('Diciembre 2026'), findsOneWidget);
    expect(find.text('8,10 €'), findsOneWidget);
    expect(find.text('170 % más que noviembre'), findsOneWidget);

    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    expect(find.text('6,60 €'), findsWidgets);

    await tester.tap(find.text('Tabla'));
    await tester.pumpAndSettle();
    expect(find.text('Total'), findsOneWidget);

    await tester.tap(find.text('Año'));
    await tester.pumpAndSettle();
    expect(find.text('2026'), findsWidgets);
    // El total grande y la fila «Total» de la tabla.
    expect(find.text('11,10 €'), findsNWidgets(2));

    await tester.runAsync(db.close);
  });
}
