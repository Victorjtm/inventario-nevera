import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 11, 10);

InventoryItem _producto(String key, String nombre, {String? marca, int? cantidad, String updatedAt = '2026-12-01T10:00:00.000Z', bool manual = false}) =>
    InventoryItem(
      id: 'inv-$key',
      key: key,
      displayName: nombre,
      category: 'lacteos',
      location: 'despensa',
      brand: marca,
      quantity: cantidad,
      stock: 'bajo',
      lastSeenAt: updatedAt,
      source: 'scan',
      updatedAt: updatedAt,
      manualEdit: manual,
    );

final _hacendado = _producto('leche|hacendado', 'Leche', marca: 'Hacendado', cantidad: 2, updatedAt: '2026-12-01T10:00:00.000Z');
final _pascual = _producto('leche|pascual', 'Leche', marca: 'Pascual', cantidad: 1, updatedAt: '2026-12-08T10:00:00.000Z');

TicketLine _leche({String texto = 'LECHE SEMI 1L', String? marca, int cantidad = 6, double importe = 5.4, String? claveProducto, double confianzaProducto = 0}) =>
    TicketLine(
      texto: texto,
      nombre: 'leche',
      categoria: 'lacteos',
      cantidad: cantidad,
      importe: importe,
      marca: marca,
      claveProducto: claveProducto,
      confianzaProducto: confianzaProducto,
    );

Purchase _compra(String date, String? store, double amount, {int quantity = 1, double? kg}) => Purchase(
      id: '$date-$store-$amount',
      productKey: 'leche|hacendado',
      nameKey: 'leche',
      text: 'LECHE',
      store: store,
      date: date,
      quantity: quantity,
      amount: amount,
      weightKg: kg,
      createdAt: '${date}T10:00:00.000Z',
    );

