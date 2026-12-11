import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/shopping_list_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/shopping_list_service.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:inventario_nevera/src/utils/format_money.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 5, 10);

const _ticket = Ticket(
  comercio: 'MERCADONA',
  fecha: '2026-12-05',
  total: 11.15,
  lineas: [
    TicketLine(texto: 'LECHE SEMI 6L', nombre: 'leche semidesnatada', categoria: 'lacteos', cantidad: 1, importe: 5.1, idLista: 'sl-leche', confianza: 0.95),
    TicketLine(texto: '2 YOGUR NATURAL', nombre: 'yogur natural', categoria: 'lacteos', cantidad: 2, importe: 2.4),
    TicketLine(texto: 'CHOCOLATE NEGRO', nombre: 'chocolate negro', categoria: 'snacks', cantidad: 1, importe: 1.7),
    TicketLine(texto: 'BOLSA PLASTICO', nombre: 'bolsa de plástico', categoria: 'otros', cantidad: 1, importe: 0.15),
    TicketLine(texto: 'GUISANTES CONG', nombre: 'guisante', categoria: 'congelados', cantidad: 1, importe: 1.8),
  ],
);

const _lecheEnNevera = InventoryItem(
  id: 'inv-1',
  key: 'leche|hacendado',
  displayName: 'Leche',
  category: 'lacteos',
  location: 'despensa',
  brand: 'Hacendado',
  stock: 'agotado',
  lastSeenAt: '2026-12-01T10:00:00.000Z',
  source: 'scan',
  updatedAt: '2026-12-01T10:00:00.000Z',
);

