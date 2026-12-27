import 'dart:io';

import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/product_reading.dart';
import 'package:inventario_nevera/src/models/hogar.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/hogar_service.dart';
import 'package:inventario_nevera/src/services/shopping_list_service.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 25, 12);

InventoryItem _item(String key, {int? cantidad, String stock = 'alto'}) => InventoryItem(
      id: 'inv-$key',
      key: key,
      displayName: key,
      category: 'lacteos',
      location: 'nevera',
      quantity: cantidad,
      stock: stock,
      lastSeenAt: '2026-12-01T10:00:00.000Z',
      source: 'manual',
      updatedAt: '2026-12-01T10:00:00.000Z',
    );

void main() {
  setUpAll(sqfliteFfiInit);

  late InventoryDb db;
  late HogarService hogar;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    hogar = HogarService(db);
  });
  tearDown(() => db.close());

  Future<(int?, String)> estado(String key) async {
    final p = (await db.findInventoryByKey(key))!;
    return (p.quantity, p.stock);
  }

  group('personas', () {
    test('la primera queda elegida; se cambian, se quitan y se recuperan', () async {
      expect(await hogar.actual(), isNull);
      final ana = await hogar.crear(' Ana ', now: _ahora);
      final luis = await hogar.crear('Luis', now: _ahora);
      expect((await hogar.actual())!.name, 'Ana');
      expect(ana.color, isNot(luis.color));

      await hogar.editar(luis, nombre: 'Luis M.', color: 3, now: _ahora);
      expect((await hogar.personas()).map((u) => (u.name, u.color)), [('Ana', 0), ('Luis M.', 3)]);

      await hogar.quitar(ana, now: _ahora);
      expect((await hogar.actual())!.name, 'Luis M.', reason: 'pasa a otra persona');
      expect((await hogar.personas()).length, 1);
      expect((await hogar.personas(todas: true)).length, 2);

      await hogar.recuperar(ana, now: _ahora);
      expect((await hogar.personas()).length, 2);
    });

    test('no admite nombres vacíos ni repetidos, ni quedarse sin nadie', () async {
      final ana = await hogar.crear('Ana', now: _ahora);
      for (final mal in ['  ', 'ana', 'x' * 21]) {
        await expectLater(hogar.crear(mal, now: _ahora), throwsA(isA<PersonaException>()));
      }
      await expectLater(hogar.quitar(ana, now: _ahora), throwsA(isA<PersonaException>()));
      // Cambiar solo el color conserva su propio nombre.
      await hogar.editar(ana, nombre: 'Ana', color: 2, now: _ahora);
    });
  });

  group('movimientos', () {
    setUp(() async {
      await hogar.crear('Ana', now: _ahora);
      await db.insertInventoryItem(_item('leche', cantidad: 3));
      await db.insertInventoryItem(_item('arroz'));
    });

    test('gastar baja las unidades y, al llegar a 0, lo pone en la lista', () async {
      await hogar.gastar('leche', now: _ahora);
      expect(await estado('leche'), (2, 'alto'));
      await hogar.gastar('leche', now: _ahora);
      expect(await estado('leche'), (1, 'bajo'));
      expect(await db.listShopping(), isEmpty);

      final m = (await hogar.gastar('leche', now: _ahora))!;
      expect(await estado('leche'), (0, 'agotado'));
      final lista = await db.listShopping();
      expect(lista.single.key, 'leche');
      expect(lista.single.userId, (await hogar.actual())!.id);
      expect(m.shoppingId, lista.single.id);
      expect(HogarService.describir(m), 'se ha acabado (1 → 0)');
      expect((await hogar.historial()).length, 3);
    });

    test('se ha acabado dos veces no repite ni la lista ni el historial', () async {
      await hogar.seAcabo('leche', now: _ahora);
      expect(await hogar.seAcabo('leche', now: _ahora), isNull);
      expect((await db.listShopping()).length, 1);
      expect((await hogar.historial()).length, 1);
    });

    test('sin contar unidades, gastar no inventa nada', () async {
      expect(await hogar.gastar('arroz', now: _ahora), isNull);
      expect(await estado('arroz'), (null, 'alto'));
    });

    test('queda poco no cambia unidades ni añade a la lista', () async {
      await hogar.quedaPoco('leche', now: _ahora);
      expect(await estado('leche'), (3, 'bajo'));
      expect(await db.listShopping(), isEmpty);
    });

    test('deshacer devuelve el producto y quita lo que añadió a la lista', () async {
      final m = (await hogar.seAcabo('leche', now: _ahora))!;
      expect(await hogar.deshacer(m, now: _ahora), isTrue);
      expect(await estado('leche'), (3, 'alto'));
      expect(await db.listShopping(), isEmpty);
      expect((await hogar.historial()).map((x) => x.type), [MovementType.deshacer, MovementType.acabado]);
      expect(await hogar.deshacer(m, now: _ahora), isFalse, reason: 'ya está deshecho');
    });

    test('deshacer no quita de la lista lo que ya estaba', () async {
      await ShoppingListService(db)
          .add(key: 'leche', displayName: 'Leche', category: 'lacteos', reason: 'manual', now: _ahora);
      final m = (await hogar.seAcabo('leche', now: _ahora))!;
      expect(m.shoppingId, isNull);
      await hogar.deshacer(m, now: _ahora);
      expect((await db.listShopping()).length, 1);
    });

    test('solo se deshace el último de cada producto', () async {
      final a = (await hogar.gastar('leche', now: _ahora))!;
      final b = (await hogar.gastar('leche', now: _ahora))!;
      final c = (await hogar.quedaPoco('arroz', now: _ahora))!;
      expect(HogarService.deshacibles(await hogar.historial()), {b.id, c.id});
      expect(await hogar.deshacer(a, now: _ahora), isFalse);
      expect(await estado('leche'), (1, 'bajo'));
    });

    test('marcar como comprado y deshacerlo desmarca la lista', () async {
      await hogar.seAcabo('leche', now: _ahora);
      final item = (await db.listShopping()).single;
      await ShoppingListService(db).setChecked(item, true, now: _ahora);
      expect(await estado('leche'), (null, 'alto'), reason: 'las unidades las pondrá el ticket');

      final m = (await hogar.historial()).first;
      expect([m.type, m.origin], [MovementType.comprado, MovementOrigin.lista]);
      await hogar.deshacer(m, now: _ahora);
      expect((await db.listShopping()).single.checked, isFalse);
      expect(await estado('leche'), (0, 'agotado'));
    });

    test('la ficha solo apunta cambios de unidades o nivel; eliminar queda en el historial', () async {
      final leche = (await db.findInventoryByKey('leche'))!;
      await db.updateInventoryManual(leche.copyWith(displayName: 'Leche entera'));
      expect(await hogar.historial(), isEmpty);
      await db.updateInventoryManual(leche.copyWith(quantity: 5));
      expect(HogarService.describir((await hogar.historial()).first), 'corregido (3 → 5)');
      await db.deleteInventory(leche.id);
      final h = await hogar.historial();
      expect(h.first.type, MovementType.eliminado);
      expect(HogarService.deshacibles(h), isEmpty);
    });

    test('un escaneo apunta lo que cambia, con su escaneo', () async {
      await db.upsertInventoryItem(InventoryItem(
        id: 'x', key: 'leche', displayName: 'leche', category: 'lacteos', location: 'nevera', quantity: 1,
        stock: 'bajo', lastSeenAt: '2026-12-25T10:00:00.000Z', lastScanId: 'scan-1', source: 'scan',
        updatedAt: '2026-12-25T10:00:00.000Z',
      ));
      final m = (await hogar.historial()).single;
      expect([m.type, m.origin, m.refId, m.unitsBefore, m.unitsAfter],
          [MovementType.ajuste, MovementOrigin.escaneo, 'scan-1', 3, 1]);
    });
  });

  group('tickets', () {
    TicketLine linea(String texto, String nombre, double importe, {int cantidad = 1}) =>
        TicketLine(texto: texto, nombre: nombre, categoria: 'lacteos', cantidad: cantidad, importe: importe);

    Future<TicketSaveResult> guardar(List<TicketLine> lineas, {bool hoy = true, String fecha = '2026-12-25', String? quien}) async {
      final t = Ticket(comercio: 'Mercadona', fecha: fecha, total: null, lineas: lineas);
      final s = TicketService(db);
      final r = TicketService.revisar(t, const [], inventario: await db.listInventory());
      return s.guardar(
        lineas: r,
        comercio: t.comercio,
        fecha: fecha,
        now: _ahora,
        nevera: hoy ? await s.proponerNevera(r) : null,
        comprador: quien,
      );
    }

    test('la compra de hoy es una entrada de quien ha comprado; repetirla no suma dos veces', () async {
      await hogar.crear('Ana', now: _ahora);
      final luis = await hogar.crear('Luis', now: _ahora);
      await db.insertInventoryItem(_item('leche', cantidad: 1));
      final lineas = [linea('LECHE', 'leche', 2, cantidad: 2), linea('QUESO', 'queso', 3)];

      final r = await guardar(lineas, quien: luis.id);
      expect(r.nevera, 2);
      expect(await estado('leche'), (3, 'alto'));
      final h = await hogar.historial();
      expect(h.map((m) => (m.type, m.refId, m.userId)).toSet(), {(MovementType.entrada, r.ticketId, luis.id)});
      expect((await db.findTicket(r.ticketId!))!.userId, luis.id);

      expect((await guardar(lineas)).nevera, 0);
      // Leído con otro texto, pero mismo día, tienda y total.
      expect((await guardar([linea('LECHE ENT', 'leche', 2, cantidad: 2), linea('QUESO', 'queso', 3)])).nevera, 0);
      expect(await estado('leche'), (3, 'alto'));
      expect((await db.findTicket(r.ticketId!))!.mode, 'hoy');
    });

    test('un ticket anterior no mueve nada en Mi nevera', () async {
      await db.insertInventoryItem(_item('leche', cantidad: 1));
      await guardar([linea('LECHE', 'leche', 2)], hoy: false, fecha: '2026-10-05');
      expect(await estado('leche'), (1, 'alto'));
      expect(await hogar.historial(), isEmpty);
      expect((await db.listTickets()).single.date, '2026-10-05');
    });

    test('fecha: válida, inexistente, futura y antigua', () {
      final hoy = DateTime(2026, 12, 25, 9);
      expect(TicketService.fechaValida('2026-10-05', hoy: hoy), '2026-10-05');
      expect(TicketService.fechaValida('2026-12-25', hoy: hoy), '2026-12-25');
      for (final mal in [null, '05/10/2026', '2026-02-31', '2026-12-26', '0026-10-05']) {
        expect(TicketService.fechaValida(mal, hoy: hoy), isNull, reason: '$mal');
      }
      expect(TicketService.esAntiguo('2026-12-22', hoy: hoy), isFalse);
      expect(TicketService.esAntiguo('2026-12-21', hoy: hoy), isTrue);
    });
  });

  test('una base v8 se actualiza sin perder datos y con el historial vacío', () async {
    final carpeta = await Directory.systemTemp.createTemp('v8');
    final ruta = '${carpeta.path}/v8.db';
    final lecturas = <String, String>{};
    var d = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    await d.insertInventoryItem(_item('leche', cantidad: 8));
    await ShoppingListService(d).add(key: 'pan', displayName: 'Pan', category: 'panaderia', reason: 'manual', now: _ahora);
    await d.saveTicket(const SavedTicket(id: 't', date: '2026-12-23', total: 217.63, lineCount: 67, createdAt: 'x'));
    for (final (id, lectura) in [('sin', '{"nombre":"x","precio":null}'), ('con', '{"nombre":"x","precio":1.2}'), ('antigua', '{"nombre":"x"}')]) {
      await d.insertInventoryItem(_item(id));
      await d.savePhotoReading('c', '$id.jpg', const ProductReading(nombre: 'x'));
      final p = (await d.findInventoryByKey(id))!.id;
      await d.attachPhoto(productId: p, photo: '$id.jpg', purchaseId: 'c', file: '$id.jpg', ahoraIso: 'x');
      lecturas[id] = lectura;
    }
    await d.close();
    // La deja como la creaba la versión anterior.
    final cruda = await databaseFactoryFfi.openDatabase(ruta);
    final disparadores = await cruda.rawQuery("SELECT name FROM sqlite_master WHERE type = 'trigger'");
    expect(disparadores, hasLength(29));
    for (final MapEntry(:key, :value) in lecturas.entries) {
      await cruda.update('purchase_photos', {'reading_json': value}, where: 'file = ?', whereArgs: ['$key.jpg']);
    }
    for (final sql in [
      for (final d in disparadores) 'DROP TRIGGER ${d['name']}',
      'DROP TABLE outbox', 'DROP TABLE photo_files', 'ALTER TABLE inventory DROP COLUMN photo_id',
      'ALTER TABLE inventory DROP COLUMN photo_private', 'ALTER TABLE tickets DROP COLUMN photo_ids', 'DROP TABLE users', 'DROP TABLE movements', 'DROP TABLE local_state',
      'ALTER TABLE shopping DROP COLUMN user_id', 'ALTER TABLE tickets DROP COLUMN user_id', 'PRAGMA user_version = 8',
    ]) {
      await cruda.execute(sql);
    }
    await cruda.close();

    d = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    expect((await d.findInventoryByKey('leche'))!.quantity, 8);
    // Solo se comparte con todos la foto que se leyó sin precio.
    for (final (id, privada) in [('sin', false), ('con', true), ('antigua', true), ('leche', true)]) {
      expect((await d.findInventoryByKey(id))!.photoPrivate, privada, reason: id);
    }
    expect((await d.findInventoryByKey('con'))!.photo, 'con.jpg');
    expect((await d.listShopping()).single.userId, isNull);
    expect((await d.listTickets()).single.total, 217.63);
    expect(await d.listMovements(), isEmpty);
    await HogarService(d).crear('Ana', now: _ahora);
    await HogarService(d).gastar('leche', now: _ahora);
    expect((await d.listMovements()).single.unitsAfter, 7);
    expect(await d.sync.pendientes(), 0, reason: 'sin casa no se prepara nada para enviar');
    await d.close();
    await carpeta.delete(recursive: true);
  });
}