void main() {
  group('asignar cada línea a su producto de casa', () {
    test('sin marca y con un solo producto de ese nombre: ese', () {
      final m = TicketService.asignarProducto(_leche(), inventario: [_hacendado]);
      expect(m.producto?.key, 'leche|hacendado');
      expect(m.dudoso, isFalse);
    });

    test('sin marca y con varias marcas: el último que entró en casa, pero con duda', () {
      final m = TicketService.asignarProducto(_leche(), inventario: [_hacendado, _pascual]);
      expect(m.producto?.key, 'leche|pascual');
      expect(m.dudoso, isTrue);
    });

    test('con la marca en el ticket: el de esa marca', () {
      final m = TicketService.asignarProducto(_leche(marca: 'HACENDADO'), inventario: [_hacendado, _pascual]);
      expect(m.producto?.key, 'leche|hacendado');
      expect(m.dudoso, isFalse);
    });

    test('con otra marca que no tienes: es un producto nuevo', () {
      final m = TicketService.asignarProducto(_leche(marca: 'PULEVA'), inventario: [_hacendado, _pascual]);
      expect(m.producto, isNull);
    });

    test('lo que propone la IA, con duda si su confianza es baja', () {
      final segura = TicketService.asignarProducto(
        _leche(claveProducto: 'leche|hacendado', confianzaProducto: 0.9),
        inventario: [_hacendado, _pascual],
      );
      expect(segura.producto?.key, 'leche|hacendado');
      expect(segura.dudoso, isFalse);
      final dudosa = TicketService.asignarProducto(
        _leche(claveProducto: 'leche|hacendado', confianzaProducto: 0.4),
        inventario: [_hacendado, _pascual],
      );
      expect(dudosa.dudoso, isTrue);
    });

    test('lo que ya confirmaste con ese texto manda sobre la IA', () {
      final m = TicketService.asignarProducto(
        _leche(texto: 'LECHE SEMI 1L', claveProducto: 'leche|pascual', confianzaProducto: 0.9),
        inventario: [_hacendado, _pascual],
        enlaces: {'leche semi 1l': 'leche|hacendado'},
      );
      expect(m.producto?.key, 'leche|hacendado');
      expect(m.dudoso, isFalse);
    });
  });

  group('guardar el ticket', () {
    setUpAll(sqfliteFfiInit);
    late InventoryDb db;

    setUp(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await db.insertInventoryItem(_hacendado);
      await db.insertInventoryItem(_pascual);
    });

    tearDown(() async => db.close());

    Future<List<TicketReviewLine>> revisar(Ticket t) async => TicketService.revisar(
          t,
          const [],
          inventario: await db.listInventory(),
          enlaces: await db.listTicketLinks(),
        );

    test('la compra de hoy suma lo comprado a lo que había, también si se editó a mano', () async {
      await db.updateInventoryManual(_hacendado);
      final servicio = TicketService(db);
      final lineas = await revisar(Ticket(lineas: [_leche(marca: 'HACENDADO', cantidad: 6)]));

      final r = await servicio.guardar(
        lineas: lineas,
        comercio: 'MERCADONA',
        now: _ahora,
        nevera: await servicio.proponerNevera(lineas),
      );

      expect(r.nevera, 1);
      final leche = (await db.findInventoryByKey('leche|hacendado'))!;
      expect(leche.quantity, 8);
      expect(leche.stock, 'alto');
      expect(leche.manualEdit, isTrue);
      expect((await db.findInventoryByKey('leche|pascual'))!.quantity, 1);
      expect((await db.listInventory()).length, 2);
    });

    test('la línea sin marca que el usuario asigna a mano va a ese producto y se aprende', () async {
      final servicio = TicketService(db);
      const ticket = Ticket(comercio: 'CARREFOUR', fecha: '2026-12-10', lineas: [
        TicketLine(texto: 'LECHE SEMI 1L', nombre: 'leche', categoria: 'lacteos', cantidad: 6, importe: 5.4),
      ]);
      final lineas = await revisar(ticket);
      expect(lineas.single.productoDudoso, isTrue);
      lineas.single.elegirProducto(_hacendado);

      await servicio.guardar(
        lineas: lineas,
        comercio: ticket.comercio,
        now: _ahora,
        fecha: ticket.fecha,
        nevera: await servicio.proponerNevera(lineas),
      );

      expect((await db.findInventoryByKey('leche|hacendado'))!.quantity, 8);
      final compras = await db.listPurchases('leche|hacendado');
      expect(compras.single.store, 'CARREFOUR');
      expect(compras.single.date, '2026-12-10');
      expect(compras.single.unitPrice, closeTo(0.9, 0.001));

      // La próxima vez el mismo texto va solo, sin dudas.
      final otraVez = await revisar(ticket);
      expect(otraVez.single.producto?.key, 'leche|hacendado');
      expect(otraVez.single.productoDudoso, isFalse);
    });

    test('un ticket anterior apunta el historial sin tocar la nevera y no se duplica al repetirlo', () async {
      final ticket = Ticket(comercio: 'LIDL', fecha: '2026-11-20', lineas: [_leche(marca: 'PASCUAL', importe: 6.0)]);
      for (var i = 0; i < 2; i++) {
        await TicketService(db).guardar(
          lineas: await revisar(ticket),
          comercio: ticket.comercio,
          now: _ahora,
          fecha: ticket.fecha,
        );
      }

      expect((await db.listPurchases('leche|pascual')).length, 1);
      expect((await db.findInventoryByKey('leche|pascual'))!.quantity, 1);
    });

    test('un ticket antiguo no pisa el último precio conocido', () async {
      Future<void> guardar(String fecha, double importe) async => TicketService(db).guardar(
            lineas: await revisar(Ticket(lineas: [_leche(marca: 'PASCUAL', cantidad: 1, importe: importe)])),
            comercio: 'DIA',
            now: _ahora,
            fecha: fecha,
          );
      await guardar('2026-12-09', 1.10);
      await guardar('2026-11-01', 0.95);

      expect((await db.listPrices())['leche|pascual']!.unitPrice, closeTo(1.10, 0.001));
      expect((await db.listPurchases('leche|pascual')).length, 2);
    });

    test('un producto nuevo con marca en el ticket se guarda con su marca', () async {
      final servicio = TicketService(db);
      final lineas = await revisar(Ticket(lineas: [_leche(marca: 'PULEVA', cantidad: 2)]));
      expect(lineas.single.producto, isNull);

      await servicio.guardar(lineas: lineas, comercio: null, now: _ahora, nevera: await servicio.proponerNevera(lineas));

      final puleva = (await db.findInventoryByKey('leche|puleva'))!;
      expect(puleva.brand, 'Puleva');
      expect(puleva.quantity, 2);
      expect((await db.listPurchases('leche|puleva')).length, 1);
    });
  });

  group('resumen de precios', () {
    test('última compra, media y tienda más barata aunque el nombre de la tienda varíe', () {
      final r = PriceSummary.of([
        _compra('2026-12-01', 'MERCADONA', 1.0),
        _compra('2026-12-10', 'Carrefour', 1.3),
        _compra('2026-11-15', 'Mercadona, S.A.', 0.9),
      ])!;

      expect(r.last.store, 'Carrefour');
      expect(r.count, 3);
      expect(r.average, closeTo(1.0667, 0.001));
      expect(r.cheapestStore, 'MERCADONA');
      expect(r.cheapestPrice, closeTo(0.95, 0.001));
      expect(r.perKg, isFalse);
    });

    test('a peso compara por kilo y con una sola tienda no hay más barata', () {
      final r = PriceSummary.of([
        _compra('2026-12-01', 'LIDL', 2.0, kg: 1.0),
        _compra('2026-12-05', 'LIDL', 1.5, kg: 0.5),
      ])!;

      expect(r.perKg, isTrue);
      expect(r.average, closeTo(2.5, 0.001));
      expect(r.cheapestStore, isNull);
    });

    test('sin compras no hay resumen', () {
      expect(PriceSummary.of(const []), isNull);
    });
  });
}