void main() {
  setUpAll(sqfliteFfiInit);

  late InventoryDb db;
  late List<ShoppingListItem> pendientes;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    await db.insertShopping(const ShoppingListItem(
      id: 'sl-leche',
      key: 'leche|hacendado',
      displayName: 'Leche',
      category: 'lacteos',
      reason: 'manual',
      createdAt: '2026-12-04T10:00:00.000Z',
    ));
    await db.insertShopping(const ShoppingListItem(
      id: 'sl-pan',
      key: 'pan',
      displayName: 'Pan',
      category: 'panaderia',
      reason: 'manual',
      createdAt: '2026-12-04T10:00:00.000Z',
      quantity: 2,
    ));
    pendientes = await db.listShopping();
  });

  tearDown(() async {
    await db.close();
  });

  test('revisar relaciona las líneas con la lista y separa lo que no estaba', () {
    final lineas = TicketService.revisar(_ticket, pendientes);

    expect(lineas.map((l) => l.enLista?.id), ['sl-leche', null, null, null, null]);
    expect(TicketService.noComprados(lineas, pendientes).map((p) => p.id), ['sl-pan']);
  });

  test('ticket anterior: guarda precios y «Del ticket», sin marcar comprados ni tocar la nevera', () async {
    await db.insertInventoryItem(_lecheEnNevera);
    final lineas = TicketService.revisar(_ticket, pendientes);
    lineas[2].guardarExtra = false; // el chocolate no interesa

    final r = await TicketService(db).guardar(lineas: lineas, comercio: _ticket.comercio, now: _ahora);

    expect(r.extras, 3);
    expect(r.nevera, 0);

    final precios = await db.listPrices();
    expect(precios['leche']!.unitPrice, closeTo(5.1, 0.001));
    expect(precios['leche semidesnatada']!.store, 'MERCADONA');
    expect(precios['yogur natural']!.unitPrice, closeTo(1.2, 0.001));
    expect(precios['chocolate negro'], isNotNull);

    // El tick de comprado sigue siendo manual y la nevera no cambia.
    expect((await db.listShopping()).any((i) => i.checked), isFalse);
    expect((await db.findInventoryByKey('leche|hacendado'))!.stock, 'agotado');
    expect((await db.listInventory()).length, 1);

    final extras = await db.listTicketExtras();
    expect(extras.map((e) => e.key).toSet(), {'yogur natural', 'bolsa de plastico', 'guisante'});
    expect(extras.firstWhere((e) => e.key == 'yogur natural').quantity, 2);
  });

  test('guardar dos veces el mismo ticket no duplica «Del ticket»', () async {
    for (var i = 0; i < 2; i++) {
      await TicketService(db).guardar(
        lineas: TicketService.revisar(_ticket, pendientes),
        comercio: null,
        now: _ahora,
      );
    }

    expect((await db.listTicketExtras()).length, 4);
  });

  test('compra de hoy: propone la nevera reponiendo lo que ya había y sin lo que no es comida', () async {
    await db.insertInventoryItem(_lecheEnNevera);
    final lineas = TicketService.revisar(_ticket, pendientes);

    final nevera = await TicketService(db).proponerNevera(lineas);

    expect(nevera.length, 5);
    // La leche de la lista ya estaba en la nevera: se repone esa, en su sitio.
    expect(nevera[0].nombre, 'Leche');
    expect(nevera[0].ubicacion, 'despensa');
    expect(nevera[0].reponeExistente, isTrue);
    expect(nevera[1].nombre, 'Yogur natural');
    expect(nevera[1].ubicacion, 'nevera');
    expect(nevera[1].cantidad, 2);
    expect(nevera[2].ubicacion, 'despensa');
    expect(nevera[3].incluir, isFalse); // la bolsa
    expect(nevera[4].ubicacion, 'congelador');
    // Proponer no escribe nada.
    expect((await db.listInventory()).length, 1);
  });

  test('compra de hoy: llena la nevera solo con lo marcado y con los cambios del usuario', () async {
    await db.insertInventoryItem(_lecheEnNevera);
    final servicio = TicketService(db);
    final lineas = TicketService.revisar(_ticket, pendientes);
    final nevera = await servicio.proponerNevera(lineas);
    nevera[2].incluir = false; // el chocolate ya se lo han comido
    nevera[4]
      ..nombre = 'Guisantes finos'
      ..cantidad = 3;

    final r = await servicio.guardar(lineas: lineas, comercio: 'MERCADONA', now: _ahora, nevera: nevera);

    expect(r.nevera, 3);
    final inventario = await db.listInventory();
    expect(inventario.map((i) => i.key).toSet(), {'leche|hacendado', 'yogur natural', 'guisante fino'});

    final leche = await db.findInventoryByKey('leche|hacendado');
    expect(leche!.stock, 'alto');
    expect(leche.brand, 'Hacendado');
    expect(leche.id, 'inv-1');

    final guisantes = await db.findInventoryByKey('guisante fino');
    expect(guisantes!.displayName, 'Guisantes finos');
    expect(guisantes.quantity, 3);
    expect(guisantes.location, 'congelador');
    expect(guisantes.source, 'ticket');

    // La lista de la compra tampoco se marca en este modo.
    expect((await db.listShopping()).any((i) => i.checked), isFalse);
  });

  test('dos líneas del mismo producto suman cantidad en la nevera', () async {
    const ticket = Ticket(lineas: [
      TicketLine(texto: 'YOGUR NATURAL', nombre: 'yogur natural', categoria: 'lacteos', cantidad: 2, importe: 2.4),
      TicketLine(texto: 'YOGUR NATURAL', nombre: 'yogur natural', categoria: 'lacteos', cantidad: 1, importe: 1.2),
    ]);
    final servicio = TicketService(db);
    final lineas = TicketService.revisar(ticket, pendientes);

    await servicio.guardar(
      lineas: lineas,
      comercio: null,
      now: _ahora,
      nevera: await servicio.proponerNevera(lineas),
    );

    expect((await db.findInventoryByKey('yogur natural'))!.quantity, 3);
  });

  test('pasarALista mueve el producto a la lista de la compra', () async {
    await TicketService(db).guardar(
      lineas: TicketService.revisar(_ticket, pendientes),
      comercio: null,
      now: _ahora,
    );
    final yogur = (await db.listTicketExtras()).firstWhere((e) => e.key == 'yogur natural');

    final anadido = await TicketService(db).pasarALista(yogur, now: _ahora);

    expect(anadido, isTrue);
    expect((await db.listShopping()).any((i) => i.key == 'yogur natural'), isTrue);
    expect((await db.listTicketExtras()).any((e) => e.key == 'yogur natural'), isFalse);
  });

  test('estimar separa lo pendiente de lo ya marcado', () async {
    await db.savePrice(KnownPrice(nameKey: 'leche', unitPrice: 5.1, updatedAt: _ahora.toIso8601String()));
    await db.savePrice(KnownPrice(nameKey: 'pan', unitPrice: 0.9, updatedAt: _ahora.toIso8601String()));
    final servicioLista = ShoppingListService(db);
    await servicioLista.add(key: 'aguacate', displayName: 'Aguacate', category: 'fruta', reason: 'manual', now: _ahora);
    await servicioLista.setChecked(pendientes.firstWhere((i) => i.id == 'sl-leche'), true, now: _ahora);

    final e = TicketService.estimar(await db.listShopping(), await db.listPrices());

    expect(e.productos, 3);
    expect(e.conPrecio, 2);
    expect(e.pendiente, closeTo(0.9 * 2, 0.001));
    expect(e.marcado, closeTo(5.1, 0.001));
    expect(e.total, closeTo(6.9, 0.001));
  });

  test('euros usa coma y dos decimales', () {
    expect(euros(1.5), '1,50 €');
    expect(euros(12), '12,00 €');
  });
}
