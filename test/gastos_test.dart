import 'dart:io';
import 'dart:typed_data';

import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/gastos_service.dart';
import 'package:inventario_nevera/src/services/ticket_photo_store.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

Purchase _compra(
  String date,
  String producto,
  double amount, {
  String? store = 'Mercadona',
  String? ticket,
  int quantity = 1,
  double? kg,
  String? brand,
}) =>
    Purchase(
      id: '$date-$producto-$amount-$ticket',
      productKey: producto,
      nameKey: producto.split('|').first,
      text: producto.toUpperCase(),
      brand: brand,
      store: store,
      date: date,
      quantity: quantity,
      amount: amount,
      weightKg: kg,
      createdAt: '${date}T10:00:00.000Z',
      ticketId: ticket,
    );

TicketLine _linea(String texto, String nombre, double importe, {int cantidad = 1}) =>
    TicketLine(texto: texto, nombre: nombre, categoria: 'otros', cantidad: cantidad, importe: importe);

void main() {
  group('tramos', () {
    test('la semana va de lunes a domingo, aunque cambie de mes', () {
      // 2 de diciembre de 2026 es miércoles.
      final t = Tramo.de(Periodo.semana, DateTime(2026, 12, 2));
      expect(t.desde, '2026-11-30');
      expect(t.hasta, '2026-12-06');
      expect(t.etiqueta, 'Semana del 30 nov al 6 dic');
      expect(t.siguiente.desde, '2026-12-07');
      expect(t.anterior.hasta, '2026-11-29');
    });

    test('el mes y el año', () {
      final mes = Tramo.de(Periodo.mes, DateTime(2026, 12, 11));
      expect([mes.desde, mes.hasta, mes.etiqueta], ['2026-12-01', '2026-12-31', 'Diciembre 2026']);
      expect(mes.siguiente.etiqueta, 'Enero 2027');
      expect(mes.anterior.nombreParaComparar, 'noviembre');
      final anio = Tramo.de(Periodo.anio, DateTime(2026, 3, 1));
      expect([anio.desde, anio.hasta, anio.etiquetaCorta], ['2026-01-01', '2026-12-31', '2026']);
    });

    test('febrero de un año bisiesto', () {
      expect(Tramo.de(Periodo.mes, DateTime(2028, 2, 10)).hasta, '2028-02-29');
    });
  });

  group('resumen del gasto', () {
    final compras = [
      _compra('2026-12-02', 'leche|hacendado', 5.4, ticket: 't1', quantity: 6),
      _compra('2026-12-02', 'pan', 1.2, ticket: 't1'),
      _compra('2026-12-09', 'leche|hacendado', 5.4, ticket: 't2', quantity: 6),
      _compra('2026-12-09', 'platanos', 2.1, ticket: 't2', kg: 1.05),
      _compra('2026-12-10', 'pan', 1.5, store: 'LIDL S.A.', ticket: 't3'),
      // Guardada antes de la v7: sin ticket.
      _compra('2026-12-10', 'pan', 1.0, store: 'Lidl'),
      _compra('2026-11-20', 'pan', 9.0, ticket: 't0'),
    ];
    final mes = Tramo.de(Periodo.mes, DateTime(2026, 12, 11));

    test('total, tickets y artículos del mes', () {
      final r = GastosService.resumir(compras, mes);
      expect(r.total, closeTo(16.6, 1e-9));
      // t1, t2, t3 y el antiguo de Lidl del día 10.
      expect(r.tickets, 4);
      expect(r.articulos, 6 + 1 + 6 + 1 + 1 + 1);
      expect(r.compras.first.date, '2026-12-10');
    });

    test('productos de más a menos gasto, con en cuántos tickets aparecen', () {
      final r = GastosService.resumir(compras, mes, nombres: {'leche|hacendado': 'Leche · Hacendado'});
      final leche = r.productos.first;
      expect([leche.nombre, leche.total, leche.unidades, leche.tickets], ['Leche · Hacendado', 10.8, 12, 2]);
      final pan = r.productos[1];
      expect([pan.nombre, pan.tickets], ['Pan', 3]);
      expect(r.productos.last.kilos, 1.05);
      expect(pan.kilos, isNull);
    });

    test('«LIDL S.A.» y «Lidl» son la misma tienda', () {
      final r = GastosService.resumir(compras, mes);
      expect(r.tiendas.map((t) => t.nombre), ['Mercadona', 'LIDL S.A.']);
      expect(r.tiendas.last.total, closeTo(2.5, 1e-9));
      expect(r.tiendas.last.tickets, 2);
    });

    test('la serie de la gráfica acaba en el tramo elegido', () {
      final s = GastosService.serie(compras, mes, n: 3);
      expect(s.map((e) => e.tramo.etiquetaCorta), ['oct', 'nov', 'dic']);
      expect(s.map((e) => e.total.toStringAsFixed(1)), ['0.0', '9.0', '16.6']);
    });

    test('variación con el periodo anterior', () {
      expect(GastosService.variacion(16.6, 0), isNull);
      expect(GastosService.variacion(12, 10), closeTo(0.2, 1e-9));
    });

    test('CSV para Excel: «;», coma decimal y comillas cuando hace falta', () {
      final texto = GastosService.csv([
        _compra('2026-12-09', 'platanos', 2.1, store: 'Fruta; verdura', kg: 1.05),
        _compra('2026-12-02', 'leche|hacendado', 5.4, quantity: 6, brand: 'Hacendado'),
      ]);
      final filas = texto.trimRight().split('\r\n');
      expect(filas[0], 'Fecha;Tienda;Producto;Marca;Texto del ticket;Unidades;Kilos;Precio unidad;Importe');
      expect(filas[1], '2026-12-09;"Fruta; verdura";Platanos;;PLATANOS;1;1,050;2,10;2,10');
      expect(filas[2], '2026-12-02;Mercadona;Leche;Hacendado;LECHE|HACENDADO;6;;0,90;5,40');
    });
  });

  group('tickets guardados', () {
    setUpAll(sqfliteFfiInit);
    late InventoryDb db;
    late Directory carpeta;
    late TicketPhotoStore fotos;

    setUp(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      carpeta = await Directory.systemTemp.createTemp('tickets');
      fotos = TicketPhotoStore(carpeta.path);
    });

    tearDown(() async {
      await db.close();
      await carpeta.delete(recursive: true);
    });

    Future<TicketSaveResult> guardar(Ticket t, List<Uint8List> imagenes) => TicketService(db).guardar(
          lineas: TicketService.revisar(t, const []),
          comercio: t.comercio,
          fecha: t.fecha,
          totalImpreso: t.total,
          now: DateTime.utc(2026, 12, 11, 10),
          fotos: imagenes,
          almacenFotos: fotos,
        );

    final ticket = Ticket(
      comercio: 'MERCADONA',
      fecha: '2026-12-09',
      total: 7.6,
      lineas: [_linea('LECHE SEMI', 'leche', 5.4, cantidad: 6), _linea('PAN', 'pan', 2.2)],
    );

    test('guarda la cabecera, las fotos y enlaza cada línea con el ticket', () async {
      final r = await guardar(ticket, [Uint8List.fromList([1, 2, 3]), Uint8List.fromList([4, 5])]);

      final t = (await db.findTicket(r.ticketId!))!;
      expect([t.store, t.date, t.total, t.printedTotal, t.lineCount, t.mode], ['MERCADONA', '2026-12-09', 7.6, 7.6, 2, 'anterior']);
      expect(t.photos, ['1.jpg', '2.jpg']);
      expect(await fotos.file(t.id, '2.jpg').readAsBytes(), [4, 5]);
      final lineas = await db.listTicketPurchases(t.id);
      expect(lineas.map((l) => l.text), ['LECHE SEMI', 'PAN']);
    });

    test('guardar el mismo ticket dos veces no lo duplica', () async {
      final a = await guardar(ticket, [Uint8List.fromList([1])]);
      final b = await guardar(ticket, [Uint8List.fromList([9])]);

      expect(b.ticketId, a.ticketId);
      expect((await db.listTickets()).length, 1);
      expect((await db.listPurchasesBetween()).length, 2);
      expect(await fotos.file(a.ticketId!, '1.jpg').readAsBytes(), [9]);
    });

    test('compras entre dos días', () async {
      await guardar(ticket, const []);
      expect((await db.listPurchasesBetween(desde: '2026-12-10')).length, 0);
      expect((await db.listPurchasesBetween(desde: '2026-12-01', hasta: '2026-12-09')).length, 2);
    });

    test('borrar un ticket quita sus compras y sus fotos', () async {
      final r = await guardar(ticket, [Uint8List.fromList([1])]);
      await db.deleteTicket(r.ticketId!);
      await fotos.delete(r.ticketId!);

      expect(await db.listTickets(), isEmpty);
      expect(await db.listPurchasesBetween(), isEmpty);
      expect(await fotos.file(r.ticketId!, '1.jpg').exists(), isFalse);
    });

    group('corregir una línea', () {
      Future<void> solomillo() async {
        const id = 'tk-foto-1';
        await db.savePurchase(_compra('2026-12-23', 'solomillo|finura', 158.08, store: 'Costco', ticket: id, quantity: 4));
        await db.savePurchase(_compra('2026-12-23', 'berlinas', 7.99, store: 'Costco', ticket: id));
        await db.saveTicket(const SavedTicket(
          id: id, date: '2026-12-23', store: 'Costco', total: 166.07, lineCount: 2, mode: 'fotos',
          createdAt: '2026-12-23T10:00:00.000Z',
        ));
        await db.savePrice(const KnownPrice(
          nameKey: 'solomillo|finura', unitPrice: 39.52, store: 'Costco', updatedAt: '2026-12-23T10:00:00.000Z',
        ));
        // De otra tienda: no es el precio de esta compra.
        await db.savePrice(const KnownPrice(
          nameKey: 'solomillo', unitPrice: 39.52, store: 'Lidl', updatedAt: '2026-12-24T10:00:00.000Z',
        ));
      }

      test('cambia el importe, el total del ticket y su precio, sin mover la línea', () async {
        await solomillo();
        final linea = (await db.listTicketPurchases('tk-foto-1')).first;
        await db.correctPurchase(linea.id, quantity: 4, amount: 39.52);

        final lineas = await db.listTicketPurchases('tk-foto-1');
        expect(lineas.map((l) => l.productKey), ['solomillo|finura', 'berlinas']);
        expect([lineas.first.quantity, lineas.first.amount], [4, 39.52]);
        expect((await db.findTicket('tk-foto-1'))!.total, 47.51);
        final precios = await db.listPrices();
        expect(precios['solomillo|finura']!.unitPrice, closeTo(9.88, 0.001));
        expect(precios['solomillo']!.unitPrice, 39.52);
      });

      test('una compra que no existe no cambia nada', () async {
        await solomillo();
        await db.correctPurchase('otra', quantity: 1, amount: 1);
        expect((await db.findTicket('tk-foto-1'))!.total, 166.07);
      });
    });

    test('el id del ticket solo lleva letras, números y guiones', () {
      final id = TicketService.idTicket('2026-12-09', 'Bon Àrea / C.', ticket.lineas);
      expect(id, matches(RegExp(r'^tk-2026-12-09-[0-9a-f]{8}$')));
    });
  });

  test('abrir una base v6 la migra a la actual sin perder las compras', () async {
    sqfliteFfiInit();
    final carpeta = await Directory.systemTemp.createTemp('migracion');
    final ruta = '${carpeta.path}/v6.db';
    final antigua = await databaseFactoryFfi.openDatabase(
      ruta,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (d, _) async {
          // Toda base real tiene la tabla de productos (aquí bastan estas columnas).
          await d.execute('CREATE TABLE inventory (id TEXT PRIMARY KEY, key TEXT NOT NULL UNIQUE)');
          await d.execute('''
            CREATE TABLE purchases (
              id TEXT PRIMARY KEY, product_key TEXT NOT NULL, name_key TEXT NOT NULL, text TEXT NOT NULL,
              brand TEXT, store TEXT, date TEXT NOT NULL, quantity INTEGER NOT NULL DEFAULT 1,
              amount REAL NOT NULL, weight_kg REAL, created_at TEXT NOT NULL
            )''');
          await d.insert('purchases', {
            'id': 'pu1', 'product_key': 'pan', 'name_key': 'pan', 'text': 'PAN', 'date': '2026-12-01',
            'quantity': 1, 'amount': 1.2, 'created_at': '2026-12-01T10:00:00.000Z',
          });
        },
      ),
    );
    await antigua.close();

    final nueva = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    final compras = await nueva.listPurchasesBetween();
    expect(compras.single.ticketId, isNull);
    expect(await nueva.listTickets(), isEmpty);
    await nueva.close();
    await carpeta.delete(recursive: true);
  });
}
