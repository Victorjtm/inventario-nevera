import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/main.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/ticket_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late InventoryDb db;
  late AppServices services;

  Future<void> preparar(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 3600);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await db.insertInventoryItem(const InventoryItem(
        id: 'l', key: 'leche', displayName: 'Leche entera', category: 'lacteos', location: 'nevera', quantity: 2,
        unit: 'ud', brand: 'Una marca bastante larga', stock: 'alto', lastSeenAt: '2026-12-01T10:00:00.000Z',
        source: 'scan', updatedAt: '2026-12-01T10:00:00.000Z',
      ));
    });
    services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
    );
  }

  Future<void> hasta(WidgetTester t, Finder que) async {
    for (var i = 0; i < 1500 && que.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(que, findsWidgets);
    // Que terminen las animaciones de abrir y cerrar.
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('primera persona, gastar, se ha acabado, historial y deshacer', (t) async {
    await preparar(t);
    await t.pumpWidget(InventarioApp(services: services));
    await hasta(t, find.text('Nueva persona'));
    await t.tap(find.text('Guardar'));
    await hasta(t, find.text('Escribe un nombre.'));
    await t.enterText(find.byType(TextField), 'Ana');
    await t.tap(find.text('Guardar'));
    await hasta(t, find.widgetWithText(ActionChip, 'Ana'));

    await t.tap(find.text('Mi nevera y la lista de la compra'));
    await hasta(t, find.text('Gastar 1'));
    await t.tap(find.text('Gastar 1'));
    await hasta(t, find.textContaining('1 ud'));
    await t.tap(find.text('Se ha acabado').last);
    await hasta(t, find.text('Lista (1)'));
    expect(find.text('Gastar 1'), findsNothing);

    await t.tap(find.text('Lista (1)'));
    await hasta(t, find.textContaining('Lo ha apuntado Ana'));

    await t.tap(find.byTooltip('Historial de la casa'));
    await hasta(t, find.text('Hoy'));
    // El aviso de abajo se va solo, aunque lleve botón.
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.textContaining('se ha acabado (1 → 0)'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Deshacer'), findsOneWidget, reason: 'solo el último');
    await t.tap(find.widgetWithText(TextButton, 'Deshacer'));
    await hasta(t, find.textContaining('deshecho (0 → 1)'));
    await t.runAsync(() async {
      expect((await db.findInventoryByKey('leche'))!.quantity, 1);
      expect(await db.listShopping(), isEmpty);
    });
    await t.pumpWidget(const SizedBox());
    await t.runAsync(db.close);
  });

  testWidgets('ticket sin fecha: la pide con el calendario en español antes de guardar', (t) async {
    await preparar(t);
    const ticket = Ticket(comercio: 'Mercadona', total: 2, lineas: [
      TicketLine(texto: 'LECHE', nombre: 'leche', categoria: 'lacteos', cantidad: 2, importe: 2),
    ]);
    await t.pumpWidget(MaterialApp(
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: TicketScreen(services: services, revision: ticket),
    ));
    await hasta(t, find.text('Elige la fecha del ticket'));
    await t.tap(find.widgetWithText(FilledButton, 'Guardar precios'));
    await hasta(t, find.text('Cancelar'));
    await t.tap(find.text('Cancelar'));
    await hasta(t, find.text('Elige la fecha del ticket'));
    await t.runAsync(() async => expect(await db.listTickets(), isEmpty));
    await t.pumpWidget(const SizedBox());
    await t.runAsync(db.close);
  });

  testWidgets('ticket antiguo como «Compra de hoy»: avisa y puede guardar solo precios', (t) async {
    await preparar(t);
    const ticket = Ticket(comercio: 'Mercadona', fecha: '2026-10-05', total: 2, lineas: [
      TicketLine(texto: 'LECHE', nombre: 'leche', categoria: 'lacteos', cantidad: 2, importe: 2),
    ]);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
              builder: (_) => TicketScreen(services: services, revision: ticket, compraDeHoy: true),
            )),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('abrir'));
    await hasta(t, find.text('Fecha: 05/10/2026'));
    await t.tap(find.widgetWithText(FilledButton, 'Guardar y llenar la nevera'));
    await hasta(t, find.text('Este ticket no es reciente'));
    await t.tap(find.text('Solo precios'));
    await hasta(t, find.text('abrir'));
    await t.runAsync(() async {
      expect((await db.listTickets()).single.date, '2026-10-05');
      expect((await db.findInventoryByKey('leche'))!.quantity, 2);
      expect(TicketService.precioDe('leche', await db.listPrices())!.unitPrice, 1);
    });
    await t.pumpWidget(const SizedBox());
    await t.runAsync(db.close);
  });
}
